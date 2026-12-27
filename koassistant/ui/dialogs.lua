local Device = require("device")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Screen = Device.screen
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local GptQuery = require("koassistant.request.gpt_query")
local queryChatGPT = GptQuery.query
local isStreamingInProgress = GptQuery.isStreamingInProgress
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ConfigHelper = require("koassistant.core.config_helper")
local MessageHistory = require("koassistant.request.message_history")
local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local BookSettings = require("koassistant.books.book_settings")
local MessageBuilder = require("koassistant.request.message_builder")
local ModelConstraints = require("koassistant.request.model_constraints")
local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
local Constants = require("koassistant.core.constants")
local ScopeResolver = require("koassistant.request.scope_resolver")
local PromptsActions = require("koassistant.prompts.actions")
local logger = require("koassistant.core.logger")

-- ActionService module (for static methods like getActionDisplayText)
local ActionServiceModule = require("koassistant.prompts.action_service")

-- New request format modules (Phase 3)
local ActionService = nil
local function getActionService(settings)
    if not ActionService then
        local ok, AS = pcall(require, "koassistant.prompts.action_service")
        if ok then
            ActionService = AS:new(settings)
            ActionService:initialize()
        end
    end
    return ActionService
end

local CONFIGURATION = nil
local input_dialog

-- configuration.lua lives in the plugin's root folder
local plugin_dir = require("koassistant.core.paths").ROOT
local config_path = plugin_dir .. "configuration.lua"

local success, result = pcall(dofile, config_path)
if success then
    CONFIGURATION = result
else
    require("koassistant.core.logger").dbg("KOAssistant: no configuration.lua at " .. config_path)
end

-- Add a global variable to track active chat viewers
if not _G.ActiveChatViewer then
    _G.ActiveChatViewer = nil
end

-- Global reference to current loading dialog for closing
local _active_loading_dialog = nil
local _loading_animation_task = nil

-- Close the loading dialog (called when response is ready). The showLoadingDialog
-- that once set _active_loading_dialog is gone (dead since the gpt_query loading
-- dialog took over — it also carried a stale bare-truthiness reasoning check);
-- call sites remain as harmless no-ops guarding the shared slot.
local function closeLoadingDialog()
    if _loading_animation_task then
        UIManager:unschedule(_loading_animation_task)
        _loading_animation_task = nil
    end
    if _active_loading_dialog then
        UIManager:close(_active_loading_dialog)
        _active_loading_dialog = nil
    end
end

-- ButtonDialog sizes its title to the text with no max-height clamp, so a long message
-- runs the buttons off the screen (confirmed on device: a fully decorated 429 filled
-- the screen and the buttons were unreachable). Past this length the rate-limit dialog
-- becomes a scrollable TextViewer carrying the same buttons instead.
local ERROR_DIALOG_MAX_CHARS = 400

--- Show a failed request. Rate/quota refusals and overload/503s get a persistent
--- dialog with a retry button: they are the failure classes where trying again is
--- the correct response (a per-minute limit recovers in seconds, an overloaded model
--- in moments, and the 429 message now says how long to wait), and a toast that
--- vanishes leaves the reader with nothing to act on. Every other failure is a
--- notice that stays until tapped (B480): a missing key or a refused request is
--- what the reader has to act on, and a 3-second toast was gone before it could be
--- read. Only the reader's own cancel keeps the short toast. `retry_fn` is
--- optional; without one this is just the notice.
--- @param err_text string: message to display (already decorated by ModelConstraints)
--- @param retry_fn function|nil: re-runs the same request; called as retry_fn() for a
---        plain retry, retry_fn(true) to retry with the offered extras dropped (the
---        call site knows which were active and builds the stripped request)
--- @param timeout number|nil: how long a CANCEL toast stays, in seconds (default 3);
---        a failure has no timeout and the dialog ignores it
--- @param drop_offer table|nil: { web = bool, tools = bool } — which optional request
---        extras were active on the failed request. When either is true, a labelled
---        "Try again without …" row re-runs via retry_fn(true). Free-tier Gemini 3.x
---        rejects requests carrying web search (grounding) OR book tools (function
---        calling) even when plain requests work (probed 2026-08-14), so the identical
---        request minus the extras often succeeds; the drop is one-shot, the chat's
---        settings are untouched.
local function showRequestError(err_text, retry_fn, timeout, drop_offer)
    -- A run refused because its result is already being made in the background
    -- (B930) is no failed request: its sentence is shown as it is, without the
    -- caller's "Error: " before it and with nothing to try again
    local already = require("koassistant.ui.background_tasks").alreadyIn(err_text)
    if already then
        UIManager:show(InfoMessage:new{ text = already })
        return
    end
    -- Overload/503 joins the persistent-dialog class (2026-08-15 device round: a
    -- high-demand 503 vanished as a toast with no retry button), but the drop row
    -- stays rate-limit-only — dropping web/tools does not heal an overloaded model.
    -- An account wall (credits, balance, a spending cap) joins the persistent
    -- class too: its tip is several lines a 3-second toast cannot show, and
    -- "Try again" is right once the account is topped up. It is NOT a rate
    -- limit here even when its wording says "quota" (OpenAI's
    -- insufficient_quota): dropping web search or book tools cannot pay for it.
    local is_billing = ModelConstraints.isBillingWall(err_text)
    local is_rate_limit = not is_billing and ModelConstraints.isRateLimitError(err_text)
    if retry_fn and type(err_text) == "string"
            and (is_rate_limit or is_billing or ModelConstraints.isOverloadError(err_text)) then
        local dialog
        local buttons = {{
            {
                text = _("Close"),
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = _("Try again"),
                callback = function()
                    UIManager:close(dialog)
                    retry_fn()
                end,
            },
        }}
        if is_rate_limit and drop_offer and (drop_offer.web or drop_offer.tools) then
            local label
            if drop_offer.web and drop_offer.tools then
                label = _("Try again without web search or text search")
            elseif drop_offer.web then
                label = _("Try again without web search")
            else
                label = _("Try again without text search")
            end
            table.insert(buttons, {
                {
                    text = label,
                    callback = function()
                        UIManager:close(dialog)
                        retry_fn(true)
                    end,
                },
            })
        end
        if #err_text <= ERROR_DIALOG_MAX_CHARS then
            dialog = ButtonDialog:new{
                title = err_text,
                title_align = "left",
                buttons = buttons,
            }
        else
            -- Long decorated errors (quota facts + tips): scrollable, buttons always
            -- reachable. TextViewer adds no default buttons when buttons_table is set,
            -- so the rows above carry their own Close.
            local TextViewer = require("ui/widget/textviewer")
            dialog = TextViewer:new{
                title = _("Request failed"),
                text = err_text,
                buttons_table = buttons,
            }
        end
        UIManager:show(dialog)
        return
    end
    -- A cancel the reader asked for is no failure to act on: it keeps the short
    -- toast.
    local msg = { text = err_text }
    if Constants.isUserCancel(err_text) then
        msg.timeout = timeout or 3
        local prefix = _("Error: ")
        if err_text:sub(1, #prefix) == prefix then msg.text = err_text:sub(#prefix + 1) end
    end
    UIManager:show(InfoMessage:new(msg))
end

-- Helper function to determine prompt context
local function getPromptContext(config)
    if config and config.features then
        if config.features.is_library_context then
            return "library"
        elseif config.features.is_book_context then
            return "book"
        elseif config.features.is_general_context then
            return "general"
        end
    end
    return "highlight"  -- default
end

-- Helper to read per-book domain from DocSettings
local function getBookDomain(doc_settings)
    if not doc_settings then return nil end
    return doc_settings:readSetting(BookSettings.KEY_DOMAIN)
end

-- The toolbar's buttons in the reader's order: the session chips
-- (book_scoped_controls_plan.md §4) and Send, by Constants.resolveSessionChips (the
-- registry; how a new chip reaches everybody). From the settings as they are now: a
-- window's own config can be a copy from before the reader changed the list over it.
local function toolbarButtons(plugin, features)
    local now = plugin and plugin.settings and plugin.settings:readSetting("features") or features or {}
    return Constants.resolveSessionChips(now.session_chips, now._dismissed_session_chips)
end

-- Surrounding-context extraction for highlight/dictionary requests.
-- Trimming is pure and lives in koassistant/request/scope_resolver.lua (hard 2000-char cap
-- included); this file provides the live-selection fetch. IMPORTANT: the selection
-- dies when the highlight overlay / dictionary popup closes (ReaderHighlight:
-- onClose → clear), so entry points must fetch the window BEFORE closing and ride
-- it into handlePredefinedPrompt / the input dialog via the
-- features._selection_context_window transient ({ prev, next, text }; `text`
-- fingerprints the selection so a stale window can never attach to a different
-- selection).

-- Words fetched per side. Must clear every trim mode's per-side cap (1000
-- chars) with room to spare: 200 words (~1140 chars) sat barely above the cap,
-- so paragraph mode's outermost segments were almost always the raw window's
-- ragged edge (device 2026-08-17). The trim decides what is actually sent.
local CONTEXT_WINDOW_WORDS = 300

--- Fetch the raw text window around the live selection. Call while the selection
-- still exists (works for hold-select, not single word taps).
-- @return table { prev, next, text } or nil when unavailable
local function fetchSelectionContextWindow(ui, highlighted_text)
    if ui and ui.highlight and ui.highlight.getSelectedWordContext then
        local prev_context, next_context = ui.highlight:getSelectedWordContext(CONTEXT_WINDOW_WORDS)
        if prev_context or next_context then
            return { prev = prev_context or "", next = next_context or "", text = highlighted_text }
        end
    end
    return nil
end

--- Extract surrounding context from the live selection (fetch + trim in one step).
-- @param mode: "sentence" (default), "paragraph", "characters", or "none"
-- @param char_count: chars per side for "characters" mode (default 100)
-- @param paragraph_count: paragraphs per side for "paragraph" mode (default 1)
-- @return string: marked context or "" when unavailable
local function extractSurroundingContext(ui, highlighted_text, mode, char_count, paragraph_count, after_limit)
    mode = mode or "sentence"
    if mode == "none" then
        return ""
    end
    local window = fetchSelectionContextWindow(ui, highlighted_text)
    if not window then
        return ""
    end
    return ScopeResolver.trimContext(window.prev, window.next, highlighted_text, mode,
        { char_count = char_count, paragraphs = paragraph_count, after_limit = after_limit })
end

--- After-side limit for context windows (consolidation P5, granularity round 2):
-- the global "before only" direction pick maps to "none"; otherwise, when
-- spoiler protection applies, the configured clamp (features.spoiler_context_limit,
-- default "paragraph" since round 3 — maintainer: the selection's own paragraph
-- is on the visible page, and context is only sent when the user chose to send
-- it). "off" = no clamp, the deliberate escape hatch. Returns nil (unlimited)
-- | "none" | "sentence" | "paragraph".
local function contextAfterLimit(features, spoiler_on)
    -- Session dials (rounds 5+7): the Ctx chip's per-request picks win
    local dir = features._session_ctx_direction or features.highlight_context_direction
    if dir == "before" then return "none" end
    if not spoiler_on then return nil end
    local lim = features._session_ctx_spoiler_limit
        or features.spoiler_context_limit or "paragraph"
    if lim == "off" then return nil end
    if lim == "selection" then return "none" end
    if lim == "sentence" then return "sentence" end
    return "paragraph"
end

-- Build unified request config for ALL providers (v0.5.2+)
--
-- All providers receive the same config structure:
--   config.system = { text, enable_caching, components }
--   config.api_params = { temperature, max_tokens, thinking }
--
-- Each handler then adapts to its native API format
--
-- Note: Reasoning indicator only shows when actual reasoning content is returned
-- in the API response. For streaming mode, reasoning content isn't captured,
-- so indicator won't show. This is intentional - we only indicate when
-- reasoning was actually USED, not just when it was requested.

-- Per-book web-search override (true/false, or nil = follow global), read from
-- the request's own book (BookSettings.requestBook: the book the response
-- language, the effort dials and the Background are read from). It used to be
-- found through book_metadata alone, which a selection entry does not carry: an
-- action tapped directly on a selection then followed the global switch,
-- whatever the book said, on or off (B913). General chats name no book and
-- fall through.
local function bookWebSearchOverride(features, ui)
    local file = features and BookSettings.requestBook(features, ui)
    if not file then return nil end
    return BookSettings.webSearchOverride(SafeDocSettings.resolve(file, ui))
end

-- @param config: Configuration to modify (modified in-place)
-- @param domain_context: Optional domain context string
-- @param action: Optional action definition with behavior/api_params
-- @param plugin: Plugin instance
-- @return boolean: true if config was successfully built
-- Resolve the Quick Answer preset's model component (controls_parity_plan.md §2
-- round 3): quick_preset_model_mode = "none" | "fastest" (fastest listed tier for
-- the active provider) | "tier" (quick_preset_tier for the active provider — or,
-- when quick_preset_tier_provider is set, that PINNED provider's tier; tier
-- fallback toward faster) | "model" (pinned quick_preset_provider/_model).
-- Shared by the request bake AND the quick-menu provenance label — keep them
-- agreeing. Returns { provider, model } or nil (no override).
local function resolveQuickPresetModel(features, provider)
    local mode = features.quick_preset_model_mode or "none"
    if mode == "none" then return nil end
    local MLists = require("koassistant.request.model_lists")
    if mode == "model" then
        if features.quick_preset_provider and features.quick_preset_model then
            return { provider = features.quick_preset_provider, model = features.quick_preset_model }
        end
        return nil
    end
    if mode == "tier" then
        local tier = features.quick_preset_tier or "fast"
        local pinned = features.quick_preset_tier_provider
        if pinned then
            -- Explicit provider pin: ladder only, never global tier pins —
            -- same ruling as action provider+tier pins (maintainer 2026-08-09:
            -- a named provider must not be hijacked to another one). Tier miss
            -- (exact tiers, 2026-08-14) still honors the provider half: switch
            -- with model nil = that provider's default (the action-pin shape).
            local m = MLists.resolveTierModel(pinned, tier)
            return { provider = pinned, model = m }
        end
        -- Active provider: tier miss = nil = keep the current model
        local p2, m = MLists.resolveTierTarget(provider, tier)
        if m then return { provider = p2, model = m } end
        return nil
    end
    -- "fastest": shared walk (ModelLists.resolveTierTarget — also the 18e
    -- per-action tier resolver; global tier pins consulted per step, so the
    -- returned provider may differ from the active one; without any placement
    -- → nil → keep the current model).
    local p2, m = MLists.resolveTierTarget(provider, "fastest")
    if m then return { provider = p2, model = m } end
    return nil
end

-- Resolve the provider this request will ACTUALLY dispatch to, accounting for the
-- pending one-shot session model override (⚡ menu pick / Quick preset model) the
-- way buildUnifiedRequestConfig will apply it. The extraction trust gate runs
-- BEFORE the bake — judging trust against the pre-override provider would let data
-- extracted under a trusted provider's bypass be dispatched to an untrusted one
-- (injection_gating_audit; extends audit v0.20.0 finding C4). Mirrors the bake's
-- precedence exactly: action pin > manual ⚡ model pick > Quick preset model (only
-- when the action accepts quick) > base provider. Reads only; consumption stays in
-- the bake.
local function effectiveDispatchProvider(features, action, base_provider)
    -- One copy, in the gates module; the Quick preset's model resolver is this
    -- file's (the bake's own), handed over so the two never disagree.
    return require("koassistant.request.privacy_gates").dispatchProvider(
        features, action, base_provider, resolveQuickPresetModel)
end

-- Reasoning headroom (#98): thinking tokens bill against max_tokens on every
-- provider, so a pinned max_tokens (sized for the answer alone) can be consumed
-- entirely by reasoning, ending the stream with zero answer text. Built-in
-- actions no longer pin (item 27); this covers USER-authored custom actions and
-- copies of built-ins duplicated before that change. Dropping the pin hands the
-- request to the handler's own ceiling-aware default, which is already what an
-- unpinned request sends — so this can never exceed a real ceiling.
--
-- Fires when the model IS reasoning, OR when we do not recognize the model at
-- all. That second case is the one that matters in practice: anything pulled in
-- via "Fetch models", any custom/local provider model, gets the passthrough
-- profile, which reports mode "off" — so gating on mode alone skipped exactly
-- the models most likely to need this. The asymmetry justifies it: guessing
-- "might reason" costs a larger response than asked for, guessing the other way
-- costs an EMPTY one, which the reader cannot diagnose.
--
-- The floor is a constant, not the provider's fallback: on providers whose
-- fallback IS 4096 a pinned 4096 is not "< fallback", so the net never fired
-- precisely where the budget was tightest.
local REASONING_HEADROOM_FLOOR = ModelConstraints.REASONING_HEADROOM_FLOOR
-- The ⚡ Quick preset's facet-off rule, ONE implementation (quick_preset.lua,
-- where the buttons' asterisk and a chat's own values behind the preset are too)
local quickPresetForces = require("koassistant.request.quick_preset").forces

-- The Quick preset's "book tools off" for an action that takes the preset (R4,
-- ruled 2026-10-20): Smart retrieval is not preselected in the source popup
-- and a direct tap does not gather silently; the row stays pickable. quick_on =
-- the chip's state, a run variant's pick, or the Quick default on a direct tap.
local function quickToolsOff(action, features, quick_on)
    if not action or action.accept_quick_answer ~= true then return false end
    return quickPresetForces("tools", quick_on, features)
end

-- The web decision of a request, read BEFORE the bake runs (B588): the
-- message's hallucination nudge is built before buildUnifiedRequestConfig,
-- so it reads the same layers the bake applies (the action's flag, a run
-- option's web pick, the chat's toggle, the book's override, then the Quick
-- preset turning web off unless the pick touched it); effective = the
-- override, else the global default, else Perplexity's native search.
-- Nothing is consumed here. tests/unit/test_run_options.lua checks it
-- against the bake.
-- And only where the request can search at all (B798): the wording goes to the
-- provider and model the bake will send to (Gates.dispatchTarget mirrors its
-- model precedence; `model` = the config's own before the bake), never to a
-- model that has no search: told to "search the web to verify" with no tool
-- declared, one answered with its own tool-call markup.
-- `ui` = the bake's (plugin.ui): the book's own value is read from the
-- request's book, which for a selection is the open one (B913).
local function webSearchPreview(action, features, provider, model, ui)
    features = features or {}
    local ws = action and action.enable_web_search
    local run_variant = features._run_variant
    local run_web
    local quick = features._quick_answer_active
    local RunOptions = require("koassistant.request.run_options")
    if type(run_variant) == "table" and not RunOptions.isModelOnly(action) then
        if run_variant.quick == true then quick = true elseif run_variant.quick == false then quick = false end
        run_web = run_variant.web
    end
    if quick and action and (action.accept_quick_answer ~= true or RunOptions.isModelOnly(action)) then
        quick = nil
    end
    if ws == nil and run_web ~= nil then ws = run_web == true end
    if ws == nil then ws = features._web_search_active end
    if ws == nil then ws = bookWebSearchOverride(features, ui) end
    if run_web == nil and quickPresetForces("web", quick, features, action) then ws = false end
    local on
    if ws ~= nil then
        on = ws == true
    elseif features.enable_web_search ~= nil then
        on = features.enable_web_search == true
    else
        on = provider == "perplexity"
    end
    if not on then return false end
    local target_provider, target_model = require("koassistant.request.privacy_gates")
        .dispatchTarget(features, action, provider, model, resolveQuickPresetModel)
    return ModelConstraints.requestCanSearch({
        provider = target_provider, model = target_model, features = features })
end

-- A request whose answer is saved as a result has no later turn (B728): the
-- window that opens is the saved result's, and a chat about it starts from the
-- result, never from this prompt. A prompt-cache mark on such a request buys a
-- cache nothing reads (Anthropic bills the write at 1.25 times the input price:
-- 18% of a whole-book X-Ray, measured 2026-11-18), so the request says it is
-- one-shot and the handlers that send a mark for the messages leave it off
-- (anthropic_request.lua, openrouter.lua; the system block keeps its own mark,
-- which a chain of checkpoint steps reads back). Not with web search on: the
-- provider runs several passes inside that one request, which was not measured.
-- config.system is built per request, so the mark ends with the request.
-- Returns whether it marked.
local function markOneShot(config, saves_result)
    if not saves_result or type(config) ~= "table" or type(config.system) ~= "table" then
        return false
    end
    local web = config.enable_web_search
    if web == nil then web = config.features and config.features.enable_web_search end
    if web == true then return false end
    config.system.one_shot = true
    return true
end

local function ensureReasoningHeadroom(api_params, provider, decision)
    if not (api_params and api_params.max_tokens and decision) then return end
    local might_reason = decision.mode == "on"
        or (decision.profile and decision.profile.unknown)
    if not might_reason then return end
    if api_params.max_tokens < REASONING_HEADROOM_FLOOR then
        api_params.max_tokens = nil
    end
end

local function buildUnifiedRequestConfig(config, domain_context, action, plugin)
    if not config then return false end

    local features = config.features or {}
    local SystemPrompts = require("koassistant.prompts.system_prompts")
    -- The line that names the answer language at an action's end (B891) is
    -- set by handlePredefinedPrompt after this bake, for its own request: a
    -- config baked for anything else (a typed question) starts without it
    features._answer_language_line = nil

    -- Quick controls (controls_parity_plan.md §10): one-shot session overrides,
    -- set just-in-time at dispatch (*_active pattern, like the Web chip) and
    -- consumed here. Matrix rule: explicit action pins always win
    -- (action > session > book > global).
    local quick_answer = features._quick_answer_active
    local reasoning_override = features._reasoning_override_active
    local model_override = features._model_override_active
    -- (what was picked from a page has a model of its own where the reader keeps
    -- one; a model picked for this chat, read here before it is consumed, is
    -- the stronger)
    local picture_model = require("koassistant.request.pictures").modelFor(features, action)
    features._quick_answer_active = nil
    features._reasoning_override_active = nil
    features._model_override_active = nil
    -- Run option (B345, docs/run_options_plan.md): the reader's one-run pick from
    -- an action's hold menu. Its Quick, reasoning and web parts stand in for the
    -- chips (the action's own settings still win over them); a picked MODEL also
    -- beats the action's own pin. Artifact actions take the model only.
    -- _run_model / _run_reasoning record the pick for this chat's saved state.
    local run_variant = features._run_variant
    features._run_variant = nil
    -- This chat's records start empty: a config copied from an earlier chat
    -- (a viewer's) must not save that chat's pick as this one's
    features._run_model = nil
    features._run_reasoning = nil
    features._run_book_info = nil
    -- (what the Quick preset turns off below, as the chat itself has it:
    -- QuickPreset.own)
    features._before_quick = nil
    local run_model, run_web
    if type(run_variant) == "table" then
        local model_only = require("koassistant.request.run_options").isModelOnly(action)
        if not model_only then
            if run_variant.quick == true then
                quick_answer = true
                features._session_quick_answer = true
            elseif run_variant.quick == false then
                quick_answer = false
                features._session_quick_answer = nil
            end
            if run_variant.reasoning == "on" or run_variant.reasoning == "off" then
                reasoning_override = { force = run_variant.reasoning }
                if not (action and ModelConstraints.parseActionReasoning(action, run_variant.provider
                        or config.provider or config.default_provider or "anthropic")) then
                    features._run_reasoning = run_variant.reasoning
                end
            end
            run_web = run_variant.web
            if run_web ~= nil then
                -- A web pick is a touched facet: the Quick preset stands down for
                -- it here and on this chat's replies (pin-beats-preset)
                features._session_web_touched = true
            end
        end
        if run_variant.provider then
            run_model = { provider = run_variant.provider, model = run_variant.model }
        end
        -- Without / With book info for this run (resolveBookInfoLevel reads it):
        -- every action, the artifact builders included
        if run_variant.book_info == "none" or run_variant.book_info == "on" then
            features._run_book_info = run_variant.book_info
        end
    end
    -- (that model stays the chat's own from here on, as a run option's does)
    run_model = run_model or picture_model
    -- Quick Answer reaches predefined actions only by opt-in (accept_quick_answer
    -- = true on Explain-type actions; never X-Ray/translate/quiz — §10). This one
    -- gate covers the WHOLE preset (two-source rule, maintainer 2026-07-19): every
    -- preset component below derives from quick_answer, while manual ⚡-menu
    -- overrides (reasoning_override/model_override) keep their Web-pattern reach.
    if quick_answer and action and (action.accept_quick_answer ~= true
            or require("koassistant.request.run_options").isModelOnly(action)) then
        -- an action that saves a result never takes the preset, whatever its
        -- flag says (the editor refuses the checkbox for them; R6, 2026-10-20)
        quick_answer = nil
        -- Also drop the chip-state key from this chat's config: it would ride
        -- into the action chat's replies, where applyQuickReplyOverrides has no
        -- accept gate — the posture would reach non-accepting actions (and then
        -- persist via control_state). Reasoning/model session picks stay —
        -- Web-pattern reach (round-2 gate, governance hole).
        features._session_quick_answer = nil
    end
    -- Preset model component: switch model for this chat per quick_preset_model_mode
    -- (fastest / tier / pinned model — resolveQuickPresetModel above). Manual
    -- ⚡-menu model picks win, and a run option's picked model wins over both.
    if quick_answer and not model_override and not run_model then
        model_override = resolveQuickPresetModel(features,
            config.provider or config.default_provider or "anthropic")
    end
    -- Per-action model tier (item 18e, on unless disabled via Advanced → Faster
    -- Models for Quick Actions): actions carrying a model_tier hint switch to a
    -- faster model — the active provider's ladder pick, or a GLOBAL tier pin's
    -- provider+model (tier GUI phase 2; effectiveDispatchProvider mirrors this
    -- so extraction trust is judged against the pin's provider). Weakest rung
    -- of the model precedence: action provider/model pins, the ⚡ session pick,
    -- the Quick preset model and a run option's model all win; the hint fills in
    -- only when nothing else chose. No placement anywhere → nil → current model
    -- kept. Default-true check pattern (~= false). The model this writes onto the
    -- dispatch config becomes the viewer's config; the dispatch stash undoes it
    -- at the next dispatch from that config (RunOptions.beginDispatch).
    if not model_override and not run_model and features.use_action_tiers ~= false
            and action and action.model_tier
            and not action.provider and not action.model then
        local tier_provider = config.provider or config.default_provider or "anthropic"
        local target_provider, tier_model = require("koassistant.request.model_lists")
            .resolveTierTarget(tier_provider, action.model_tier)
        if tier_model then
            model_override = { provider = target_provider, model = tier_model }
        end
    end
    -- Provider-only action pin + tier hint (maintainer 2026-08-09): the pin
    -- names the provider, the tier picks the model class INSIDE it — ladder
    -- only, never global pins (an explicit action pin is the stronger intent
    -- and must not be hijacked to another provider). createTempConfig applied
    -- the provider; without this the action would sit on the provider's
    -- default model and the hint would be dead. Written like the override
    -- apply below (model + cloned per-provider table) — the model_override
    -- path skips pinned actions by design. A run option's picked model beats
    -- the pin, so the tier stands down for it.
    if not run_model and features.use_action_tiers ~= false and action and action.model_tier
            and action.provider and not action.model then
        local m = require("koassistant.request.model_lists")
            .resolveTierModel(action.provider, action.model_tier)
        if m then
            require("koassistant.request.run_options").stashBucket(config, action.provider)
            config.model = m
            config.provider_settings = config.provider_settings or {}
            local ps = {}
            for k, v in pairs(config.provider_settings[action.provider] or {}) do
                ps[k] = v
            end
            ps.model = m
            config.provider_settings[action.provider] = ps
        end
    end
    -- One-shot provider/model override — applied BEFORE every provider-dependent
    -- read below (caching gate, Perplexity check, reasoning resolution). An
    -- action's own provider pin (already applied by createTempConfig/
    -- handlePredefinedPrompt) wins, except over a run option's picked model.
    local apply_model = run_model
    if not apply_model and model_override and model_override.provider
            and not (action and action.provider) then
        apply_model = model_override
    end
    if apply_model then
        if action then
            require("koassistant.request.run_options").stashBucket(config, apply_model.provider)
        end
        config.provider = apply_model.provider
        -- model may be NIL (provider+tier pin whose exact tier the provider
        -- lacks, 2026-08-14): clear the top-level model (never send the old
        -- provider's id across the switch) and leave the per-provider bucket
        -- alone, so the pinned provider's own configured/default model applies.
        config.model = apply_model.model
        if apply_model.model then
            -- Clone the per-provider table before writing: the freeform rebase copy is
            -- shallow-2-level, so this sub-table can still be SHARED with the module
            -- config — a configuration.lua provider_settings entry must not absorb a
            -- one-shot override as its session default.
            config.provider_settings = config.provider_settings or {}
            local ps = {}
            for k, v in pairs(config.provider_settings[config.provider] or {}) do
                ps[k] = v
            end
            ps.model = apply_model.model
            config.provider_settings[config.provider] = ps
        end
    end
    if run_model then
        features._run_model = { provider = run_model.provider, model = run_model.model }
    end
    if quickPresetForces("tools", quick_answer, features) then
        -- Preset "no slow features": book tools off for this chat (explicit false —
        -- rides the viewer config into replies, same mechanics as the G6 clear).
        -- Pin-beats-preset (A9 sitting 2026-08-17, option (b)): a chip TOUCHED
        -- while Quick is on is the user's pin for that facet — the preset stands
        -- down and the baked chip value (just written by performSend) rides.
        -- The chat keeps what the button said on record: Quick turned off in its
        -- Reply box brings it back, and the button there says that Quick changed it.
        local own_tools = features._tools_active
        if own_tools == nil then own_tools = require("koassistant.request.quick_preset").FOLLOWS end
        features._before_quick = { tools = own_tools }
        features._tools_active = false
    end

    -- An action's own request keeps to its own source: it looks things up only where
    -- that was picked in its popup (_tool_task). The replies in its chat follow the Text
    -- button, as any chat's do. Freeform Send passes action=nil and says itself whether
    -- its message brings what it is to read (performSend).
    -- (Spoiler protection no longer gets the audit-G6 blanket clear here: since
    -- spoiler_posture_plan.md §3 the flag is RESOLVED per action — chip > research >
    -- book > global, skip_spoiler opts out — in the eff_ds block below, where the
    -- book's DocSettings are in scope. The per-chat web toggle is likewise not
    -- cleared: it applies to nil-flag actions launched from the dialog too —
    -- maintainer 2026-07-12, the action buttons' 🌐 indicator follows the chip.
    -- Forced action flags still win in the chain below; the dialog sets both
    -- just-in-time and this function's bake consumes them, so other entry points
    -- never see a stale value.)
    if action then features._no_search_yet = true end

    -- Per-book MAIN response-language override (Book Settings ▸ Languages ▸ AI response
    -- language) — applies to every action's system prompt, distinct from translate/dictionary.
    -- With Answer in the Book's Language on, a book without one is answered in its own
    -- language when that is one of Your Languages (BookSettings.responseLanguageFor).
    local lang_fields = {
        interaction_languages = features.interaction_languages,
        user_languages = features.user_languages or "",
        primary_language = features.primary_language,
        answer_in_book_language = features.answer_in_book_language,
    }
    -- THE per-book identity for this request (response language, effort dials,
    -- Background — one rule so they always resolve against the SAME book, the
    -- identity invariant from ai-metadata-override-leaks): explicit book_metadata
    -- target for book context (file browser / book chat), the OPEN book for
    -- highlight context. Highlight entries null out book_metadata, which used to
    -- leave the language override and effort dials inert on every highlight
    -- request while Background had its own fallback (injection_gating_audit).
    -- General/library: no single book → globals (library keeps its first-book
    -- metadata behavior for the language override, as before).
    -- A highlight-shaped request that names its own book (an X-Ray entry's,
    -- the book of the window its text was selected in), or says it has none:
    -- that book's Background, response language, effort dials and spoiler
    -- posture, never the open book's (B829). The rule itself is
    -- BookSettings.requestBook, which the web search value reads too (B913).
    local lang_file = BookSettings.requestBook(features, plugin and plugin.ui)
    if lang_file then
        -- The book's language only for a request about one book: a library action
        -- keeps its first book's explicit override, as before, but is not answered
        -- in that book's language. ({response_language} agrees: handlePredefinedPrompt
        -- resolves it with no book for general and library requests.)
        local lang_ds = SafeDocSettings.resolve(lang_file)
        local one_book = not features.is_general_context and not features.is_library_context
        lang_fields = BookSettings.applyResponseLanguageOverride(lang_fields, lang_ds, one_book and function()
            return BookSettings.bookLanguage(lang_ds, lang_file, plugin and plugin.ui)
        end or nil)
    end

    -- Web search: layered override baked into config.enable_web_search — handlers read it
    -- override-first, else features.enable_web_search (the global default).
    -- Priority: action flag (true = force on, false = force off, nil = follow) >
    -- per-chat toggle (freeform Send AND dialog-launched actions) > per-book override >
    -- nil = follow global at the wire layer. Always assigned, so a stale value on a
    -- shared/reused config can't leak into this request; the per-chat flag is consumed
    -- once baked (replies read the baked value off the viewer's configuration).
    -- Baked BEFORE the system prompt so the prose nudge below can see the decision.
    if action and action.enable_web_search ~= nil then
        config.enable_web_search = action.enable_web_search
    elseif run_web ~= nil then
        -- A run option's web pick takes the per-chat toggle's place (B345)
        config.enable_web_search = run_web == true
    elseif features._web_search_active ~= nil then
        config.enable_web_search = features._web_search_active
    else
        config.enable_web_search = bookWebSearchOverride(features, plugin and plugin.ui)
    end
    features._web_search_active = nil

    -- Effort dials (Book Tools lookup effort / Web search depth): per-book override >
    -- global. `features` here is config.features, a private per-request copy
    -- (createTempConfig 2-level copy — the sole buildUnifiedRequestConfig call site), so
    -- writing the resolved value back is flush-safe and both readers pick it up with no
    -- wire change: BookToolRunner.budgetFor(config.features) and
    -- ModelConstraints.webSearchEffort(config.features). Book resolved from the same
    -- sidecar route as the web override (book_metadata.file); general/library fall to
    -- global. Always assigned so a stale value can't linger; no-op when there's no book
    -- override (resolver returns the global).
    -- The same block resolves the per-book Background (see below).
    local book_background = nil
    do
        local eff_ds = lang_file and SafeDocSettings.resolve(lang_file) or nil
        features.tool_lookup_effort = BookSettings.resolveToolEffort(eff_ds, features)
        features.web_search_effort = BookSettings.resolveWebEffort(eff_ds, features)
        -- The read-whole size the same way (BookToolRunner.wholeTextLimit reads it)
        features.tool_whole_text = BookSettings.resolveToolWholeText(eff_ds, features)

        -- Per-book Background (book_background_plan.md §2/§3): the reader's standing
        -- note about this book, injected into the system prompt next to
        -- behavior/domain. This one chokepoint is why Background reaches EVERY entry
        -- point (direct actions, gestures, artifact chat), unlike the dialog-scoped
        -- Attach note. Per-action gating is a read-through: skip_background nil =
        -- follow skip_domain, true = never, false = always (book_reviews opts back in).
        -- Resolves from lang_file/eff_ds: since the unified per-book identity rule
        -- above (open-book fallback for highlight, explicit target for book context),
        -- Background, language and effort dials all read the SAME book by
        -- construction. General/library are excluded here (Background is a
        -- single-book note; library's first-book metadata must not leak in).
        local skip_background = action and action.skip_background
        if skip_background == nil then skip_background = action and action.skip_domain end
        if not skip_background and eff_ds
                and not features.is_general_context and not features.is_library_context then
            book_background = BookSettings.getBackground(eff_ds)
        end

        -- Spoiler protection reach into actions (spoiler_posture_plan.md §3 + C1):
        -- the old audit-G6 blanket clear becomes the REQUEST-layer resolution —
        -- session chip (rode in as _spoiler_free_active from the dialog's
        -- just-in-time set; nil for direct entries, which scrub) > the text's
        -- Type > per-book override > global. skip_spoiler = true (artifact / translate /
        -- dictionary families, the mechanical merge actions) opts out, and only
        -- book/highlight-context requests resolve — posture is book-scoped. The
        -- resolved boolean is written back so the tool reading clamp and this
        -- chat's replies read one decision. Freeform (action = nil) keeps the
        -- flag Send just wrote — already the session layer of the same rule.
        -- C4 REVISED (2026-08-11, PROVISIONAL — plan §4.2): the nudge itself is
        -- TURN-level and LIVE — BookToolRunner.queryWith appends it to each
        -- protected send with the posture and position of that moment; it is
        -- never baked into the system prompt or MessageHistory. This block only
        -- marks eligibility: _spoiler_live = this chat participates in live
        -- resolution at all; _spoiler_in_prompt = the action resolves
        -- {spoiler_free_nudge} in place, so the first request must not get the
        -- line too (never both — replies do).
        local spoiler_excluded = features._spoiler_exclude == true
        features._spoiler_exclude = nil  -- one-shot marker (launchArtifactChat)
        features._spoiler_live = nil
        features._spoiler_in_prompt = nil
        if spoiler_excluded then
            -- Artifact chat: EXPLICIT false — it must survive save/resume (the
            -- restore's legacy book-chat default would otherwise re-enable it).
            features._spoiler_live = false
        elseif not (features.is_general_context or features.is_library_context
                or (action and action.skip_spoiler == true)
                -- (a highlight-shaped request of no book, B829: words selected
                -- in a general or a library chat's window; B874)
                or features._xray_entry_book == false) then
            features._spoiler_live = true
        end
        if action then
            if features._spoiler_live then
                features._spoiler_free_active = BookSettings.resolveSpoilerPosture(
                    eff_ds, features, { session = features._spoiler_free_active }).protected
                -- Template-based actions (book_info) carry the placeholder in
                -- the resolved template, not action.prompt — consult it too
                local tpl = type(action.template) == "string"
                    and require("koassistant.prompts.templates").get(action.template)
                if (type(action.prompt) == "string"
                        and action.prompt:find("{spoiler_free_nudge}", 1, true))
                    or (type(tpl) == "string"
                        and tpl:find("{spoiler_free_nudge}", 1, true))
                    or (type(action.update_prompt) == "string"
                        and action.update_prompt:find("{spoiler_free_nudge}", 1, true)) then
                    features._spoiler_in_prompt = true
                end
            else
                features._spoiler_free_active = nil
            end
        end
    end

    -- Answer now (B547): the windows a reader waits in offer it for what they
    -- typed (action == nil) and for this action's answer, or not. Read by
    -- AnswerNow.offered at each send.
    features._can_answer_now = ActionServiceModule.canAnswerNow(action)
    -- Quick Answer preset: web search off for this request unless the preset
    -- component is disabled, the action forces web on (explicit action flag
    -- wins — matrix §10), or the chip was touched while Quick was on (the pin,
    -- A9 sitting 2026-08-17 option (b) — the manual chip value baked at line
    -- ~635 stays authoritative).
    -- Effective boolean for the system-prompt nudge (mirrors the handlers' read:
    -- override-first, else global; an untouched global keeps Perplexity's native
    -- default, search on, while turning it off there now really means no search)
    local web_search_effective
    if config.enable_web_search ~= nil then
        web_search_effective = config.enable_web_search == true
    elseif features.enable_web_search ~= nil then
        web_search_effective = features.enable_web_search == true
    else
        web_search_effective = (config.provider or config.default_provider) == "perplexity"
    end
    if quickPresetForces("web", quick_answer, features, action) then
        -- (on record for the chat, as Text above)
        features._before_quick = features._before_quick or {}
        features._before_quick.web = web_search_effective
        config.enable_web_search = false
        web_search_effective = false
    end
    -- The nudge speaks of "running a web search": only for a provider and model
    -- that can (B798; the provider and model are final here, the one-shot
    -- override was applied above). The setting itself stays as the reader set it.
    if web_search_effective and not ModelConstraints.requestCanSearch(config) then
        web_search_effective = false
    end

    -- Quick preset identity components (A6, picker rework 2026-08-11 —
    -- maintainer: behavior component OFF by default; users may already run a
    -- brief or None behavior, and identity layers are cached prefix so
    -- skipping buys no speed — controls_parity §11). quick_preset_behavior:
    -- nil/"keep" = leave the behavior alone (default) · "mini_of_current" =
    -- the §11 lever, swap to the mini sibling family-aware · "none" = drop the
    -- layer · any other value = pin that behavior id (the built-in terse is
    -- the intended pick). quick_preset_skip_domain stays a separate opt-in.
    -- Action pins win (matrix §10): a pinned behavior/domain is never touched.
    -- quick_preset_skip_background (maintainer 2026-08-12) is the same opt-in
    -- shape for the per-book Background; an action's explicit
    -- skip_background = false ("always include") counts as a pin and wins.
    local quick_behavior
    if quick_answer then
        if quickPresetForces("domain", quick_answer, features, action) then
            domain_context = nil
        end
        if features.quick_preset_skip_background == true
            and not (action and action.skip_background == false) then
            book_background = nil
        end
        local qb = features.quick_preset_behavior
        if qb and qb ~= "keep"
            and not (action and (action.behavior_variant or action.behavior_override)) then
            if qb == "none" then
                quick_behavior = "none"
            elseif qb == "mini_of_current" then
                local base = features.selected_behavior or "standard"
                local candidate
                if base == "full" or base == "standard" then
                    candidate = "mini"
                else
                    candidate = base:gsub("_full$", "_mini"):gsub("_standard$", "_mini")
                end
                if candidate ~= base and SystemPrompts.getBehaviorById(
                        candidate, features.custom_behaviors) then
                    quick_behavior = candidate
                end
            elseif SystemPrompts.getBehaviorById(qb, features.custom_behaviors) then
                -- Pinned id: apply only while it still resolves — a renamed or
                -- deleted behavior degrades to "keep", never to a broken layer.
                quick_behavior = qb
            end
        end
    end

    -- Build unified system prompt (works for all providers)
    local system_config = SystemPrompts.buildUnifiedSystem({
        -- Behavior resolution (priority: action override > action variant >
        -- quick preset swap/skip > global)
        behavior_variant = (action and action.behavior_variant) or quick_behavior,
        behavior_override = action and action.behavior_override,
        global_variant = features.selected_behavior or "standard",
        custom_ai_behavior = features.custom_ai_behavior,  -- Legacy support (for migrated users)
        custom_behaviors = features.custom_behaviors,       -- NEW: array of UI-created behaviors
        -- Domain context
        domain_context = domain_context,
        -- Per-book Background (resolved + gated above)
        book_background = book_background,
        -- Caching (only effective for Anthropic)
        enable_caching = (config.provider or config.default_provider) == "anthropic",
        -- Language settings (interaction_languages is new array format, user_languages is old
        -- string format). Folds in any per-book AI-response-language override (lang_fields above).
        interaction_languages = lang_fields.interaction_languages,
        user_languages = lang_fields.user_languages,
        primary_language = lang_fields.primary_language,
        skip_language_instruction = action and action.skip_language_instruction,
        -- Handled as research: the academic nudge in the system prompt (the text's
        -- Type, its DOI, or the action's own value: ActionService.runsInResearch)
        research_mode = features._research_mode_active,
        -- Spoiler protection deliberately absent here (C4 revised): the nudge is
        -- turn-level and live, appended per send in BookToolRunner.queryWith — a
        -- system copy would freeze the percent for the life of the chat.
        -- Web search active → prose nudge (pre-search text is reader-visible)
        web_search = web_search_effective,
        -- Quick Answer posture → brevity nudge (session ⚡ chip / opted-in actions;
        -- preset component quick_preset_nudge, default on; "strict" = the opt-in
        -- ultra-brief ceiling replaces the standard text)
        quick_answer = (quick_answer and features.quick_preset_nudge ~= false)
            and ((features.quick_preset_nudge_strict == true) and "strict" or true)
            or nil,
    })

    config.system = system_config

    -- Build api_params (works for all providers, handlers use what they support)
    config.api_params = {}

    -- Start with action-specific API params if available
    if action and action.api_params then
        for k, v in pairs(action.api_params) do
            config.api_params[k] = v
        end
    end

    -- Apply per-action temperature override, or fall back to global
    if action and action.temperature then
        config.api_params.temperature = action.temperature
    elseif not config.api_params.temperature and features.default_temperature then
        config.api_params.temperature = features.default_temperature
    end

    -- Note: max_tokens is NOT set here. If the action doesn't specify it,
    -- handlers resolve the default via ModelConstraints.resolveMaxTokens
    -- (item 27 raise-where-known: min(32768, known ceiling), else the provider
    -- fallback from defaults.lua). Explicit values are still clamped by
    -- ModelConstraints.clampMaxTokens().

    -- Reasoning/Thinking: resolved per-model via the central resolver.
    -- Precedence: action reasoning_config > per-model pref > per-provider pref >
    -- global stance > model natural default. The resolver returns a normalized
    -- decision; applyReasoningParams emits the existing per-provider api_params
    -- keys (wire format unchanged), or NOTHING when the model should behave at its
    -- API default (stance "default" with no overrides). See koassistant/request/model_constraints.lua
    -- and koassistant/request/reasoning_prefs.lua.
    local provider = config.provider or config.default_provider or "anthropic"
    -- One model id per request (audit B3): the shared resolver, so reasoning is
    -- resolved for the model that will be sent (covers custom providers too,
    -- which Defaults.ProviderDefaults never did).
    local reasoning_model = ModelConstraints.dispatchModel({
        provider = provider, model = config.model, features = config.features })
    -- an id the provider no longer serves goes out as its replacement (the
    -- wire maps it): the profile and the pref are the replacement's (the
    -- sweep of 2026-11-06; a retired id's off sent a literal the new refuses)
    reasoning_model = require("koassistant.request.model_lists").retiredReplacement(provider, reasoning_model)
        or reasoning_model
    local reasoning_decision = ModelConstraints.resolveReasoning(provider, reasoning_model, {
        global_stance = ReasoningPrefs.getStance(features),
        model_pref = ReasoningPrefs.getModelPref(features, provider, reasoning_model),
        action_override = action and ModelConstraints.parseActionReasoning(action, provider) or nil,
        -- One-shot session layer (Quick controls — matrix §10): explicit reasoning
        -- pick wins over Quick Answer's preset off (quick_preset_reasoning_off,
        -- default on); both sit BELOW action_override.
        session_override = reasoning_override
            or ((quick_answer and features.quick_preset_reasoning_off ~= false)
                and { force = "off" } or nil),
    })
    config.api_params._reasoning = reasoning_decision
    ModelConstraints.applyReasoningParams(provider, config.api_params, reasoning_decision)
    ensureReasoningHeadroom(config.api_params, provider, reasoning_decision)

    -- (Web search baking moved above the system-prompt build — see the block before
    -- buildUnifiedSystem.)

    -- Set action name for loading dialog display (used by non-streaming loading dialog)
    if action and action.text then
        config.features = config.features or {}
        config.features.loading_action_name = action.text
    end

    return true
end

-- THE dispatch transients: the just-in-time keys an entry sets on the SOURCE
-- config for ONE dispatch (the chips' state, a run option, the scope and source
-- picks, the Attach flag, the allowance, the X-Ray chat's prefix).
-- handlePredefinedPrompt copies the config, then reads each key from the source
-- and clears it: `entry` right after the copy, `later` at the site that reads
-- it. A run the funnel's question cancels or refuses never reaches those
-- reads, so DataAccess.askForDispatch clears the whole list through
-- dropDispatchTransients, or a shared config would hand them to the next,
-- unrelated request (the sweep of 2026-11-06).
local DISPATCH_TRANSIENTS = {
    entry = {
        "_web_search_active", "_data_once",
        "_quick_answer_active", "_reasoning_override_active", "_model_override_active",
        "_session_quick_answer", "_chat_view_mode", "_session_reasoning", "_session_model",
        "_session_book_info", "_session_language", "_run_variant", "_start_in_background",
        "_picture_model", "_answering_now", "_tools_active", "_text_along",
    },
    later = {
        "_attachments_active", "_xray_context_prefix", "_non_document_selection",
        "_selection_context_window", "_highlight_context_active",
        "_source_mode", "_highlight_section_scope", "_forced_document_context",
        "_smart_retrieval_lookups", "_complete_analysis", "_window_selection", "_tool_task",
    },
    -- (the headless runs' own marks, _background_*, _ladder_* and _merge_payload,
    -- are consumed too, but those runs never reach the question)
}

-- What a chat window adds to a run started from it: its chips, the model, the
-- reasoning, the language and the Send book info picked for this chat, and
-- whether something is attached. Read off the window at the tap (from_window,
-- with the words typed beside the action) and put on the configuration a
-- request is made from, for that one dispatch: the window's own when it runs
-- the action itself, a scrubbed copy when a popup starts the run for it (part
-- of the book, an X-Ray of the whole book: AskGPT:_executeBookLevelActionDirect;
-- until B1003 such a run knew nothing of its window). A key the window left
-- unset is cleared, so that no earlier chat's value stands in for it.
local WINDOW_STATE = {
    "_spoiler_free_active", "_web_search_active",
    "_quick_answer_active", "_reasoning_override_active", "_model_override_active",
    "_highlight_context_active", "_attachments_active",
    "_session_quick_answer", "_session_reasoning", "_session_model",
    "_session_web_touched", "_session_tools_touched",
    "_session_book_info", "_session_language", "_tools_active", "_text_along",
}
local function putWindowState(features, from_window)
    if type(features) ~= "table" or type(from_window) ~= "table" then return end
    for _idx, k in ipairs(WINDOW_STATE) do features[k] = from_window.state[k] end
end
-- The same keys as a dispatch finds them, before it consumes them: what a run's
-- own Try again puts back (nothing set = a run with no window, and stays one).
local function readWindowState(features)
    local state = {}
    for _idx, k in ipairs(WINDOW_STATE) do state[k] = features[k] end
    return { state = state }
end
-- What a run's passage is, beside its words: the text around it, that it is an
-- X-Ray entry (or the note about words selected in a window), and that it is no
-- passage of the open book. The dispatch consumes these three as well.
local PASSAGE_STATE = { "_selection_context_window", "_xray_context_prefix", "_non_document_selection" }

-- A DIRECT entry (the highlight menu, a gesture, a Quick Actions tile: no
-- window) must not inherit chip state: a reply-⚡ write on a shared-identity
-- chat config can leave _session_* on the shared table, and a run's copy of it
-- would hand it to this unrelated chat, whose replies would then silently
-- apply it. The just-in-time *_active consumables are the signature of a run
-- started from a window: absent all three, this is a direct entry.
-- THE one rule: the dispatch asks it on the request's own copy, runTarget for
-- everything that comes before the dispatch.
-- @param f table  a copy of the run's features, written in place
local function settleDirectEntry(f, action, ui)
    if type(f) ~= "table" or f._quick_answer_active ~= nil
            or f._reasoning_override_active ~= nil or f._model_override_active ~= nil then
        return
    end
    f._session_quick_answer = nil
    f._session_reasoning = nil
    f._session_model = nil
    -- Quick-pin touch marks are a window's (A9 (b) verify round): inherited
    -- stale marks would exempt a facet from the preset on a direct-entry quick
    -- request (bypass wrappers copy features wholesale)
    f._session_web_touched = nil
    f._session_tools_touched = nil
    -- (an earlier chat's On or Off for the search: this one's replies follow the settings)
    f._tools_active = nil
    -- Quick Answer DEFAULT reaches direct entries too (maintainer 2026-08-11:
    -- "if quick mode global is on it should touch all receptive requests
    -- regardless of entry point"). The dialog seeds its ⚡ chip from this
    -- resolver at open; a direct launch has no chip, so seed the request here:
    -- accept-gated, so only the Explain-family opt-ins are receptive. Both keys
    -- go on the REQUEST config: the consumable applies the preset at bake, the
    -- session key keeps replies quick, exactly like a dialog-launched quick
    -- chat. (The default of the run's own book: BookSettings.quickDefaultSettings.)
    if action and action.accept_quick_answer == true
            and BookSettings.resolveQuickAnswerDefault(BookSettings.quickDefaultSettings(f, ui), f) then
        f._quick_answer_active = true
        f._session_quick_answer = true
    end
end

--- Where a run goes: the provider and the model its request will be sent to,
--- worked out before the request is built, as the dispatch works it out
--- (Gates.dispatchTarget on what the run is started with). THE one answer
--- for all that comes before the request (B1012): the search of the book,
--- whose rounds carry the book's passages; the question that names who gets
--- the reader's data; what the scope and source popup offers and opens with;
--- whether the model reads a picture. Each of them asked in its own way until
--- then, and an action with a model of its own at another company was
--- searched for by the main one, though its question named the other.
--- Reads only.
--- @param action table|nil  nil = a typed message, whose session picks count as they stand
--- @param config table  the run's configuration before its dispatch
--- @param opts table|nil { run_variant = the long-press option it is started with
---   (false = none; nil = what stands on the configuration), from_window = the
---   window that starts it (its picks reach the configuration only at the
---   dispatch), ui }
--- @return table { provider, model = nil for that provider's own default,
---   features = the run's features as the dispatch will find them (a copy, to read),
---   quick = the run takes the Quick preset,
---   config = the configuration a request made ahead of the answer goes out
---   with: the one given, or a copy on that provider and model which SHARES
---   its features (what a search leaves there for the dispatch is found) }
local function runTarget(action, config, opts)
    config, opts = config or {}, opts or {}
    local f = {}
    for k, v in pairs(config.features or {}) do f[k] = v end
    if opts.from_window then putWindowState(f, opts.from_window) end
    -- (a window's run has the option it was started with, or none)
    if opts.from_window or opts.run_variant ~= nil then f._run_variant = opts.run_variant or nil end
    if action then settleDirectEntry(f, action, opts.ui) end
    local provider, model
    if action and action.provider then
        provider, model = action.provider, action.model
    else
        provider, model = require("koassistant.request.run_options").baseTarget(config)
        provider = provider or config.default_provider
    end
    provider, model = require("koassistant.request.privacy_gates").dispatchTarget(
        f, action, provider, model, resolveQuickPresetModel)
    local quick = f._quick_answer_active
    if type(f._run_variant) == "table" and f._run_variant.quick ~= nil then quick = f._run_variant.quick end
    local run_config = config
    if provider ~= config.provider or model ~= config.model then
        run_config = {}
        for k, v in pairs(config) do run_config[k] = v end
        run_config.provider, run_config.model = provider, model
    end
    return {
        provider = provider, model = model, features = f, config = run_config,
        quick = quick == true and ActionServiceModule.takesQuick(action),
    }
end

local function dropDispatchTransients(features)
    if type(features) ~= "table" then return end
    -- A run that will not happen (the question was cancelled or refused) was
    -- started on text selected in a window, which stays marked there until
    -- the run takes the mark over: it comes off now, as at a dispatch that
    -- ends with no answer (B819; since B846 a quick row in a window can ask)
    local window_selection = features._window_selection
    if type(window_selection) == "table" and type(window_selection.clear) == "function" then
        pcall(window_selection.clear)
    end
    for _idx, k in ipairs(DISPATCH_TRANSIENTS.entry) do features[k] = nil end
    for _idx, k in ipairs(DISPATCH_TRANSIENTS.later) do features[k] = nil end
end

--- The pages of the open book from `start_page` (the first page when nil) up
--- to the last page the reader has in front of them: what a passage's run
--- reads of the book while it keeps to the reader's place. The end is the
--- page the highlights stop at too (ContextExtractor.lastPageOnScreen: with
--- two pages side by side, or in the continuous view, the passage itself can
--- stand on the second one). `starts_at` = the heading the text begins with
--- (ScopeResolver.section). `to_place` marks the range that starts at the
--- book's start: the extractor labels its text as the book up to the
--- reader's page. nil when the page is not known.
--- (view-page: the view's number only where the extractor has no answer)
local function rangeToPlace(ui, start_page, starts_at)
    local page = tonumber(require("koassistant.request.context_extractor").lastPageOnScreen(ui)
        or (ui and ui.view and ui.view.state and ui.view.state.page))
    if not page then return nil end
    start_page = tonumber(start_page) or 1
    return {
        start_page = start_page,
        end_page = math.max(page, start_page),
        starts_at = starts_at,
        to_place = start_page == 1 and not starts_at or nil,
    }
end

--- The book content a run sends when nobody picked a source for it (B935,
--- B941): a passage's direct tap (the highlight menu, a gesture, a window's
--- selection menu), a copy of a built-in (a copy has no source popup, a
--- passage action's and a book action's alike) and a custom action that uses
--- the placeholder. Such a run reads the book's text for
--- {document_context_section}, and that section fills in by the source
--- alone: with none it stayed empty, so the text was read, none of it was
--- sent, and nothing told the model so. The answer is the source popup's own
--- default: the book's text, up to the reader's place while the run keeps to
--- it (BookSettings.notesStopAtPlace, the decision the highlights follow),
--- the whole of it otherwise.
--- A run on the book itself (a copy of Key Arguments) that keeps to the
--- place also gets `so_far`, the scope its prompt is worded for
--- (Actions.scopedPrompt, as the popup's "Up to current position" run is):
--- the prompt speaks of the whole work, and such an action words its own
--- spoiler reminder, so nothing else would say where the answer must stop.
--- It names the position only where the position may go, and it comes with
--- no `source` where the book's text may not go (the popup's "Up to current
--- position" with AI knowledge).
--- A run that saves its answer as the book's result for the whole work (an
--- action of custom_actions.lua with `use_response_caching` and no
--- `use_reading_progress`) is never cut at the place: what it saves is not
--- a part's.
--- nil = no default: the action reads no text for that section, the run is
--- a general or a library one, its book is not the open one (the text is
--- read from the open document), the run keeps to a place that is not
--- known, or it is a passage's run and the book's text is on Never or was
--- declined for it (nothing of the book goes, and the prompt's own fallback
--- sentence says so).
--- The funnel's question (DataAccess.askForDispatch) and the dispatch both
--- ask here, so what the question names is what goes.
--- `search` (B974): where the run can search the book, the search is what it
--- takes in place of the text, and `source` and `scope` are what it falls
--- back on (a run that cannot gather first: a headless one). ONE rule for
--- every door: the scope and source popup opens with it picked
--- (AskGPT:_showUnifiedActionPopup) and a run with nothing to pick takes it
--- (runDefaultSource); the marks read the same two halves
--- (ActionService.offersBookSearch, BookToolRunner.smartRetrievalAllowed).
--- It is asked for only with `opts.config`, the configuration whose provider
--- and model the search would run on.
--- @param action table the action as dispatched
--- @param features table the run's features
--- @param ui table|nil
--- @param opts table|nil { provider = the provider the run goes to,
---   session = the chat's Spoiler chip for this run (nil = none),
---   config = the run's configuration (asks for `search`),
---   quick_on = Quick is on for this run (its preset can turn the search off) }
--- @return table|nil { source = "full_text" | nil (no text goes), scope =
---   { start_page, end_page, to_place = true } | nil (the whole text),
---   so_far = { kind = "so_far", position = "42%"|nil } | nil,
---   search = true | nil }
local function defaultSource(action, features, ui, opts)
    opts = opts or {}
    if type(action) ~= "table" or type(features) ~= "table" then return nil end
    if not action.use_book_text or type(action.prompt) ~= "string"
            or not action.prompt:find("{document_context_section}", 1, true) then
        return nil
    end
    if features.is_library_context or features.is_general_context then return nil end
    local open_file = ui and ui.document and ui.document.file
    if not open_file then return nil end
    -- The run's book: a run on the book itself names it (the open one when
    -- it names none), a passage's run is asked through highlightRunBook
    local on_book = features.is_book_context and true or false
    local run_book
    if on_book then
        run_book = (type(features.book_metadata) == "table" and features.book_metadata.file) or open_file
    else
        run_book = BookSettings.highlightRunBook(features, ui)
    end
    if run_book ~= open_file then return nil end
    local Gates = require("koassistant.request.privacy_gates")
    local gate = Gates.context(features, opts.provider, { path = open_file, ui = ui })
    local whole_result = on_book and action.use_response_caching and not action.use_reading_progress
    local keeps_to_place = not whole_result
        and BookSettings.notesStopAtPlace(SafeDocSettings.resolve(open_file, ui), features,
            { session = opts.session, context = on_book and "book" or "highlight" })
    local so_far
    if on_book and keeps_to_place then
        so_far = { kind = "so_far" }
        if Gates.allows("position", gate) then
            local progress = require("koassistant.request.context_extractor"):new(ui):getReadingProgress()
            so_far.position = type(progress) == "table" and progress.formatted or nil
        end
    end
    if not Gates.usable("book_text", gate) then
        return so_far and { so_far = so_far } or nil
    end
    local scope
    if keeps_to_place then
        scope = rangeToPlace(ui)
        if not scope then return nil end
    end
    -- The search in place of the text: a passage's action that offers it,
    -- where a run can search (the model, the open book, the text not on
    -- Never: on Ask the run asks first), unless the Quick preset turns the
    -- search off for this run. No Text Search switch has a say (B479), a
    -- chat's Text button included: that is for what is typed there, and an
    -- action's source is a pick of its own
    local search
    if opts.config and not on_book
            and ActionServiceModule.offersBookSearch(action)
            and BookToolRunner.smartRetrievalAllowed(opts.config, ui, { offer = true }) == true
            and not quickToolsOff(action, features, opts.quick_on == true) then
        search = true
    end
    return { source = "full_text", scope = scope, so_far = so_far, search = search }
end

--- Whether a tap on a passage's action has a scope and source to pick (B974;
--- the maintainer, 2026-12-22: "all actions shouod behave the same regardless
--- of triggered from highlgiht menu or input"). THE one rule, the same for the
--- input window and for executeDirectAction, which every other door goes
--- through (the highlight menu, the two bypasses, a gesture, KOReader's lookup
--- windows, the dictionary popup, text selected in a window): never a door's
--- own decision. Both ask KeptSource.step (koassistant/ui/kept_source.lua),
--- which asks here first: the popup then opens, or the run takes the pick the
--- reader keeps for the action.
--- True when the action has something to pick in the popup
--- (ActionService.picksSource) and the run is a
--- passage's of the open book. Words of another book's window, of a general or
--- a library chat, or a run with no book open have no text to choose from (the
--- popup reads the open book), and a run on the book itself opens its popup
--- with its saved result's (AskGPT:executeBookLevelAction, the input window's
--- pre-flights).
--- @param action table
--- @param features table|nil the run's features
--- @param ui table|nil
--- @return boolean
local function opensSourcePicker(action, features, ui)
    return ActionServiceModule.picksSource(action) and BookSettings.passageOfOpenBook(features, ui)
end

local function createTempConfig(prompt, base_config)
    -- Use the passed base_config if available, otherwise fall back to CONFIGURATION
    local source_config = base_config or CONFIGURATION or {}
    local temp_config = {}

    for k, v in pairs(source_config) do
        if type(v) ~= "table" then
            temp_config[k] = v
        else
            temp_config[k] = {}
            for k2, v2 in pairs(v) do
                temp_config[k][k2] = v2
            end
            -- Per-chat view mode never rides a FRESH copy: it belongs to the
            -- chat that tapped it (continueChat restores it for resumed chats
            -- AFTER its own copy; tap re-sets it on this chat's config)
            if k == "features" then
                temp_config[k]._chat_view_mode = nil
            end
        end
    end
    
    -- Only override if provider/model are specified in the prompt
    if prompt.provider then
        temp_config.provider = prompt.provider
        if prompt.model then
            -- Clone before writing: the copy above is 2 levels deep, so the
            -- per-provider sub-table is still SHARED with the source config —
            -- a pin must not absorb into configuration.lua's provider_settings
            temp_config.provider_settings = temp_config.provider_settings or {}
            local ps = {}
            for k, v in pairs(temp_config.provider_settings[prompt.provider] or {}) do
                ps[k] = v
            end
            ps.model = prompt.model
            temp_config.provider_settings[prompt.provider] = ps
        end
    end

    return temp_config
end

-- Shared provider→model picker (module-level): used by the ⚡ menu's one-shot
-- model pick and by the Quick Answer preset's pinned-model pick. Key-filtered
-- like every quick picker (slice (a)): configured providers (+ the current pick,
-- marked), "Show all" reveals the rest, disarmed while no real key exists.
-- opts = { plugin, current = {provider, model}|nil,
--          top_row = { text, callback }|nil (prepended row, closes first),
--          top_rows = several of them|nil,
--          no_favorites = true|nil: the caller has them on its own list,
--          any_model = true|nil: a provider's models begin with its default
--            one (on_pick gets no model then) and end with one typed by name,
--          on_pick(provider_id, model_name),
--          on_provider(provider_id, provider_label)|nil — when set, picking a
--            provider ends the flow here (no model stage; used by the Quick
--            preset's provider+tier pick),
--          provider_title|nil (title for the provider stage),
--          start_provider|nil — open on this provider's models, with an
--            "Other provider…" row (the hold menu's "More models…"),
--          only|nil: function(provider, model) -> boolean, the models listed }
local function pickProviderModel(opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local ModelLists = require("koassistant.request.model_lists")
    local plugin = opts.plugin
    local current = opts.current
    local pickProvider
    local RunOptions = require("koassistant.request.run_options")

    -- The favorites (B345), any provider with a key, as the first rows of a
    -- screen: more of them than the long-press menus' model spots hold stay one
    -- tap away. `here` = the provider whose models follow (its own need no name).
    local function favoriteRows(close, reopen, here)
        local rows = {}
        local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        local filter = plugin and plugin.hasAnyRealApiKey and plugin:hasAnyRealApiKey()
        for _idx, fav in ipairs(RunOptions.favoriteModels(features)) do
            local f = fav
            if (not filter or plugin:isProviderConfigured(f.provider))
                    and (not opts.only or opts.only(f.provider, f.model)) then
                local is_current = current and current.provider == f.provider and current.model == f.model
                local label = (is_current and "● " or "○ ") .. RunOptions.FAVORITE_MARK .. f.model
                if f.provider ~= here then
                    local cp = plugin.getCustomProvider and plugin:getCustomProvider(f.provider)
                    label = label .. " · " .. ((cp and (cp.name or f.provider))
                        or (plugin.getProviderDisplayName and plugin:getProviderDisplayName(f.provider))
                        or f.provider)
                end
                table.insert(rows, {{
                    text = label,
                    callback = function()
                        close()
                        opts.on_pick(f.provider, f.model)
                    end,
                    hold_callback = function()
                        close()
                        RunOptions.toggleFavorite(plugin, f.provider, f.model)
                        reopen()
                    end,
                }})
            end
        end
        return rows
    end

    local function pickModelFor(provider_id, provider_label, provider_row)
        local sub
        -- Built-in list, or for custom providers their default model + saved
        -- customs
        local models
        local custom = plugin and plugin.getCustomProvider and plugin:getCustomProvider(provider_id)
        if custom then
            models = {}
            if custom.default_model and custom.default_model ~= "" then
                table.insert(models, custom.default_model)
            end
            for _idx, m in ipairs(plugin:getCustomModels(provider_id)) do
                if m ~= custom.default_model then
                    table.insert(models, m)
                end
            end
        else
            models = ModelLists[provider_id] or {}
        end
        if opts.only then
            local fitting = {}
            for _idx, m in ipairs(models) do
                if opts.only(provider_id, m) then table.insert(fitting, m) end
            end
            models = fitting
        end
        local buttons = {}
        if provider_row then
            table.insert(buttons, {{
                text = _("Other provider…"),
                callback = function()
                    UIManager:close(sub)
                    pickProvider(false)
                end,
            }})
            -- "More models…": every favorite first, then this provider's list
            if plugin then
                local favs = favoriteRows(function() UIManager:close(sub) end,
                    function() pickModelFor(provider_id, provider_label, provider_row) end, provider_id)
                for _idx, r in ipairs(favs) do table.insert(buttons, r) end
                -- KOReader's group separator (an empty row)
                if #favs > 0 then table.insert(buttons, {}) end
            end
        end
        local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        if opts.any_model then
            local its = ModelConstraints.dispatchModel({ provider = provider_id, features = features })
            local is_current = current and current.provider == provider_id and not current.model
            table.insert(buttons, {{
                text = (is_current and "● " or "○ ") .. (its and T(_("Its default model (%1)"), its) or _("Its default model")),
                callback = function()
                    UIManager:close(sub)
                    opts.on_pick(provider_id, nil)
                end,
            }})
        end
        for _idx, m in ipairs(models) do
            local model_name = m
            local is_current = current and current.provider == provider_id
                and current.model == model_name
            table.insert(buttons, {{
                text = (is_current and "● " or "○ ")
                    .. RunOptions.favoriteMark(features, provider_id, model_name) .. model_name,
                callback = function()
                    UIManager:close(sub)
                    opts.on_pick(provider_id, model_name)
                end,
                -- Long-press: add to or remove from the favorites (B345)
                hold_callback = plugin and function()
                    UIManager:close(sub)
                    RunOptions.toggleFavorite(plugin, provider_id, model_name)
                    pickModelFor(provider_id, provider_label, provider_row)
                end or nil,
            }})
        end
        if #buttons == 0 then
            table.insert(buttons, {{ text = _("No models listed for this provider"), enabled = false }})
        end
        if opts.any_model then
            table.insert(buttons, {{ text = _("Type a model's name…"), callback = function()
                UIManager:close(sub)
                local box
                local function again()
                    UIManager:close(box)
                    pickModelFor(provider_id, provider_label, provider_row)
                end
                box = require("ui/widget/inputdialog"):new{
                    title = T(_("Model · %1"), provider_label),
                    input = current and current.provider == provider_id and current.model or "",
                    input_hint = _("As the provider writes it"),
                    buttons = {{
                        { text = _("Cancel"), id = "close", callback = again },
                        { text = _("Save"), is_enter_default = true, callback = function()
                            local name = (box:getInputText() or ""):match("^%s*(.-)%s*$")
                            if name == "" then return end
                            UIManager:close(box)
                            opts.on_pick(provider_id, name)
                        end },
                    }},
                }
                UIManager:show(box)
                box:onShowKeyboard()
            end }})
        end
        -- Cancel and a tap outside return where the caller says (B587)
        table.insert(buttons, {{ text = _("Cancel"), callback = function()
            UIManager:close(sub)
            if opts.on_cancel then opts.on_cancel() end
        end }})
        sub = ButtonDialog:new{
            title = T(_("Model · %1"), provider_label),
            buttons = buttons,
            tap_close_callback = function() if opts.on_cancel then opts.on_cancel() end end,
        }
        UIManager:show(sub)
    end

    pickProvider = function(show_all)
        local sub
        local buttons = {}
        for _idx, row in ipairs(opts.top_rows or { opts.top_row }) do
            table.insert(buttons, {{
                text = row.text,
                callback = function()
                    UIManager:close(sub)
                    row.callback()
                end,
            }})
        end
        -- A model pick (not the provider-only one): the favorites first
        if plugin and not opts.on_provider and not opts.no_favorites then
            local favs = favoriteRows(function() UIManager:close(sub) end,
                function() pickProvider(show_all) end, nil)
            for _idx, r in ipairs(favs) do table.insert(buttons, r) end
            if #favs > 0 then table.insert(buttons, {}) end
        end
        local all_providers = {}
        for _idx, provider in ipairs(ModelLists.getAllProviders()) do
            local name = plugin and plugin.getProviderDisplayName
                and plugin:getProviderDisplayName(provider)
                or provider:gsub("^%l", string.upper)
            table.insert(all_providers, { id = provider, name = name })
        end
        if plugin and plugin.getCustomProviders then
            for _idx, cp in ipairs(plugin:getCustomProviders()) do
                if cp.id then
                    table.insert(all_providers, { id = cp.id, name = cp.name or cp.id, is_custom = true, config = cp })
                end
            end
        end
        table.sort(all_providers, function(a, b) return a.name:lower() < b.name:lower() end)
        local has_real_key = plugin and plugin.hasAnyRealApiKey and plugin:hasAnyRealApiKey()
        local hidden_count = 0
        for _idx, prov in ipairs(all_providers) do
            local configured = not has_real_key
                or plugin:isProviderConfigured(prov.id, prov.config)
            local is_current = current and current.provider == prov.id
            if configured or show_all or is_current then
                local label = prov.is_custom and ("★ " .. prov.name) or prov.name
                if not configured then
                    label = T(_("%1 (no key)"), label)
                end
                local prov_id, prov_name = prov.id, prov.name
                table.insert(buttons, {{
                    text = label,
                    callback = function()
                        UIManager:close(sub)
                        if opts.on_provider then
                            opts.on_provider(prov_id, prov_name)
                        else
                            pickModelFor(prov_id, prov_name)
                        end
                    end,
                }})
            else
                hidden_count = hidden_count + 1
            end
        end
        if hidden_count > 0 then
            table.insert(buttons, {{
                text = T(_("Show all providers (%1 more)…"), hidden_count),
                callback = function()
                    UIManager:close(sub)
                    pickProvider(true)
                end,
            }})
        end
        table.insert(buttons, {{ text = _("Cancel"), callback = function()
            UIManager:close(sub)
            if opts.on_cancel then opts.on_cancel() end
        end }})
        sub = ButtonDialog:new{
            title = opts.provider_title or _("Model · pick a provider"),
            buttons = buttons,
            tap_close_callback = function() if opts.on_cancel then opts.on_cancel() end end,
        }
        UIManager:show(sub)
    end

    if opts.start_provider then
        local p = opts.start_provider
        local custom = plugin and plugin.getCustomProvider and plugin:getCustomProvider(p)
        local name = (custom and (custom.name or p))
            or (plugin and plugin.getProviderDisplayName and plugin:getProviderDisplayName(p))
            or p
        pickModelFor(p, name, true)
    else
        pickProvider(false)
    end
end

-- Quick Answer preset: model-component mode picker — Keep current / Fastest /
-- Tier for active provider / Specific pinned model (controls_parity_plan.md §2
-- round 3, maintainer: "more complete settings" + clearer provenance).
-- Persistent settings. Reachable from the preset editor AND main settings
-- (schema action row → AskGPT:showQuickPresetModelMode).
-- opts = { plugin, on_close }
local showQuickPresetModelMode
showQuickPresetModelMode = function(opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin = opts.plugin
    local dialog
    local function mutate(fn)
        local f = plugin.settings:readSetting("features") or {}
        fn(f)
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
    local function finish()
        if opts.on_close then opts.on_close() end
    end
    local f = plugin.settings:readSetting("features") or {}
    local mode = f.quick_preset_model_mode or "none"
    local active_provider = (plugin.getCurrentProvider and plugin:getCurrentProvider()) or "anthropic"
    local function providerLabel(provider_id)
        return plugin.getProviderDisplayName
            and plugin:getProviderDisplayName(provider_id) or provider_id
    end

    -- pin = true stores the provider with the tier (quick_preset_tier_provider —
    -- the pick follows THAT provider's ladder regardless of the active one);
    -- pin = false/nil keeps the tier relative to the active provider.
    local function pickTier(provider_id, provider_label, pin)
        local ModelLists = require("koassistant.request.model_lists")
        local sub
        local buttons = {}
        local TIERS = {
            { id = "ultrafast", label = _("Ultrafast") },
            { id = "fast", label = _("Fast") },
            { id = "standard", label = _("Standard") },
            { id = "flagship", label = _("Flagship") },
            { id = "frontier", label = _("Frontier") },
        }
        for _idx, tier in ipairs(TIERS) do
            -- Not every provider lists every tier: show what the pick resolves
            -- to for THIS provider (EXACT — named tiers never walk, 2026-08-14;
            -- unlisted tiers show "(not available)" and stay unpickable)
            local resolved = ModelLists.getModelForTier(provider_id, tier.id, false)
            local is_current = mode == "tier"
                and ModelLists.normalizeTier(f.quick_preset_tier or "fast") == tier.id
                and f.quick_preset_tier_provider == (pin and provider_id or nil)
            local tier_id = tier.id
            table.insert(buttons, {{
                text = (is_current and "● " or "○ ")
                    .. (resolved and T(_("%1 (%2)"), tier.label, resolved)
                        or T(_("%1 (not available)"), tier.label)),
                enabled = resolved ~= nil,
                callback = function()
                    mutate(function(feats)
                        feats.quick_preset_model_mode = "tier"
                        feats.quick_preset_tier = tier_id
                        feats.quick_preset_tier_provider = pin and provider_id or nil
                    end)
                    UIManager:close(sub)
                    finish()
                end,
            }})
        end
        -- Cancel and a tap outside return to the mode picker (B587)
        table.insert(buttons, {{ text = _("Cancel"), callback = function()
            UIManager:close(sub)
            showQuickPresetModelMode(opts)
        end }})
        sub = ButtonDialog:new{
            title = T(_("Tier for %1"), provider_label),
            buttons = buttons,
            tap_close_callback = function() showQuickPresetModelMode(opts) end,
        }
        UIManager:show(sub)
    end

    local function row(label, is_current, cb)
        return {{ text = (is_current and "● " or "○ ") .. label, callback = cb }}
    end
    dialog = ButtonDialog:new{
        title = _("Quick Answer preset · model"),
        -- Tap-outside behaves like Close (plugin tenet): return to the editor
        tap_close_callback = function() if opts.on_close then opts.on_close() end end,
        buttons = {
            row(_("Keep current model"), mode == "none", function()
                mutate(function(feats) feats.quick_preset_model_mode = "none" end)
                UIManager:close(dialog)
                finish()
            end),
            row(_("Fastest for active provider"), mode == "fastest", function()
                mutate(function(feats) feats.quick_preset_model_mode = "fastest" end)
                UIManager:close(dialog)
                finish()
            end),
            row((mode == "tier" and not f.quick_preset_tier_provider)
                    and T(_("Tier: %1 (change…)"),
                        require("koassistant.request.model_lists").normalizeTier(f.quick_preset_tier or "fast"))
                    or _("A tier of the active provider…"),
                mode == "tier" and not f.quick_preset_tier_provider, function()
                UIManager:close(dialog)
                pickTier(active_provider, providerLabel(active_provider), false)
            end),
            row((mode == "tier" and f.quick_preset_tier_provider)
                    and T(_("Tier: %1 · %2 (change…)"),
                        providerLabel(f.quick_preset_tier_provider),
                        require("koassistant.request.model_lists").normalizeTier(f.quick_preset_tier or "fast"))
                    or _("A provider + tier…"),
                mode == "tier" and f.quick_preset_tier_provider ~= nil, function()
                UIManager:close(dialog)
                -- Provider+tier combo: pinned provider, ladder-only resolution
                -- (mirrors the action provider+tier pin)
                pickProviderModel({
                    plugin = plugin,
                    current = f.quick_preset_tier_provider
                        and { provider = f.quick_preset_tier_provider } or nil,
                    provider_title = _("Tier · pick a provider"),
                    on_provider = function(provider_id, provider_label)
                        pickTier(provider_id, provider_label, true)
                    end,
                    on_cancel = function() showQuickPresetModelMode(opts) end,
                })
            end),
            row(mode == "model"
                    and T(_("Pinned: %1 (change…)"), f.quick_preset_model or "?")
                    or _("A specific model…"),
                mode == "model", function()
                UIManager:close(dialog)
                pickProviderModel({
                    plugin = plugin,
                    current = f.quick_preset_provider
                        and { provider = f.quick_preset_provider, model = f.quick_preset_model }
                        or nil,
                    on_pick = function(provider_id, model_name)
                        mutate(function(feats)
                            feats.quick_preset_model_mode = "model"
                            feats.quick_preset_provider = provider_id
                            feats.quick_preset_model = model_name
                        end)
                        finish()
                    end,
                    on_cancel = function() showQuickPresetModelMode(opts) end,
                })
            end),
            -- Cancel returns to the editor as the tap outside does (B587)
            {{ text = _("Cancel"), callback = function()
                UIManager:close(dialog)
                finish()
            end }},
        },
    }
    UIManager:show(dialog)
end

-- Label for the two-key brevity-nudge state (quick_preset_nudge on/off +
-- quick_preset_nudge_strict): ONE user-facing 3-way control, because the two
-- texts are mutually exclusive (maintainer 2026-08-11). Storage stays the two
-- keys — reads elsewhere are unchanged.
local function quickPresetNudgeLabel(features)
    local f = features or {}
    if f.quick_preset_nudge == false then return _("Off") end
    if f.quick_preset_nudge_strict == true then return _("Ultra-brief") end
    return _("Standard")
end

-- Quick Answer preset: brevity-nudge picker — Standard (soft wording, default)
-- / Ultra-brief (hard ceiling) / Off. Reachable from the preset editor AND
-- main settings (schema action row → AskGPT:showQuickPresetNudge).
-- opts = { plugin, on_close }
local showQuickPresetNudge
showQuickPresetNudge = function(opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin = opts.plugin
    local dialog
    local function set(nudge, strict)
        local f = plugin.settings:readSetting("features") or {}
        f.quick_preset_nudge = nudge
        f.quick_preset_nudge_strict = strict
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        UIManager:close(dialog)
        if opts.on_close then opts.on_close() end
    end
    local f = plugin.settings:readSetting("features") or {}
    local cur = (f.quick_preset_nudge == false and "off")
        or (f.quick_preset_nudge_strict == true and "strict") or "standard"
    local function row(label, id, cb)
        return {{ text = (cur == id and "● " or "○ ") .. label, callback = cb }}
    end
    dialog = ButtonDialog:new{
        title = _("Quick Answer preset · brevity nudge"),
        tap_close_callback = function() if opts.on_close then opts.on_close() end end,
        buttons = {
            row(_("Standard (a few short sentences)"), "standard", function() set(true, nil) end),
            row(_("Ultra-brief (3 sentences max)"), "strict", function() set(true, true) end),
            row(_("Off"), "off", function() set(false, nil) end),
            {{ text = _("Cancel"), callback = function() UIManager:close(dialog) end }},
        },
    }
    UIManager:show(dialog)
end

-- Label for the quick_preset_behavior value (shared: preset editor row + the
-- schema action row's text_func via Dialogs export).
local function quickPresetBehaviorLabel(features)
    local qb = (features or {}).quick_preset_behavior
    if not qb or qb == "keep" then return _("Keep current") end
    if qb == "none" then return _("None") end
    if qb == "mini_of_current" then return _("Mini of current style") end
    local SystemPrompts = require("koassistant.prompts.system_prompts")
    local b = SystemPrompts.getBehaviorById(qb, (features or {}).custom_behaviors)
    return b and (b.display_name or b.name or qb) or T(_("%1 (missing)"), qb)
end

-- Quick Answer preset: behavior component picker (A6 rework, maintainer
-- 2026-08-11: off by default — "you can turn it on or select a behavior or
-- None instead"). Keep current / Mini of current (§11 family swap) / a
-- specific behavior (built-in terse is the intended pick; specialized
-- action-pinned behaviors filtered out) / None. Persistent settings; reachable
-- from the preset editor AND main settings (schema action row →
-- AskGPT:showQuickPresetBehavior).
-- opts = { plugin, on_close }
local showQuickPresetBehavior
showQuickPresetBehavior = function(opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin = opts.plugin
    local dialog
    local function mutate(fn)
        local f = plugin.settings:readSetting("features") or {}
        fn(f)
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
    local function finish()
        if opts.on_close then opts.on_close() end
    end
    local f = plugin.settings:readSetting("features") or {}
    local qb = f.quick_preset_behavior or "keep"

    local function setMode(value)
        mutate(function(feats) feats.quick_preset_behavior = value end)
        UIManager:close(dialog)
        finish()
    end

    local function pickBehavior()
        local SystemPrompts = require("koassistant.prompts.system_prompts")
        local behaviors = SystemPrompts.getSortedBehaviors(f.custom_behaviors) or {}
        local sub
        local buttons = {}
        for _idx, b in ipairs(behaviors) do
            if not b.specialized then
                local bid = b.id
                table.insert(buttons, {{
                    text = (qb == bid and "● " or "○ ") .. (b.display_name or b.name or bid),
                    callback = function()
                        mutate(function(feats) feats.quick_preset_behavior = bid end)
                        UIManager:close(sub)
                        finish()
                    end,
                }})
            end
        end
        table.insert(buttons, {{ text = _("Cancel"), callback = function() UIManager:close(sub) end }})
        sub = ButtonDialog:new{
            title = _("Quick Answer behavior · pick"),
            buttons = buttons,
        }
        UIManager:show(sub)
    end

    local function row(label, is_current, cb)
        return {{ text = (is_current and "● " or "○ ") .. label, callback = cb }}
    end
    -- Terse gets a direct row (maintainer 2026-08-17): the intended pick, one
    -- tap instead of the behavior list. Stored value is the same "terse" id the
    -- picker would set, so the two stay in agreement — and it is excluded from
    -- the pinned state below so only its own row dots for it.
    local pinned = qb ~= "keep" and qb ~= "none" and qb ~= "mini_of_current" and qb ~= "terse"
    dialog = ButtonDialog:new{
        title = _("Quick Answer preset · behavior"),
        tap_close_callback = function() if opts.on_close then opts.on_close() end end,
        buttons = {
            row(_("Keep current behavior"), qb == "keep", function() setMode(nil) end),
            row(_("Mini version of current style"), qb == "mini_of_current", function()
                setMode("mini_of_current")
            end),
            row(_("Terse"), qb == "terse", function() setMode("terse") end),
            row(pinned
                    and T(_("Behavior: %1 (change…)"), quickPresetBehaviorLabel(f))
                    or _("A specific behavior…"),
                pinned, function()
                UIManager:close(dialog)
                pickBehavior()
            end),
            row(_("None (no behavior layer)"), qb == "none", function() setMode("none") end),
            {{ text = _("Cancel"), callback = function() UIManager:close(dialog) end }},
        },
    }
    UIManager:show(dialog)
end

-- Quick Answer preset editor — persistent GLOBAL settings for what the ⚡ tap
-- applies (controls_parity_plan.md §2, maintainer 2026-07-19). Reachable from
-- main settings (Chat & Export → Quick Answer Preset — schema is the source of
-- the defaults) and from the ⚡ chip / reply-window hold picker ("Preset
-- settings…" row on the book/global default popup). Rebuilds
-- itself per toggle so the marks stay fresh.
-- opts = { plugin, on_close }
local showQuickPresetEditor
showQuickPresetEditor = function(opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin = opts.plugin
    local dialog
    local function mutate(fn)
        local f = plugin.settings:readSetting("features") or {}
        fn(f)
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        UIManager:close(dialog)
        showQuickPresetEditor(opts)
    end
    local f = plugin.settings:readSetting("features") or {}
    -- opt_in = keys whose schema default is FALSE (== true check pattern);
    -- default rows keep the ~= false opt-out shape.
    local function toggleRow(label, key, opt_in)
        local on
        if opt_in then on = f[key] == true else on = f[key] ~= false end
        return {{
            text = (on and "✓ " or "○ ") .. label,
            callback = function()
                mutate(function(feats) feats[key] = not on end)
            end,
        }}
    end
    local mode = f.quick_preset_model_mode or "none"
    local model_mode_label
    if mode == "fastest" then
        model_mode_label = _("Fastest for provider")
    elseif mode == "tier" then
        local tier_label = require("koassistant.request.model_lists")
            .normalizeTier(f.quick_preset_tier or "fast")
        if f.quick_preset_tier_provider then
            local prov = f.quick_preset_tier_provider
            model_mode_label = T(_("%1 · %2 tier"),
                plugin.getProviderDisplayName
                    and plugin:getProviderDisplayName(prov) or prov,
                tier_label)
        else
            model_mode_label = T(_("%1 tier"), tier_label)
        end
    elseif mode == "model" then
        model_mode_label = f.quick_preset_model or "?"
    else
        model_mode_label = _("Keep current")
    end
    dialog = ButtonDialog:new{
        title = _("Quick Answer preset · applies while Quick Answer is on"),
        -- Tap-outside dismissal must fire on_close too, or the dialog beneath
        -- keeps stale state
        tap_close_callback = function()
            if opts.on_close then opts.on_close() end
        end,
        buttons = {
            {{
                text = T(_("Brevity nudge: %1"), quickPresetNudgeLabel(f)),
                callback = function()
                    UIManager:close(dialog)
                    showQuickPresetNudge({
                        plugin = plugin,
                        on_close = function() showQuickPresetEditor(opts) end,
                    })
                end,
            }},
            toggleRow(_("Reasoning off"), "quick_preset_reasoning_off"),
            toggleRow(_("Web search off"), "quick_preset_web_off"),
            toggleRow(_("Text search off"), "quick_preset_tools_off"),
            toggleRow(_("Skip domain lens"), "quick_preset_skip_domain", true),
            toggleRow(_("Skip book background"), "quick_preset_skip_background", true),
            {{
                text = T(_("Behavior: %1"), quickPresetBehaviorLabel(f)),
                callback = function()
                    UIManager:close(dialog)
                    showQuickPresetBehavior({
                        plugin = plugin,
                        on_close = function() showQuickPresetEditor(opts) end,
                    })
                end,
            }},
            {{
                text = T(_("Model: %1"), model_mode_label),
                callback = function()
                    UIManager:close(dialog)
                    showQuickPresetModelMode({
                        plugin = plugin,
                        on_close = function() showQuickPresetEditor(opts) end,
                    })
                end,
            }},
            {{
                text = _("Close"),
                callback = function()
                    UIManager:close(dialog)
                    if opts.on_close then opts.on_close() end
                end,
            }},
        },
    }
    UIManager:show(dialog)
end

-- Every api_params key applyReasoningParams can emit, plus the decision record.
-- The reply-override re-bake must wipe these before re-applying — a stale
-- same-provider key (e.g. thinking={enabled}) would survive a send_nothing/off
-- decision (applyReasoningParams only writes, never clears).
local REASONING_WIRE_KEYS = ModelConstraints.REASONING_WIRE_KEYS

-- Reply-time Quick overrides (controls parity §8c, "live parts only" decision
-- 2026-07-20): applies the chip/menu state on the chat's config
-- (features._session_quick_answer / _session_reasoning / _session_model) at
-- reply dispatch — model, reasoning, and the preset's web/tools-off. The Quick
-- Answer NUDGE is deliberately NOT retro-applied (the system prompt is baked at
-- chat creation — the "baked class" stays a chat-creation control).
-- IDEMPOTENT: the first application stashes the chat's baseline
-- (features._quick_reply_orig); every later call restores the baseline before
-- applying the current picks, so clearing a pick honestly reverts the chat.
-- Callers MUST pass a config private to the chat (never the shared module
-- table) and should run this BEFORE applying the explicit reply Web/Tools
-- toggles so those still win over the preset. `plugin` is used only to
-- resolve the CURRENT global provider/model for the {follow=true} model
-- sentinel (reply-time "Global setting" pick on a baked-model chat).
local function applyQuickReplyOverrides(config, plugin)
    local f = config and config.features
    if not f then return end
    local qa = f._session_quick_answer == true
    -- Explicit false counts as a pick: it COUNTERACTS a chat that was CREATED
    -- under the ⚡ posture (reasoning re-resolves from prefs/stance instead of
    -- the baked quick-off) — the baked config has no pre-quick state to
    -- restore, so "off" must be an active re-resolution, not just a revert.
    local has_picks = f._session_quick_answer ~= nil
        or f._session_reasoning ~= nil or f._session_model ~= nil
    if not has_picks and not f._quick_reply_orig then return end

    local orig = f._quick_reply_orig
    if not orig then
        -- (Web and Text as the chat itself has them: one begun with Quick on
        -- runs with what the preset left it, and Quick off must bring them back)
        local own_web, own_tools = require("koassistant.request.quick_preset").own(config)
        orig = {
            provider = config.provider,
            model = config.model,
            provider_settings = config.provider_settings,
            enable_web_search = own_web,
            tools_active = own_tools,
            api_params = {},
        }
        for k, v in pairs(config.api_params or {}) do orig.api_params[k] = v end
        f._quick_reply_orig = orig
        f._before_quick = nil
    end
    -- Restore the baseline (idempotent base for the current picks)
    config.provider = orig.provider
    config.model = orig.model
    config.provider_settings = orig.provider_settings
    config.enable_web_search = orig.enable_web_search
    f._tools_active = orig.tools_active
    config.api_params = {}
    for k, v in pairs(orig.api_params) do config.api_params[k] = v end
    if not has_picks then
        -- Fully reverted; drop the stash so a later pick re-stashes fresh.
        f._quick_reply_orig = nil
        return
    end

    -- Model: manual menu pick > Quick preset model mode (fastest/tier/pinned).
    -- Re-pin to the CURRENT GLOBAL selection when either (a) the {follow=true}
    -- sentinel is set (reply-time "Use global setting" pick), or (b) ⚡ was
    -- toggled OFF with no explicit pick — ⚡ OFF must undo the preset's model
    -- switch too (maintainer 2026-07-20: a quick chat's baked config IS the
    -- quick state, so "off" re-derives from globals — and thereby follows a
    -- global provider change). Only an explicit per-chat pick pins a model.
    local model_override = f._session_model
    if model_override == nil and type(f._run_model) == "table" and f._run_model.provider then
        -- A run option's model (B345) is this chat's explicit pick: it outranks
        -- the Quick preset's model, as a chat pick does
        model_override = f._run_model
    end
    local qa_off = f._session_quick_answer == false
    if (model_override and model_override.follow) or (qa_off and not model_override) then
        local gp = plugin and plugin.getCurrentProvider and plugin:getCurrentProvider()
        local gm = plugin and plugin.getCurrentModel and plugin:getCurrentModel()
        model_override = gp and { provider = gp, model = gm } or nil
    end
    if not model_override and qa then
        model_override = resolveQuickPresetModel(f,
            config.provider or config.default_provider or "anthropic")
    end
    if model_override and model_override.provider then
        config.provider = model_override.provider
        -- model may be NIL (provider+tier pin whose exact tier the provider
        -- lacks): clear the top level, leave the bucket — the pinned provider's
        -- own configured/default model applies (same shape as the bake site)
        config.model = model_override.model
        if model_override.model then
            -- Copy-on-write: never mutate the original provider_settings tables
            -- (they can be shared with the module config / configuration.lua).
            local new_ps = {}
            for prov, entry in pairs(orig.provider_settings or {}) do new_ps[prov] = entry end
            local entry = {}
            for k, v in pairs(new_ps[config.provider] or {}) do entry[k] = v end
            entry.model = model_override.model
            new_ps[config.provider] = entry
            config.provider_settings = new_ps
        end
    end

    -- Preset "no slow features" (only under the ⚡ posture; explicit reply
    -- toggles are applied after this by the callers and win). Pin-beats-preset
    -- (A9 (b) verify round 2026-08-17): a facet PINNED in the input dialog
    -- rides in as a touch mark on the chat's config copy — the preset stands
    -- down and the stashed baseline (the pinned value) survives replies.
    if quickPresetForces("web", qa, f) then
        config.enable_web_search = false
    end
    if quickPresetForces("tools", qa, f) then
        f._tools_active = false
    end

    -- Reasoning: wipe the wire keys, then re-resolve for the (possibly new)
    -- model. Same layering as the Send-time bake minus the action layer — a
    -- reply-time pick is the user's most explicit signal for THIS chat.
    for _idx, key in ipairs(REASONING_WIRE_KEYS) do config.api_params[key] = nil end
    local provider = config.provider or config.default_provider or "anthropic"
    -- One model id per request (audit B3): the shared resolver (see the bake).
    local model = ModelConstraints.dispatchModel({
        provider = provider, model = config.model, features = config.features })
    model = require("koassistant.request.model_lists").retiredReplacement(provider, model) or model
    -- {follow=true} sentinel = reply-time "Follow settings" pick on a chat with
    -- a baked reasoning override: resolve WITHOUT a session layer (prefs/stance).
    local sr = f._session_reasoning
    if sr == nil and (f._run_reasoning == "on" or f._run_reasoning == "off") then
        -- A run option's reasoning pick (B345; recorded only when the action
        -- does not set reasoning itself)
        sr = { force = f._run_reasoning }
    end
    if sr and sr.follow then sr = nil end
    local decision = ModelConstraints.resolveReasoning(provider, model, {
        global_stance = ReasoningPrefs.getStance(f),
        model_pref = ReasoningPrefs.getModelPref(f, provider, model),
        session_override = sr
            or ((qa and f.quick_preset_reasoning_off ~= false) and { force = "off" } or nil),
    })
    config.api_params._reasoning = decision
    ModelConstraints.applyReasoningParams(provider, config.api_params, decision)
    ensureReasoningHeadroom(config.api_params, provider, decision)
end

-- A chat's config made its own (B806; the rebase a reply's send has always
-- done before it applies a pick, now one copy for every door that writes a
-- pick): a chat's config can BE the module's shared table (a typed chat with
-- nothing picked at Send), and a pick written there would reach whatever is
-- sent next, and be cleared by it. The copy is two levels deep and marked
-- `_quick_reply_private`, the picks are taken off the table it was copied
-- from, and it becomes the window's configuration. A config that is private
-- already comes back as it is.
local function privateChatConfig(viewer, cfg)
    cfg = cfg or (viewer and viewer.configuration)
    if type(cfg) ~= "table" then return cfg end
    local qf = cfg.features
    if qf and qf._quick_reply_private then return cfg end
    local copy = {}
    for k, v in pairs(cfg) do
        if type(v) ~= "table" then
            copy[k] = v
        else
            copy[k] = {}
            for k2, v2 in pairs(v) do copy[k][k2] = v2 end
        end
    end
    copy.features = copy.features or {}
    copy.features._quick_reply_private = true
    if qf then
        -- The picks now live on the copy: off the source, so a shared module
        -- config cannot leak them into later chats (the fresh-open clears are
        -- the backstop)
        qf._session_quick_answer = nil
        qf._chat_view_mode = nil
        qf._session_reasoning = nil
        qf._session_model = nil
        qf._session_language = nil
        qf._quick_reply_orig = nil
        qf._before_quick = nil
    end
    if viewer then viewer.configuration = copy end
    return copy
end

-- A chat's config as its next reply will be sent with it (B806), by the
-- reply's own rule run on a copy: the chat's pick, a run option's model, the
-- Quick preset's, a chat that follows the reader's model, else what the chat
-- was started with. Nothing of the chat is written. What reads it: the model
-- row of the chat's gear, and the reply box's chips, whose "not available"
-- must be about the provider the reply goes to.
local function replyView(cfg, plugin)
    if type(cfg) ~= "table" then return nil end
    local copy = {}
    for k, v in pairs(cfg) do
        if type(v) ~= "table" then
            copy[k] = v
        else
            copy[k] = {}
            for k2, v2 in pairs(v) do copy[k][k2] = v2 end
        end
    end
    copy.features = copy.features or {}
    applyQuickReplyOverrides(copy, plugin)
    return copy
end

-- The provider and the model a chat's next reply goes to.
local function replyTarget(cfg, plugin)
    local view = replyView(cfg, plugin)
    if not view then return nil end
    return view.provider or view.default_provider, ModelConstraints.dispatchModel(view)
end

local function getAllPrompts(configuration, plugin)
    local prompts = {}
    local prompt_keys = {}  -- Array to store keys in order

    -- Use the passed configuration or the global one
    local config = configuration or CONFIGURATION

    -- Determine context
    local context = config and getPromptContext(config) or "highlight"

    -- Check if a book is currently open (for filtering requires_open_book actions).
    -- "Open" means THIS dialog's book: a closed book's dialog launched beside
    -- another open book (a group hub's Book Hub) is the not-open kind
    local has_open_book = plugin and plugin.ui and plugin.ui.document ~= nil
    if has_open_book and config and config.features and config.features.is_book_context then
        local target = config.features.book_metadata and config.features.book_metadata.file
        if target and target ~= plugin.ui.document.file then has_open_book = false end
    end

    -- Debug logging
    local logger = require("koassistant.core.logger")
    logger.dbg("getAllPrompts: context = " .. context .. ", has_open_book = " .. tostring(has_open_book))

    -- Use ActionService if available, fallback to PromptService
    local service = plugin and (plugin.action_service or plugin.prompt_service)
    if service then
        local service_prompts
        -- For general context, use the filtered general menu list
        -- (its actions are the reader's: an action's page, In menus)
        if context == "general" and service.getGeneralMenuActionObjects then
            service_prompts = service:getGeneralMenuActionObjects()
            logger.dbg("getAllPrompts: Got " .. #service_prompts .. " prompts from general menu list")
        else
            service_prompts = service:getAllPrompts(context, false, has_open_book)
            logger.dbg("getAllPrompts: Got " .. #service_prompts .. " prompts from " ..
                        (plugin.action_service and "ActionService" or "PromptService"))
        end

        -- Convert from array to keyed table for compatibility
        for _idx, prompt in ipairs(service_prompts) do
            local key = prompt.id or ("prompt_" .. #prompt_keys + 1)
            prompts[key] = prompt
            table.insert(prompt_keys, key)
        end
    else
        logger.warn("getAllPrompts: No prompt service available, no prompts returned")
    end

    return prompts, prompt_keys
end

local function createSaveDialog(document_path, history, chat_history_manager, is_general_context, book_metadata, launch_context, highlighted_text, ui, config)
    -- Library chats also have no document_path; treat them like general (audit C1 — the first
    -- manual save of a library chat previously errored "Cannot save: no document context").
    local is_library_context = config and config.features and config.features.is_library_context
    -- Guard against missing document path - allow special case for general/library context
    if not document_path and not is_general_context and not is_library_context then
        UIManager:show(InfoMessage:new{
            text = _("Cannot save: no document context"),
            timeout = 2,
        })
        return
    end

    -- Use special path for general/library context chats
    if not document_path then
        if is_library_context then
            document_path = "__LIBRARY_CHATS__"
        elseif is_general_context then
            document_path = "__GENERAL_CHATS__"
        end
    end
    
    -- Get a suggested title from the conversation
    local suggested_title = history:getSuggestedTitle()
    
    -- Create the dialog with proper variable handling
    local save_dialog
    save_dialog = InputDialog:new{
        title = _("Save Chat"),
        input = suggested_title,
        buttons = {
            {
                {
                    text = _("Close"),
                    id = "close",
                    callback = function()
                        -- Close the dialog and do nothing else
                        UIManager:close(save_dialog)
                    end,
                },
                {
                    text = _("Save"),
                    callback = function()
                        -- First get the title
                        local chat_title = save_dialog:getInputText()
                        
                        -- Then close the dialog
                        UIManager:close(save_dialog)
                        
                        -- Now handle the save operation with error protection
                        local success, result = pcall(function()
                            return chat_history_manager:saveConversation(history, {
                                path = document_path, config = config, title = chat_title, ui = ui,
                                book_metadata = book_metadata, launch_context = launch_context,
                                highlighted_text = highlighted_text,
                            })
                        end)
                        
                        -- Show appropriate message
                        if success and result then
                            -- Mark as saved and update button on active viewer
                            local active_viewer = _G.ActiveChatViewer
                            if active_viewer then
                                local features = active_viewer.configuration and active_viewer.configuration.features
                                if features then
                                    features.chat_saved = true
                                end
                                if active_viewer.button_table then
                                    local will_auto_save = features and (
                                        features.auto_save_all_chats ~= false or
                                        features.auto_save_chats ~= false
                                    )
                                    local button_text = will_auto_save and _("Autosaved") or _("Saved")
                                    -- (the button's words wherever it is: on the row or under More…)
                                    active_viewer._saved_label = button_text
                                    local save_button = active_viewer.button_table:getButtonById("save_chat")
                                    if save_button then
                                        active_viewer:_relabelButton("save_chat", button_text)
                                        save_button:disable()
                                        UIManager:setDirty(active_viewer, function()
                                            return "ui", save_button.dimen
                                        end)
                                    end
                                end
                            end

                            UIManager:show(InfoMessage:new{
                                text = _("Chat saved successfully"),
                                timeout = 2,
                            })
                        else
                            UIManager:show(InfoMessage:new{
                                text = _("Failed to save chat: ") .. tostring(result),
                                timeout = 2,
                            })
                        end
                    end,
                },
            },
        },
    }

    -- A turned screen (an Android device, a resized window): the dialog lays
    -- itself out again in place, KOReader's own way, with what was typed. It
    -- used to close and come back a moment later as a new dialog, at the same
    -- moment as the chat window under it, which then landed on top of it
    save_dialog.onScreenResize = function(self, dimen)
        self:reinit()
        return true
    end

    save_dialog.onSetRotationMode = function(self, rotation)
        return self:onScreenResize(nil)
    end

    -- Show the dialog now that it's fully defined
    UIManager:show(save_dialog)
end

-- Helper function to create exportable text from history
-- NOTE: pre-existing dead code (zero callers as of 2026-08-15 — the live export
-- path is koassistant/chat/export.lua). Kept per repo convention; role branding fixed
-- alongside the debug-panel fix so it isn't a landmine for a future caller.
local function createExportText(history, format)
    local result = {}
    local is_markdown = format == "markdown"

    if is_markdown then
        table.insert(result, "# Chat")
        table.insert(result, "**Date:** " .. os.date("%Y-%m-%d %H:%M"))
        table.insert(result, "**Model:** " .. (history:getModel() or "Unknown"))
    else
        table.insert(result, "Chat")
        table.insert(result, "Date: " .. os.date("%Y-%m-%d %H:%M"))
        table.insert(result, "Model: " .. (history:getModel() or "Unknown"))
    end
    table.insert(result, "")

    -- Format messages
    for _idx, msg in ipairs(history:getMessages()) do
        local role = msg.role == "assistant" and "KOAssistant"
            or msg.role:gsub("^%l", string.upper)
        local content = msg.content

        -- Skip context messages in export by default
        if not msg.is_context then
            if is_markdown then
                table.insert(result, "### " .. role)
                table.insert(result, content)
            else
                table.insert(result, role .. ": " .. content)
            end
            table.insert(result, "")
        end
    end

    return table.concat(result, "\n")
end

-- Track current tags dialog for proper closing
local current_tags_dialog = nil

-- Show tags management menu for a chat
local function showTagsMenu(document_path, chat_id, chat_history_manager)
    local function refreshMenu()
        -- Close current dialog first
        if current_tags_dialog then
            UIManager:close(current_tags_dialog)
            current_tags_dialog = nil
        end
        showTagsMenu(document_path, chat_id, chat_history_manager)
    end

    -- Get fresh chat data
    local chat = chat_history_manager:getChatById(document_path, chat_id)
    if not chat then
        UIManager:show(InfoMessage:new{
            text = _("Chat not found"),
            timeout = 2,
        })
        return
    end

    local current_tags = chat.tags or {}
    local all_tags = chat_history_manager:getAllTags()

    local buttons = {}

    -- Show current tags with remove option
    if #current_tags > 0 then
        table.insert(buttons, {
            {
                text = _("Current tags:"),
                enabled = false,
            },
        })

        for _idx, tag in ipairs(current_tags) do
            table.insert(buttons, {
                {
                    text = "#" .. tag .. " ✕",
                    callback = function()
                        chat_history_manager:removeTagFromChat(document_path, chat_id, tag)
                        UIManager:show(InfoMessage:new{
                            text = T(_("Removed tag: %1"), tag),
                            timeout = 1,
                        })
                        UIManager:scheduleIn(0.3, refreshMenu)
                    end,
                },
            })
        end

        table.insert(buttons, {
            {
                text = "────────────────────",
                enabled = false,
            },
        })
    end

    -- Show existing tags that aren't on this chat (for quick add)
    local available_tags = {}
    for _idx, tag in ipairs(all_tags) do
        local already_has = false
        for _idx2, current in ipairs(current_tags) do
            if current == tag then
                already_has = true
                break
            end
        end
        if not already_has then
            table.insert(available_tags, tag)
        end
    end

    if #available_tags > 0 then
        table.insert(buttons, {
            {
                text = _("Add existing tag:"),
                enabled = false,
            },
        })

        -- Show up to 5 existing tags for quick add
        local shown_tags = 0
        for _idx, tag in ipairs(available_tags) do
            if shown_tags >= 5 then break end
            table.insert(buttons, {
                {
                    text = "#" .. tag,
                    callback = function()
                        chat_history_manager:addTagToChat(document_path, chat_id, tag)
                        UIManager:show(InfoMessage:new{
                            text = T(_("Added tag: %1"), tag),
                            timeout = 1,
                        })
                        UIManager:scheduleIn(0.3, refreshMenu)
                    end,
                },
            })
            shown_tags = shown_tags + 1
        end

        table.insert(buttons, {
            {
                text = "────────────────────",
                enabled = false,
            },
        })
    end

    -- Add new tag button
    table.insert(buttons, {
        {
            text = _("+ Add new tag"),
            callback = function()
                local tag_input
                tag_input = InputDialog:new{
                    title = _("New Tag"),
                    input_hint = _("Enter tag name"),
                    buttons = {
                        {
                            {
                                text = _("Cancel"),
                                id = "close",
                                callback = function()
                                    UIManager:close(tag_input)
                                    refreshMenu()
                                end,
                            },
                            {
                                text = _("Add"),
                                is_enter_default = true,
                                callback = function()
                                    local new_tag = tag_input:getInputText()
                                    UIManager:close(tag_input)
                                    if new_tag and new_tag ~= "" then
                                        -- Remove # if user typed it
                                        new_tag = new_tag:gsub("^#", "")
                                        new_tag = new_tag:match("^%s*(.-)%s*$")  -- trim
                                        if new_tag ~= "" then
                                            chat_history_manager:addTagToChat(document_path, chat_id, new_tag)
                                            UIManager:show(InfoMessage:new{
                                                text = T(_("Added tag: %1"), new_tag),
                                                timeout = 1,
                                            })
                                        end
                                    end
                                    UIManager:scheduleIn(0.3, refreshMenu)
                                end,
                            },
                        },
                    },
                }

                -- A turned screen: laid out again in place with what was typed
                tag_input.onScreenResize = function(self, dimen)
                    self:reinit()
                    return true
                end

                tag_input.onSetRotationMode = function(self, rotation)
                    return self:onScreenResize(nil)
                end

                UIManager:show(tag_input)
                tag_input:onShowKeyboard()
            end,
        },
    })

    -- Done button
    table.insert(buttons, {
        {
            text = _("Done"),
            callback = function()
                if current_tags_dialog then
                    UIManager:close(current_tags_dialog)
                    current_tags_dialog = nil
                end
            end,
        },
    })

    current_tags_dialog = ButtonDialog:new{
        title = _("Manage Tags"),
        buttons = buttons,
    }
    UIManager:show(current_tags_dialog)
end

-- NOTE (review 2026-07-12): the addMessage parameter is currently DEAD — no code in this
-- function invokes it; every caller's replies run through the internal onAskQuestion below,
-- which does its own addUserMessage/queryWith (and failure rollback). The callers' closures
-- keep the rollback logic anyway so they are correct if ever wired up.
-- @param later table|nil a chat whose answer waited in Background tasks, opened
-- from there (background_chat.lua's `open`; B930): { reply = boolean, window =
-- the window its reply was sent from }. It stands over whatever window is
-- open, and it is saved and told already.
local function showResponseDialog(title, history, highlightedText, addMessage, temp_config, document_path, plugin, book_metadata, launch_context, ui_instance, later)
    -- The chat as this window is built from it: what its saves write, and what
    -- the background list opens again
    local BackgroundChat = require("koassistant.chat.background_chat")
    local this_chat = {
        title = title, history = history, text = highlightedText, config = temp_config,
        document_path = document_path, plugin = plugin, book_metadata = book_metadata,
        launch_context = launch_context, ui = ui_instance,
    }
    -- An answer that is not saved by itself, in a window to chat in: Save keeps
    -- it, and so does a reply, as in one opened with → Chat
    -- (ChatHistoryManager:autoSave)
    do
        local f = temp_config and temp_config.features
        if f and f.storage_key == "__SKIP__" and not (f.compact_view or f.dictionary_view or f.translate_view) then
            f.storage_key, f.expanded_from_skip = nil, true
        end
    end
    -- The chat's first request is answered: what kept it from searching the text (the bake,
    -- performSend), or from being answered in part, does not hold for the replies
    if temp_config then
        temp_config._whole_answer = nil
        if temp_config.features then temp_config.features._no_search_yet = nil end
    end
    -- An answer the reader sent to the background waits in the list instead
    if not later and BackgroundChat.arrived(this_chat) then return end
    -- How the reader had the window a reply was sent from (it left the screen
    -- with the reply)
    local was = later and later.window or {}

    -- For compact view (dictionary lookups), force debug OFF regardless of global setting
    -- Create a config copy for createResultText with debug disabled
    local config_for_text = temp_config or CONFIGURATION
    if config_for_text and config_for_text.features and (config_for_text.features.compact_view or config_for_text.features.dictionary_view) then
        -- Don't modify the original config, just note that debug should be off
        -- The createResultText will check show_debug_in_chat in the config
        -- We'll handle this by passing a modified config
        config_for_text = {}
        for k, v in pairs(temp_config or CONFIGURATION) do
            config_for_text[k] = v
        end
        config_for_text.features = {}
        for k, v in pairs((temp_config or CONFIGURATION).features or {}) do
            config_for_text.features[k] = v
        end
        config_for_text.features.show_debug_in_chat = false
    end
    local result_text = history:createResultText(highlightedText, config_for_text)
    -- (a reply is answered by the model the chat goes on with, B806)
    local model_info = (later and later.reply and ConfigHelper:getModelInfo(temp_config))
        or history:getModel() or ConfigHelper:getModelInfo(temp_config)

    -- Initialize chat history manager
    local chat_history_manager = ChatHistoryManager:new()

    -- Utility views (translate/compact/dictionary popups) STACK on top of an open chat
    -- viewer instead of replacing it — translating text selected inside a chat must not
    -- close the chat underneath (maintainer repro 2026-07-12; only affected viewers
    -- registered as ActiveChatViewer, which is why resumed chats appeared immune). They
    -- still take the ActiveChatViewer slot while open (their reply/update machinery
    -- checks it) and hand it back in close_callback below.
    local view_features = temp_config and temp_config.features or {}
    local is_utility_view = view_features.compact_view or view_features.dictionary_view
        or view_features.translate_view
    -- So does any answer about text selected INSIDE a window (B829): the
    -- window it was selected in stays open under the answer and gets the
    -- slot back when the answer closes. A quick action that answers as a chat
    -- (Quick Explain) closed the chat it was started in: its popup stood over
    -- the bare page, and the reader's place in that chat was gone. (The mark
    -- stays on the request's own copy: the dispatch consumes the caller's.)
    if view_features._non_document_selection == true then is_utility_view = true end
    -- So does a chat opened from Background tasks: another chat may be open,
    -- and what is typed or not saved there must not go with it
    if later then is_utility_view = true end
    local restore_active_viewer = nil
    if _G.ActiveChatViewer then
        if is_utility_view then
            restore_active_viewer = _G.ActiveChatViewer
        else
            -- Full chat viewers replace the previous one (single-chat model)
            UIManager:close(_G.ActiveChatViewer)
            _G.ActiveChatViewer = nil
        end
    end

    -- Forward declare for mutual reference
    local chatgpt_viewer
    local recreate_func

    -- Recreate function for rotation handling
    -- Takes state captured by ChatGPTViewer:captureState() and recreates the viewer
    recreate_func = function(state)
        -- Do NOT close _G.ActiveChatViewer here: _handleScreenChange already closed the
        -- viewer being recreated (and cleared its own slot). With stacked utility views,
        -- two viewers can rotate at once — the slot may hold the OTHER viewer's fresh
        -- recreation, and closing it would destroy it (review finding 2026-07-12).

        -- Re-derive the text from the live history rather than the captured snapshot:
        -- a reply that completed during the ~0.2s rotation gap was appended to history but
        -- not to state.text, so using the snapshot would drop it (the narrow B5 race).
        -- ONLY for the default chat view: translate/compact/dictionary views format their
        -- text differently (createTranslateViewText, debug-suppressed) and re-deriving would
        -- corrupt them — keep their captured snapshot verbatim.
        local recreated_text = state.text
        local sf = state.configuration and state.configuration.features
        local is_special_view = sf and (sf.translate_view or sf.compact_view
            or sf.dictionary_view or sf.simple_view)
        if not is_special_view and state.original_history and state.original_history.createResultText then
            recreated_text = state.original_history:createResultText(
                state.original_highlighted_text, state.configuration) or state.text
        end

        -- Create new viewer with captured state but new dimensions
        local new_viewer = ChatGPTViewer:new {
            title = state.title,
            text = recreated_text,
            configuration = state.configuration,
            render_markdown_override = state.render_markdown,
            show_debug_in_chat = state.show_debug_in_chat,
            -- Set BOTH property names for compatibility
            original_history = state.original_history,
            _message_history = state.original_history,
            original_highlighted_text = state.original_highlighted_text,
            reply_draft = state.reply_draft,
            selection_data = state.selection_data,  -- Preserve for "Save to Note" feature
            _plugin = state._plugin,  -- For text selection dictionary lookup
            _ui = state._ui,  -- For text selection dictionary lookup
            -- Callbacks from captured state
            onAskQuestion = state.onAskQuestion,
            save_callback = state.save_callback,
            export_callback = state.export_callback,
            tag_callback = state.tag_callback,
            pin_callback = state.pin_callback,
            star_callback = state.star_callback,
            get_pin_state = state.get_pin_state,
            get_star_state = state.get_star_state,
            settings_callback = state.settings_callback,
            update_debug_callback = state.update_debug_callback,
            -- Pass recreate function for subsequent rotations
            _recreate_func = recreate_func,
            -- where the reader was (the viewer lands there before its first paint)
            _initial_place = state.place,
            back_to_popup = state.back_to_popup,
            _kept_note = state._kept_note,
        }
        -- Set close_callback after creation so new_viewer is defined.
        -- Inherits the stacked-view restore duty (see showResponseDialog's close_callback).
        new_viewer.close_callback = function()
            if _G.ActiveChatViewer == new_viewer or _G.ActiveChatViewer == nil then
                _G.ActiveChatViewer = restore_active_viewer
            end
        end

        -- Set global reference
        _G.ActiveChatViewer = new_viewer

        -- Show the new viewer
        UIManager:show(new_viewer)
    end

    -- Check if compact view should be used
    local use_compact_view = temp_config and temp_config.features and temp_config.features.compact_view
    -- Check if dictionary view should be used (full-size with dictionary buttons)
    local use_dictionary_view = temp_config and temp_config.features and temp_config.features.dictionary_view
    -- Check if minimal buttons should be used (for dictionary popup lookups)
    local use_minimal_buttons = temp_config and temp_config.features and temp_config.features.minimal_buttons
    -- Check if translate view should be used
    local use_translate_view = temp_config and temp_config.features and temp_config.features.translate_view
    local translate_hide_quote = temp_config and temp_config.features and temp_config.features.translate_hide_quote

    -- For translate view, use special text formatting
    local display_text = result_text
    if use_translate_view then
        display_text = history:createTranslateViewText(highlightedText, translate_hide_quote)
    end

    -- Debug info should NEVER show in compact/translate view
    -- regardless of the global setting
    local show_debug = false
    if not use_compact_view and not use_dictionary_view and not use_translate_view then
        show_debug = temp_config and temp_config.features and temp_config.features.show_debug_in_chat or false
        if was.show_debug_in_chat ~= nil then show_debug = was.show_debug_in_chat end
    end

    -- Get selection data for "Save to Note" feature (only for highlight context)
    -- Must verify context is actually "highlight" to avoid stale data from previous operations
    local selection_data = nil
    local context = getPromptContext(temp_config)
    if context == "highlight" and temp_config and temp_config.features then
        selection_data = temp_config.features.selection_data
    end

    -- Ensure document_path is in configuration for export functionality
    -- This allows ChatGPTViewer to determine chat type (book/general/library)
    if temp_config and document_path then
        temp_config.document_path = document_path
    end

    -- Cache notice is now handled in MessageHistory:createResultText() so it persists through debug toggle

    -- Pin/Star helpers (closures shared by callbacks and state checkers)
    local pin_star_path = (function()
        local is_multi = temp_config and temp_config.features and temp_config.features.is_library_context
        if is_multi then return "__LIBRARY_CHATS__"
        elseif not document_path then return "__GENERAL_CHATS__"
        else return document_path end
    end)()

    -- Get last (most recent) AI response and the user prompt that preceded it
    local function getLastResponseAndPrompt()
        local msgs = history:getMessages()
        if not msgs then return "", "" end
        local last_response, last_prompt = "", ""
        for i = #msgs, 1, -1 do
            if msgs[i].role == "assistant" and msgs[i].content and last_response == "" then
                last_response = msgs[i].content
                -- Find the user prompt that preceded this response
                for j = i - 1, 1, -1 do
                    if msgs[j].role == "user" and not msgs[j].is_context then
                        last_prompt = msgs[j].content or ""
                        break
                    end
                end
                break
            end
        end
        return last_response, last_prompt
    end

    -- Check if last AI response is already pinned; returns (is_pinned, pin_id)
    local function getPinState()
        local last_response = getLastResponseAndPrompt()
        if last_response == "" then return false, nil end
        local ok_pm, PinnedManager = pcall(require, "koassistant.artifacts.pinned_manager")
        if not ok_pm or not PinnedManager then return false, nil end
        local pinned = PinnedManager.getPinnedForDocument(pin_star_path)
        for _idx, pin in ipairs(pinned) do
            -- Strip trailing newline from loaded content (writeLongString legacy)
            local pin_result = pin.result or ""
            if pin_result:sub(-1) == "\n" then
                pin_result = pin_result:sub(1, -2)
            end
            if pin_result == last_response then
                return true, pin.id
            end
        end
        return false, nil
    end

    -- Check if chat is starred; returns is_starred
    local function getStarState()
        if not history.chat_id then return false end
        local chat = chat_history_manager:getChatById(pin_star_path, history.chat_id)
        return chat and chat.starred == true or false
    end

    chatgpt_viewer = ChatGPTViewer:new {
        title = title .. " (" .. model_info .. ")",
        text = display_text,
        configuration = temp_config or CONFIGURATION,  -- Pass configuration for debug toggle
        show_debug_in_chat = show_debug,
        compact_view = use_compact_view,  -- Use compact height for dictionary lookups
        dictionary_view = use_dictionary_view,  -- Full-size with dictionary buttons
        minimal_buttons = use_minimal_buttons,  -- Use minimal buttons for dictionary lookups
        translate_view = use_translate_view,  -- Use translate view for translations
        translate_hide_quote = translate_hide_quote,  -- Initial hide state for original text
        selection_data = selection_data,  -- For "Save to Note" feature
        -- Land on the reply when the setting allows, the FIRST answer included
        -- (B561, 2026-11-06): a long question or highlight puts the answer on
        -- page 2, and the reader came for the answer (the question is one
        -- step back). The landing is a no-op when the reply is on page 1.
        scroll_to_last_question = ChatGPTViewer.startsOnReply(history, temp_config and temp_config.features,
            later and later.reply),
        render_markdown_override = was.render_markdown,
        session_web_search_override = was.session_web_search_override,
        session_tools_override = was.session_tools_override,
        -- Set BOTH property names for compatibility:
        -- original_history: used by toggleDebugDisplay, toggleHighlightVisibility, etc.
        -- _message_history: used by expandToFullView for text regeneration
        original_history = history,
        _message_history = history,
        original_highlighted_text = highlightedText,
        _plugin = plugin,  -- For text selection dictionary lookup
        _ui = ui_instance,  -- For text selection dictionary lookup
        _recreate_func = recreate_func, -- For rotation handling
        settings_callback = function(path, value)
            -- Update plugin settings if plugin instance is available
            if plugin and plugin.settings then
                local parts = {}
                for part in path:gmatch("[^.]+") do
                    table.insert(parts, part)
                end
                
                -- Navigate to the setting and update it
                local setting = plugin.settings
                for i = 1, #parts - 1 do
                    setting = setting:readSetting(parts[i]) or {}
                end
                
                -- Update the final value
                if setting then
                    local existing = plugin.settings:readSetting(parts[1]) or {}
                    if #parts == 2 then
                        existing[parts[2]] = value
                    end
                    plugin.settings:saveSetting(parts[1], existing)
                    plugin.settings:flush()
                    
                    -- Also update configuration object
                    plugin:updateConfigFromSettings()

                    -- Update temp_config if it exists
                    if temp_config and temp_config.features and parts[1] == "features" and parts[2] == "show_debug_in_chat" then
                        temp_config.features.show_debug_in_chat = value
                    end
                end
            end
        end,
        update_debug_callback = function(enabled)
            -- Update debug display setting in history if available
            if history and history.show_debug_in_chat ~= nil then
                history.show_debug_in_chat = enabled
            end
        end,
        -- (without: this one send leaves out web search or book tools, the
        -- "Try again without …" row of a failed reply)
        onAskQuestion = function(viewer, question, access_ok, without)
            -- Use the viewer's configuration (which may have been updated by expand)
            -- This is critical for compact→full view transition to work correctly
            local cfg = viewer.configuration or temp_config or CONFIGURATION

            -- An answer of this chat waits in Background tasks: it goes on from there
            if not access_ok and not BackgroundChat.mayReply(history, pin_star_path) then
                viewer.reply_draft = question
                return
            end
            -- (with a part of the book's text attached there is nothing to look up)
            without = require("koassistant.ui.book_part").without(without)

            -- Reply-time Quick overrides (parity §8c, "live parts"): the chat's
            -- cfg can share identity with the module config (freeform chats
            -- without Send-time overrides), so REBASE onto a private copy on
            -- first use (privateChatConfig, the one copy of that rule), then
            -- apply model/reasoning/preset picks. Runs BEFORE the explicit
            -- Web/Tools reply toggles below so those still win.
            do
                local qf = cfg.features
                -- Presence checks, NOT truthiness: ⚡ OFF is an EXPLICIT false
                -- (counteract) and must reach the helper — truthiness here
                -- silently skipped it and the baked quick model went out
                -- unchanged (maintainer device log 2026-07-20).
                if qf and (qf._session_quick_answer ~= nil
                    or qf._session_reasoning ~= nil
                    or qf._session_model ~= nil
                    or qf._quick_reply_orig ~= nil) then
                    -- Runtime self-require on purpose (zero new upvalues — the
                    -- enclosing closures sit near LuaJIT's 60-upvalue cap).
                    local D = require("koassistant.ui.dialogs")
                    cfg = D.privateChatConfig(viewer, cfg)
                    D.applyQuickReplyOverrides(cfg, plugin)
                end
            end
            -- The Reply box's own Web and Text buttons, for this chat's replies
            -- (they win over the Quick preset). Before the question below, which
            -- asks for the book's text when this reply searches it in two steps;
            -- _tools_active is what BookToolRunner.shouldUse reads
            if viewer.session_web_search_override ~= nil then
                cfg.enable_web_search = viewer.session_web_search_override
            end
            if viewer.session_tools_override ~= nil then
                cfg.features = cfg.features or {}
                cfg.features._tools_active = viewer.session_tools_override
            end

            -- A reply that goes to another provider than the one that answered
            -- this chat so far (B806: a model picked in the chat window, the
            -- Quick preset's model) is asked first what a chat reopened from
            -- the history is asked: the chat's stored context goes there too.
            -- And one that searches the book in two steps asks for the book's text,
            -- as the input window's Send does (B964). Cancel keeps what was typed in
            -- the reply box.
            if not access_ok and require("koassistant.ui.data_access").beforeReply(plugin, {
                    history = history, features = cfg.features,
                    provider = cfg.provider or cfg.default_provider,
                    path = document_path, ui = ui_instance,
                    search = not (without and without.tools) and BookToolRunner.asksFirst(cfg, ui_instance),
                    looks_up = not (without and without.tools)
                        and BookToolRunner.shouldUse(cfg, ui_instance, { offer = true }),
                    on_cancel = function() viewer.reply_draft = question end,
                }, function() viewer.onAskQuestion(viewer, question, "given", without) end) then
                return
            end
            -- The pictures that go with it (B085): whether this chat's model
            -- reads them, and whether they may go (access_ok = true: all of it
            -- is answered, "given": what the chat was given before is)
            if access_ok ~= true and require("koassistant.ui.picture_menu").beforeReply(plugin, {
                    history = history, features = cfg.features,
                    provider = cfg.provider or cfg.default_provider,
                    model = require("koassistant.request.model_constraints").dispatchModel(cfg),
                    path = document_path, ui = ui_instance,
                    on_cancel = function() viewer.reply_draft = question end,
                    pick = function(provider, model) viewer:pickChatModel(provider, model) end,
                    again = function() viewer.onAskQuestion(viewer, question, nil, without) end,
                }, function() viewer.onAskQuestion(viewer, question, true, without) end) then
                return
            end

            -- Note: Loading dialog is now handled by handleNonStreamingBackground in gpt_query.lua
            -- which shows a cancellable dialog for non-streaming requests

            -- Function to update the viewer with new content
            local function updateViewer()
                -- Check if our global reference is still the same
                if _G.ActiveChatViewer == viewer then
                    -- Always close the existing viewer
                    UIManager:close(viewer)
                    _G.ActiveChatViewer = nil

                    -- Use viewer's configuration for replies (respects expand view changes)
                    local viewer_cfg = viewer.configuration or temp_config or CONFIGURATION

                    -- A8 landing rule (maintainer 2026-08-12: streamed replies too —
                    -- round 1's streamed-keeps-bottom carve-out is REVERTED): every
                    -- follow-up reply lands at the START of the new exchange (last
                    -- "▶ User:" turn). During streaming the view still follows the
                    -- growing text; the completion viewer then re-anchors on the
                    -- exchange. The scroll_to_last_message toggle keeps governing the
                    -- OPEN/resume paths only.
                    local to_last_question = ChatGPTViewer.startsOnReply(history, nil, true)
                    logger.dbg("KOAssistant: reply landing — to_last_question:",
                        to_last_question and true or false)
                    -- Create a new viewer with updated content
                    local new_viewer = ChatGPTViewer:new {
                        -- the model that answered this reply (B806: a chat's
                        -- model can be changed in the window)
                        title = title .. " (" .. (ConfigHelper:getModelInfo(viewer_cfg) or model_info) .. ")",
                        text = history:createResultText(highlightedText, viewer_cfg),
                        configuration = viewer_cfg,  -- Use viewer's config to maintain state after expand
                        scroll_to_last_question = to_last_question,
                        scroll_to_bottom = not to_last_question,
                        -- Per-chat view mode survives the reply — the config
                        -- table can't carry it (settings re-merge), see
                        -- ChatGPTViewer init's override-first rule
                        render_markdown_override = viewer.render_markdown,
                        show_debug_in_chat = viewer.show_debug_in_chat,
                        -- Set BOTH property names for compatibility:
                        -- original_history: used by toggleDebugDisplay, toggleHighlightVisibility, etc.
                        -- _message_history: used by expandToFullView for text regeneration
                        original_history = history,
                        _message_history = history,
                        original_highlighted_text = highlightedText,
                        _plugin = viewer._plugin,  -- For text selection dictionary lookup
                        _ui = viewer._ui,  -- For text selection dictionary lookup
                        _recreate_func = recreate_func, -- For rotation handling
                        settings_callback = viewer.settings_callback,
                        update_debug_callback = viewer.update_debug_callback,
                        onAskQuestion = viewer.onAskQuestion,
                        save_callback = viewer.save_callback,
                        export_callback = viewer.export_callback,
                        tag_callback = viewer.tag_callback,
                        pin_callback = viewer.pin_callback,
                        star_callback = viewer.star_callback,
                        get_pin_state = viewer.get_pin_state,
                        get_star_state = viewer.get_star_state,
                        selection_data = viewer.selection_data,  -- Preserve for "Save to Note" feature
                        session_web_search_override = viewer.session_web_search_override,  -- Preserve session override
                        session_tools_override = viewer.session_tools_override,  -- Preserve session override
                    }
                    -- Set close_callback after creation so new_viewer is defined.
                    -- Inherits the stacked-view restore duty (see the outer close_callback).
                    new_viewer.close_callback = function()
                        if _G.ActiveChatViewer == new_viewer or _G.ActiveChatViewer == nil then
                            _G.ActiveChatViewer = restore_active_viewer
                        end
                    end

                    -- Set global reference to new viewer
                    _G.ActiveChatViewer = new_viewer

                    -- Show the new viewer
                    UIManager:show(new_viewer)
                else
                    -- The active-viewer slot diverged while this reply was in flight
                    -- (screen rotation recreated the viewer via recreate_func, or a utility
                    -- view stacked on top). History and disk are updated below regardless;
                    -- without this branch the reply is silently never rendered and only
                    -- close/reopen recovers it (B5).
                    local target
                    if _G.ActiveChatViewer and _G.ActiveChatViewer.original_history == history then
                        -- Rotation recreated the viewer for THIS chat — render the live slot.
                        target = _G.ActiveChatViewer
                    elseif viewer and viewer.original_history == history then
                        -- A different viewer holds the slot (e.g. a stacked utility view);
                        -- the original reply viewer is still alive underneath — re-render it
                        -- so the reply is present when the stacked view is dismissed.
                        target = viewer
                    end
                    if target and target.update then
                        logger.dbg("KOAssistant: onAskQuestion fallback render — ActiveChatViewer slot changed under an in-flight reply")
                        local viewer_cfg = target.configuration or temp_config or CONFIGURATION
                        -- Same A8 landing rule as the main branch: land on the exchange
                        target:update(history:createResultText(highlightedText, viewer_cfg), false)
                        if target.scrollToLastQuestion then
                            UIManager:scheduleIn(0.15, function()
                                if target.scroll_text_w then target:scrollToLastQuestion() end
                            end)
                        end
                    else
                        logger.warn("KOAssistant: onAskQuestion could not render the reply into a live viewer for this chat")
                    end
                end
            end

            -- Attach chip on replies (parity slice (b)): staged attachments ride as
            -- their own is_context message BEFORE the reply turn, then the module
            -- list is cleared so the next reply doesn't re-attach (a reply has no
            -- fresh-dialog-open to clear it, unlike the input dialog). Inline require
            -- (60-upvalue cap). The list is empty unless the user staged via the reply
            -- Attach chip — every initial-send site consume-and-clears.
            -- (runtime self-require: the reply's helpers stand further down)
            local D = require("koassistant.ui.dialogs")
            local send_cfg = without and D.withoutExtras(cfg, without) or cfg
            do
                local A = require("koassistant.request.attachments")
                -- The notebook's consent, again, for the provider this reply goes to
                local attach_kinds = A.addTo(history, A.forProvider(A.getList(), cfg.features,
                    cfg.provider or cfg.default_provider, ui_instance), send_cfg.features, document_path)
                if attach_kinds then
                    -- (what it holds joins the chat's record of what it was given)
                    history.data_kinds = require("koassistant.ui.data_access").joinKinds(
                        history.data_kinds, attach_kinds)
                    A.clear()
                end
            end

            -- Process the question with callback for streaming support
            -- IMPORTANT: Use viewer's cfg for the query, not the closure-captured temp_config
            -- This ensures expanded views use large_stream_dialog=true
            history:addUserMessage(question, false)
            this_chat.config = cfg
            -- The window that shows this chat now (a turned screen builds it again)
            local function shownWindow()
                local active = _G.ActiveChatViewer
                if active and active.original_history == history then return active end
                return viewer
            end
            local sent
            local function answered(success, answer, err, reasoning, web_search_used)
                if success and answer and answer ~= "" then
                    history:addAssistantMessage(answer, ConfigHelper:getModelInfo(send_cfg), reasoning, ConfigHelper:buildDebugInfo(send_cfg), web_search_used)
                    -- the provider that answered is now this one (B806: what
                    -- the next reply's question and the saved chat go by)
                    if history.provider then
                        history.provider = cfg.provider or cfg.default_provider or history.provider
                    end
                    BookToolRunner.recordRead(history, web_search_used)

                    -- Sent to the background: the chat waits in the list (B930)
                    if BackgroundChat.arrived(this_chat, sent) then return end

                    local should_auto_save = ChatHistoryManager.savesByItself(cfg.features, true)

                    -- Clear expanded_from_skip BEFORE recreating viewer, so new viewer
                    -- renders "Autosaved" (disabled) once auto-save will handle it
                    if cfg.features and cfg.features.expanded_from_skip and should_auto_save then
                        cfg.features.expanded_from_skip = nil
                    end

                    updateViewer()

                    -- Warn once if conversation context is getting large
                    if history:getAssistantTurnCount() > 1
                        and not history._context_warning_shown then
                        local system_text = cfg.system and cfg.system.text or ""
                        local token_estimate = history:estimateTokens(system_text)
                        if token_estimate > 50000 then
                            history._context_warning_shown = true
                            local token_k = math.floor(token_estimate / 1000)
                            UIManager:show(InfoMessage:new{
                                text = T(_("This conversation is using approximately %1K tokens. Each follow-up resends the full history. Consider starting a new chat to reduce costs and maintain quality."), token_k),
                            })
                        end
                    end

                    -- Auto-save after each follow-up message if enabled
                    chat_history_manager:autoSave(this_chat, true)
                else
                    -- Roll the unanswered question back out of the history so it can't
                    -- silently ride into the next request (cancelled/failed replies).
                    -- It goes back into the reply box, beside the reason (B618).
                    history:removeLastUserMessage()
                    closeLoadingDialog()
                    if BackgroundChat.failed(history, err) then return end
                    D.showReplyError(shownWindow, question, err, D.retryOffer(send_cfg, ui_instance), function(window, dropped)
                        window.onAskQuestion(window, question, true, dropped or without)
                    end)
                end
            end
            -- The reply may leave its waiting window, and this one with it (B930)
            local function send(live_plugin, live_ui)
                BookToolRunner.queryWith(queryChatGPT,
                    require("koassistant.ui.data_access").sendableMessages(history:getMessages(), cfg.features),
                    send_cfg, answered, live_plugin, live_ui)
            end
            sent = BackgroundChat.offerReply({
                config = send_cfg, history = history, question = question, window = shownWindow,
                resend = function() send(BackgroundChat.nowOpen(this_chat, send_cfg)) end,
                reopen = function(draft)
                    BackgroundChat.open(this_chat, { reply = true, window = sent.window, draft = draft })
                end,
            })
            send(plugin, ui_instance)

            -- For non-streaming, the callback was already called, viewer will be updated
        end,
        save_callback = function()
            -- Must check the ACTIVE viewer's config, not temp_config, because expandToFullView
            -- creates a new config with expanded_from_skip that temp_config doesn't have
            local viewer = _G.ActiveChatViewer
            local viewer_features = viewer and viewer.configuration and viewer.configuration.features
            local expanded_from_skip = viewer_features and viewer_features.expanded_from_skip

            if expanded_from_skip or history.chat_id then
                -- Save directly without dialog:
                -- - expanded-from-skip: document path is known from expand
                -- - chat already has ID: was saved before, just update it
                -- Library chats have no document_path; route them to the library store, not general
                -- (audit C1: without this, Save duplicated the chat into general storage and
                --  getChatById searched the wrong store, dropping tags/title continuity).
                local is_library_context = temp_config and temp_config.features and temp_config.features.is_library_context
                local save_path = document_path
                    or (is_library_context and "__LIBRARY_CHATS__")
                    or "__GENERAL_CHATS__"
                local success, save_result = pcall(function()
                    return chat_history_manager:saveConversation(history, {
                        path = save_path, config = viewer and viewer.configuration or temp_config, ui = ui_instance,
                        book_metadata = book_metadata, launch_context = launch_context,
                        highlighted_text = highlightedText,
                    })
                end)
                if success and save_result then
                    -- Mark as saved so auto_save_chats applies to future replies
                    if viewer_features then
                        viewer_features.chat_saved = true
                        if expanded_from_skip then
                            viewer_features.expanded_from_skip = nil
                        end
                    end
                    -- Button text: "Autosaved" if auto-save will handle future replies, else "Saved"
                    local will_auto_save = viewer_features and (
                        viewer_features.auto_save_all_chats ~= false or
                        viewer_features.auto_save_chats ~= false
                    )
                    local button_text = will_auto_save and _("Autosaved") or _("Saved")
                    -- (the button's words wherever it is: on the row or under More…)
                    viewer._saved_label = button_text
                    local save_button = viewer.button_table and viewer.button_table:getButtonById("save_chat")
                    if save_button then
                        viewer:_relabelButton("save_chat", button_text)
                        save_button:disable()
                        UIManager:setDirty(viewer, function()
                            return "ui", save_button.dimen
                        end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = _("Failed to save chat"),
                        timeout = 2,
                    })
                end
            elseif temp_config and temp_config.features and temp_config.features.auto_save_all_chats ~= false then
                UIManager:show(InfoMessage:new{
                    text = T("Auto-save all chats is on - this can be changed in the settings"),
                    timeout = 3,
                })
            else
                -- First-time manual save with dialog (no chat_id yet). Use the
                -- viewer's LIVE config, not the creation-time temp_config: the
                -- first reply-time Quick pick rebases viewer.configuration to a
                -- new copy and strips the session state from the old table —
                -- capturing control_state from temp_config would save nothing
                -- (round-2 gate CONFIRMED-2).
                local is_general_context = temp_config and temp_config.features and temp_config.features.is_general_context or false
                createSaveDialog(document_path, history, chat_history_manager, is_general_context, book_metadata, launch_context, highlightedText, ui_instance, (viewer and viewer.configuration) or temp_config)
            end
        end,
        export_callback = function()
            -- Copy chat using user's export settings
            local Device = require("device")
            local Notification = require("ui/widget/notification")
            local features = temp_config and temp_config.features or {}
            local content = features.copy_content or "full"
            local style = features.export_style or "markdown"

            -- Helper to perform the copy
            local function doCopy(selected_content)
                local Export = require("koassistant.chat.export")
                -- Extract books_info for library context
                local books_info = features.is_library_context and features.books_info or nil
                local data = Export.fromHistory(history, highlightedText, book_metadata, books_info)
                local text = Export.format(data, selected_content, style)

                if text then
                    Device.input.setClipboardText(text)
                    UIManager:show(Notification:new{
                        text = _("Copied"),
                        timeout = 2,
                    })
                end
            end

            if content == "ask" then
                -- Show content picker dialog
                local content_dialog
                local options = {
                    { value = "full", label = require("koassistant.core.constants").contentLabel("full") },
                    { value = "qa", label = require("koassistant.core.constants").contentLabel("qa") },
                    { value = "response", label = _("Last response only") },
                    { value = "everything", label = _("Everything (debug)") },
                }

                local buttons = {}
                for _idx, opt in ipairs(options) do
                    table.insert(buttons, {
                        {
                            text = opt.label,
                            callback = function()
                                UIManager:close(content_dialog)
                                doCopy(opt.value)
                            end,
                        },
                    })
                end
                table.insert(buttons, {
                    {
                        text = _("Cancel"),
                        callback = function()
                            UIManager:close(content_dialog)
                        end,
                    },
                })

                content_dialog = ButtonDialog:new{
                    title = _("Copy Content"),
                    buttons = buttons,
                }
                UIManager:show(content_dialog)
            else
                doCopy(content)
            end
        end,
        tag_callback = function()
            local Notification = require("ui/widget/notification")
            -- If chat not saved yet, force-save first
            if not history.chat_id then
                local viewer = _G.ActiveChatViewer
                if viewer and viewer.save_callback then
                    viewer.save_callback()
                end
                if not history.chat_id then
                    UIManager:show(Notification:new{
                        text = _("Save the chat first to add tags"),
                        timeout = 2,
                    })
                    return
                end
            end

            -- Show tag management dialog for this chat
            local chat_id = history.chat_id

            -- Get effective document path
            local effective_path = document_path
            if not effective_path then
                local tf = temp_config and temp_config.features
                if tf and tf.is_general_context then
                    effective_path = "__GENERAL_CHATS__"
                elseif tf and tf.is_library_context then
                    effective_path = "__LIBRARY_CHATS__"
                else
                    UIManager:show(InfoMessage:new{
                        text = _("Cannot tag: no document context"),
                        timeout = 2,
                    })
                    return
                end
            end

            showTagsMenu(effective_path, chat_id, chat_history_manager)
        end,
        get_pin_state = getPinState,
        get_star_state = getStarState,
        pin_callback = function()
            local Notification = require("ui/widget/notification")
            local last_response, last_prompt = getLastResponseAndPrompt()
            if last_response == "" then
                UIManager:show(Notification:new{
                    text = _("No response to pin"),
                    timeout = 2,
                })
                return
            end

            local PinnedManager = require("koassistant.artifacts.pinned_manager")
            local is_pinned, existing_pin_id = getPinState()

            if is_pinned then
                -- Unpin
                if PinnedManager.removePin(pin_star_path, existing_pin_id) then
                    UIManager:show(Notification:new{
                        text = _("Unpinned from Artifacts"),
                        timeout = 2,
                    })
                end
            else
                -- Pin last AI response — show naming dialog
                local default_name = history:getPinTitle() or ""

                local pin_name_dialog
                pin_name_dialog = InputDialog:new{
                    title = _("Pin as Artifact"),
                    input = default_name,
                    input_hint = _("Enter a name for this artifact"),
                    buttons = {
                        {
                            {
                                text = _("Cancel"),
                                id = "close",
                                callback = function()
                                    UIManager:close(pin_name_dialog)
                                end,
                            },
                            {
                                text = _("Pin"),
                                is_enter_default = true,
                                callback = function()
                                    local pin_name = pin_name_dialog:getInputText()
                                    if not pin_name or pin_name == "" then
                                        UIManager:show(require("ui/widget/infomessage"):new{
                                            text = _("Please enter a name."),
                                            timeout = 2,
                                        })
                                        return
                                    end
                                    if #pin_name > 80 then pin_name = pin_name:sub(1, 80) end
                                    UIManager:close(pin_name_dialog)

                                    local is_multi = temp_config and temp_config.features and temp_config.features.is_library_context
                                    -- the kinds the chat's context carried are the pin's stamps (B395 slice 5)
                                    local pin_stamps = require("koassistant.ui.data_access").stampsFromKinds(history.data_kinds)
                                    local pin_entry = {
                                        id = PinnedManager.generateId(),
                                        name = pin_name,
                                        action_id = history.prompt_action or "chat",
                                        action_text = history.prompt_action or _("Chat"),
                                        result = last_response,
                                        user_prompt = last_prompt,
                                        timestamp = os.time(),
                                        model = history:getModel() or "",
                                        provider = history.provider or (temp_config and temp_config.provider),
                                        chat_id = history.chat_id or history.conversation_id,
                                        used_book_text = pin_stamps.used_book_text,
                                        used_highlights = pin_stamps.used_highlights,
                                        used_annotations = pin_stamps.used_annotations,
                                        used_notebook = pin_stamps.used_notebook,
                                        context_type = is_multi and "library" or (document_path and "book" or "general"),
                                        book_title = book_metadata and book_metadata.title,
                                        book_author = book_metadata and book_metadata.author,
                                        document_path = pin_star_path,
                                    }

                                    if PinnedManager.addPin(pin_star_path, pin_entry) then
                                        UIManager:show(Notification:new{
                                            text = _("Pinned to Artifacts"),
                                            timeout = 2,
                                        })
                                    else
                                        UIManager:show(Notification:new{
                                            text = _("Failed to pin"),
                                            timeout = 2,
                                        })
                                    end
                                end,
                            },
                        },
                    },
                }
                UIManager:show(pin_name_dialog)
                pin_name_dialog:onShowKeyboard()
            end
        end,
        star_callback = function()
            local Notification = require("ui/widget/notification")
            -- If chat not saved yet, force-save first
            if not history.chat_id then
                local viewer = _G.ActiveChatViewer
                if viewer and viewer.save_callback then
                    viewer.save_callback()
                end
                if not history.chat_id then
                    UIManager:show(Notification:new{
                        text = _("Save the chat first to star it"),
                        timeout = 2,
                    })
                    return
                end
            end

            local is_starred = getStarState()
            if is_starred then
                chat_history_manager:unstarChat(pin_star_path, history.chat_id)
                UIManager:show(Notification:new{
                    text = _("Chat unstarred"),
                    timeout = 2,
                })
            else
                chat_history_manager:starChat(pin_star_path, history.chat_id)
                UIManager:show(Notification:new{
                    text = _("Chat starred"),
                    timeout = 2,
                })
            end
        end,
        close_callback = function()
            -- Hand the slot back to the chat viewer a utility view stacked over (nil in
            -- the normal, non-stacked case). Also fills an EMPTY slot: the expand-view
            -- wrapper (chatgptviewer expandToFullView) nils the slot before
            -- delegating here, so equality alone could never restore.
            if _G.ActiveChatViewer == chatgpt_viewer or _G.ActiveChatViewer == nil then
                _G.ActiveChatViewer = restore_active_viewer
            end
        end
    }

    -- Minimal popup view (Minimal Popup settings): registered highlight actions
    -- open their response in a chrome-less popup next to the selection (or in
    -- a panel at the foot of the screen, minimal_popup_style); tapping it
    -- opens this full viewer. Eligibility (registration, highlight launch,
    -- not full-page translate) was decided at dispatch (createTempConfig,
    -- _minimal_popup_eligible); the fit decision is made HERE because it needs
    -- the finished response ("When it fits" = only_if_fits below — the popup
    -- reports whether the whole response fits under its height cap, measured
    -- laid out, so script density and font size are handled by construction;
    -- "Always" shows it whatever its length, scrolling). The viewer is
    -- fully built either way — the popup only defers showing it, so expand
    -- keeps every callback/history wire intact and dismissing leaves
    -- ActiveChatViewer untouched (no restore needed: it was never claimed).
    -- The popup's content is this viewer's own drawing of the answer
    -- (answerWidget): what the window would show, in the popup's frame.
    local mp_f = temp_config and temp_config.features
    local use_minimal_popup = not later and mp_f and mp_f._minimal_popup_eligible == true
        and not mp_f.is_full_page_translate
    -- Text selected in a window (B819): this answer's alone. It leaves the
    -- config here, so that nothing run later from this chat's window stands
    -- by a selection that is gone.
    local window_selection = mp_f and mp_f._window_selection
    if mp_f then mp_f._window_selection = nil end
    if use_minimal_popup and not window_selection then
        -- Dict-window guard: a DictQuickLookup on screen covers the book, so an
        -- anchored popup buys nothing there (and drops the compact viewer's
        -- dict buttons for nothing) — skip whenever one is open at show time.
        -- Launches where the book is visible (highlight menu, dictionary
        -- bypass, gesture) keep the popup. State is checked at RESPONSE time,
        -- so a dict window closed while the request ran correctly un-skips.
        local ok_dql, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
        if ok_dql and DictQuickLookup and DictQuickLookup.window_list
                and #DictQuickLookup.window_list > 0 then
            use_minimal_popup = false
        end
    end
    -- The dispatch gate disabled streaming for the popup's own request only;
    -- REPLIES are a regular chat and must follow the user's streaming setting
    -- again. Restore BEFORE any show path: most popup-registered actions build
    -- a plain viewer whose Reply is immediate, so the expand-button resets
    -- never run for them (device 2026-08-17). Spelled out, not
    -- `cond and false or nil` (that idiom always yields nil).
    if mp_f and mp_f._minimal_popup_eligible then
        local gf = plugin and plugin.settings
            and plugin.settings:readSetting("features")
        if gf and gf.enable_streaming == false then
            mp_f.enable_streaming = false
        else
            mp_f.enable_streaming = nil
        end
    end
    -- An answer kept as a note automatically (Saved Answers & Anki: Auto-save
    -- Answers as Notes): the actions the reader ticked, read now (the popup's
    -- own switch writes the same list). Saved before the answer is shown, so the popup's
    -- mark arrives ticked; a cut-off answer is not kept unasked. One that
    -- waited in the background is kept when it is opened, while its book is
    -- the open one; a reply never is.
    local kept_note, auto_switch
    local note_action = mp_f and not (later and later.reply) and mp_f._note_action
    if note_action and plugin and plugin.settings and chatgpt_viewer:canKeepNote() then
        local function autoOn()
            local gf = plugin.settings:readSetting("features") or {}
            return Constants.resolveAutoNoteActions(gf.auto_note_actions)[note_action] == true
        end
        if autoOn() and not temp_config._not_saved then
            -- the passage becomes a highlight: the selection's mark comes off first
            require("koassistant.ui.selection_mark").clear()
            kept_note = chatgpt_viewer:keepAsNote()
        end
        auto_switch = {
            text = function()
                return T(_("%1: %2"), T(_("Auto-save %1 answers"), history.prompt_action or note_action),
                    autoOn() and _("On") or _("Off"))
            end,
            flip = function()
                plugin:_toggleAutoNoteAction(note_action)
                return autoOn()
            end,
        }
    end
    local popup_shown = false
    if use_minimal_popup then
        local picked = require("koassistant.request.pictures").passage(mp_f, highlightedText)
        popup_shown = require("koassistant.ui.minimal_popup").showForResponse({
            history = history,
            viewer = chatgpt_viewer,
            style = mp_f.minimal_popup_style,
            selection_data = selection_data,
            place = picked and picked.place or nil,
            window_selection = window_selection,
            ui = ui_instance,
            only_if_fits = require("koassistant.core.constants").minimalPopupMode(mp_f) == "short",
            kept = kept_note,
            auto = auto_switch,
            -- (asked when the popup's own settings panel closes: turned off
            -- there for this action's answers, the answer goes to its window)
            off = function()
                local gf = plugin and plugin.settings and plugin.settings:readSetting("features") or mp_f
                return not Constants.answersInPopup(gf, note_action)
            end,
            on_expand = function(back)
                chatgpt_viewer.back_to_popup = back
                _G.ActiveChatViewer = chatgpt_viewer
                UIManager:show(chatgpt_viewer)
            end,
        })
    end
    if not popup_shown then
        -- the full window takes the answer: no mark is left on the page under
        -- it, or in the window the text was selected in (a chat opened from
        -- Background tasks has none: a mark there is another run's)
        if window_selection and type(window_selection.clear) == "function" then
            window_selection.clear()
        elseif not later then
            require("koassistant.ui.selection_mark").clear()
        end
        -- Set global reference
        _G.ActiveChatViewer = chatgpt_viewer

        -- Show the viewer
        UIManager:show(chatgpt_viewer)
        -- No mark to show it in a full window: say that the answer was kept
        if kept_note and not kept_note.already then
            UIManager:show(require("ui/widget/notification"):new{
                text = kept_note.created and _("Saved as a note") or _("Added to the highlight's note"),
                timeout = 2,
            })
        end
    end

    -- Auto-save if enabled, once the window is on screen (a chat that waited in
    -- the background was saved when its answer came)
    if not later and ChatHistoryManager.savesByItself(temp_config and temp_config.features) then
        UIManager:scheduleIn(0.1, function() chat_history_manager:autoSave(this_chat) end)
    end
end

-- Helper function to build consolidated messages
-- Delegates to shared MessageBuilder module for consistency with test framework
-- @param prompt: The prompt definition
-- @param context: The context type (highlight, book, library, general)
-- @param data: Context-specific data (highlighted_text, book_metadata, etc.)
-- @param system_prompt: Optional system prompt override
-- @param domain_context: Optional domain context text to prepend
-- @param using_new_format: If true, skip domain/system (they go in system array instead)
local function buildConsolidatedMessage(prompt, context, data, system_prompt, domain_context, using_new_format)
    return MessageBuilder.build({
        prompt = prompt,
        context = context,
        data = data,
        system_prompt = system_prompt,
        domain_context = domain_context,
        using_new_format = using_new_format,
    })
end

-- The book a run's per-book settings are read from and its answer is saved
-- with, by the run's context (getPromptContext). One reader for the two sites
-- of handlePredefinedPrompt that need it: the refusal of a second run of a
-- result that is on its way, and the per-book values further down.
-- A highlight always belongs to the open book, so ui.document.file wins there:
-- book_metadata on the shared configuration can be stale from an earlier file-browser/
-- book-level action on a DIFFERENT book (quick actions and the dictionary popup don't
-- repopulate it), which would resolve every per-book setting against the wrong book's
-- sidecar. Other contexts keep preferring book_metadata.file (file browser/artifact
-- target); book-level entries repopulate it for their target before reaching here.
local function runBookFile(context, features, ui)
    if context == "highlight" then
        -- A chat or an AI Wiki article about an X-Ray entry is a highlight
        -- request whose "highlight" belongs to the entry's book, which need not
        -- be the open one (a Book Hub's or a group's X-Ray beside another open
        -- book): the request took the open book's domain, languages, research
        -- mode and spoiler posture, and judged the nearby-text gate for it,
        -- while its text came from the entry's book (the shared-state map,
        -- 2026-11-12). The same for text selected inside a window (B829): the
        -- run is the window's book's, or no book's for a general or a library
        -- chat's window. Such a request names its book; any other highlight is
        -- a passage of the open book.
        return require("koassistant.books.book_settings").highlightRunBook(features, ui)
    elseif context == "general" or context == "library" then
        -- no book: a general or library action beside an open book took that
        -- book's domain, background and research mode (B453)
        return nil
    end
    return (features and features.book_metadata and features.book_metadata.file)
        or (ui and ui.document and ui.document.file)
end

-- ---------------------------------------------------------------------------
-- An action's run can leave its waiting window (B930)
-- ---------------------------------------------------------------------------
-- The list, the button and the telling are koassistant/ui/background_tasks.lua;
-- here is what only the action runner knows: which run saves what and where,
-- how that result is opened again, and which run is a chat's (the rest of a
-- chat is background_chat.lua's).

-- A reader's own cancel
local function isUserCancel(err) return Constants.isUserCancel(err) end

-- The place a run saves its answer at, as Background tasks names it: the kind
-- ("xray" for the book's own X-Ray, "artifact" for every other saved answer),
-- the key of the place, and the section's scope for a run on a section. Nil
-- for a run that saves nothing with a book. ONE reader of that rule, for the
-- offer and for the refusal of a second run of the same result.
local function savedResultPlace(action, features, cache_file, cache_enabled)
    if not (action and cache_file) then return nil end
    local scope = features and (features._section_scope or features._section_xray)
    if not (type(scope) == "table" and scope.cache_key) then scope = nil end
    if not (scope or cache_enabled or action.cache_as_xray
            or action.cache_as_analyze or action.cache_as_summary) then
        return nil
    end
    if action.cache_as_xray and not scope then return "xray", cache_file, nil end
    -- (the analysis and the summary are listed, opened and deleted under the
    -- name of the place other actions read them from)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local name = scope and scope.cache_key
        or (action.cache_as_analyze and ActionCache.ANALYZE_CACHE_KEY)
        or (action.cache_as_summary and ActionCache.SUMMARY_CACHE_KEY)
        or action.id
    if not name then return nil end
    return "artifact", require("koassistant.ui.background_tasks").artifactKey(cache_file, name), scope
end

-- The result a run is about to make is on its way already, from a run the
-- reader sent to the background: the same result is not made twice at once.
-- Said through the run's own completion, as every refusal of the runner is.
-- @return string|nil the refusal's text
local function sameResultOnItsWay(action, features, cache_file)
    local kind, key = savedResultPlace(action, features, cache_file,
        action and action.use_response_caching and cache_file)
    if not kind then return nil end
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    if not BackgroundTasks.onItsWay(kind, key) then return nil end
    return BackgroundTasks.alreadyText(kind, kind == "artifact" and _(action.text or action.id) or nil)
end

-- Open what a run saved, by its place, wherever the reader is by then (the
-- book closed, another one open, the file browser): through the one opener of
-- saved results, as the lists of artifacts open it.
-- place = { file, action, section = the scope or nil, section_xray, title, author }
local function viewSavedResult(place)
    local plugin = require("koassistant.ui.background_tasks").pluginInstance()
    if not plugin then return end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local action, file, scope = place.action, place.file, place.section
    local entry
    if scope then
        entry = ActionCache.get(file, scope.cache_key)
    elseif action.cache_as_xray then
        entry = ActionCache.getXrayCache(file)
    elseif action.use_response_caching and action.id then
        entry = ActionCache.get(file, action.id)
    elseif action.cache_as_analyze then
        entry = ActionCache.getAnalyzeCache(file)
    elseif action.cache_as_summary then
        entry = ActionCache.getSummaryCache(file)
    end
    if not (entry and entry.result) then
        UIManager:show(InfoMessage:new{ text = _("This result is no longer saved with its book."), timeout = 3 })
        return
    end
    local opts = { file = file, book_title = place.title, book_author = place.author }
    if scope then
        opts.section_key, opts.section_label = scope.cache_key, scope.label
    end
    -- (a section's X-Ray is run as a copy of the action that no longer says
    -- it is an X-Ray: the opener is told so)
    plugin:viewCachedAction(place.section_xray and { cache_as_xray = true } or action, action.id, entry, opts)
end

-- The text of a conversation's newest message
local function newestText(history)
    local messages = history and history.getMessages and history:getMessages() or {}
    local last = messages[#messages]
    return last and type(last.content) == "string" and last.content or ""
end

-- Why a run that reached its end saved nothing, in a sentence
local function notSavedReason(temp_config, history)
    if temp_config._refused_words then return temp_config._refused_words end
    local why = temp_config._not_saved
    local text = newestText(history)
    if why and type(why) ~= "string" then
        why = require("koassistant.api.response_parser").cutReason(text) or why
    end
    if type(why) == "string" then
        return T(_("Nothing was saved: %1."), why)
    end
    if why and text:match("%S") then
        -- the model's own words (an X-Ray it declined to write)
        return T(_("Nothing was saved. The model answered:\n\n%1"),
            ScopeResolver.utf8Head(text, 400))
    end
    return _("The answer could not be saved.")
end

-- Whether a request's run is in the background now
local function runIsAway(temp_config)
    local offer = require("koassistant.ui.background_tasks").offerOf(temp_config)
    return offer ~= nil and offer:away()
end

-- A run that saves its answer with a book, is waited for in a window, and
-- whose caller only shows that answer (BackgroundTasks.markOnlyShows) gets an
-- offer: it rides the request's config to the windows the run waits in, which
-- show the Background button from it. The completion returned here stands
-- before the caller's: for a run that was sent away it tells the reader
-- through the task (ready with View, or one message that says why not), and
-- the caller's completion, which would open a window in the middle of
-- reading, is not called. An action whose answer is a chat gets a chat's offer
-- the same way (background_chat.lua). Every other run gets its own completion
-- back: one whose answer comes in the Minimal Popup or in a dictionary-shaped
-- window, which is there in seconds, and one a caller needs the text of.
-- @param chat table { history, config, document_path, plugin, book_metadata }
-- @param typed string|nil what was typed along with the action
local function offerBackground(on_complete, temp_config, action, features, cache_file, cache_enabled,
        message_data, book_metadata, chat, typed)
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    local tf = temp_config.features or {}
    -- The scope popup's Run in background: this run's alone, never a re-run's
    -- that copies this config
    local start_away = tf._start_in_background == true
    tf._start_in_background = nil
    if not BackgroundTasks.onlyShows(on_complete) then return on_complete end
    if message_data._background_request or message_data._background_create or message_data._ladder_build
            or tf._suppress_loading_dialog == true or tf._minimal_popup_eligible == true
            or tf._corner_notice == true or temp_config._machine_answer then
        return on_complete
    end
    local kind, key, scope = savedResultPlace(action, features, cache_file, cache_enabled)
    if not kind then
        -- (a run on a part of the work that has no place with the book, a
        -- Recap from a picked section, is a copy of its action that saves
        -- nothing: its answer is a chat)
        local saves = action.use_response_caching or action.cache_as_xray or action.cache_as_analyze
            or action.cache_as_summary or action.interactive_quiz
        if saves or not chat or tf.compact_view or tf.dictionary_view or tf.minimal_buttons then
            return on_complete
        end
        return (require("koassistant.chat.background_chat").offerRun(on_complete, chat,
            { start_away = start_away, typed = typed }))
    end
    local meta = message_data.book_metadata or book_metadata or {}
    local title = meta.title or ""
    if scope and scope.label then
        title = title ~= "" and T(_("%1, %2"), scope.label, title) or scope.label
    end
    local place = {
        file = cache_file, action = action, section = scope,
        section_xray = scope ~= nil and features._section_xray ~= nil,
        title = meta.title, author = meta.author,
    }
    local offer = BackgroundTasks.offer({
        kind = kind, key = key, title = title,
        name = kind == "artifact" and _(action.text or action.id) or nil,
        view_text = action.interactive_quiz and _("Start") or nil,
        book = cache_file, ends_with_book = kind == "xray" or nil,
        start_away = start_away,
    })
    temp_config._background = offer:carrier()
    return function(history, config_or_err)
        temp_config._background = nil
        local result
        if history then
            if temp_config._result_saved and not temp_config._not_saved then
                result = { view = function() viewSavedResult(place) end }
            else
                result = { message = notSavedReason(temp_config, history) }
            end
        elseif isUserCancel(config_or_err) then
            result = {}
        else
            result = { message = config_or_err or _("Unknown error") }
        end
        if offer:finish(result) then
            -- (what the caller's completion would have consumed)
            if features then features._quiz_requested_count = nil end
            return
        end
        on_complete(history, config_or_err)
        -- One that was cut off opened as a chat, which looks like the result
        -- the book keeps and is not (an X-Ray's own question says it itself)
        local cut = history and temp_config._not_saved == true
            and require("koassistant.api.response_parser").cutReason(newestText(history))
        if cut then
            UIManager:show(require("ui/widget/notification"):new{
                text = T(_("%1 not saved: %2."), _(action.text or action.id), cut), timeout = 4 })
        end
    end
end

-- Forward declaration (assigned as function expression below)
local handlePredefinedPrompt

--- What a failed request can be tried again without (showRequestError's row):
--- web search and book tools, as that request had them.
--- @return table|nil { web = bool, tools = bool }, nil when it had neither
local function retryOffer(cfg, ui)
    local features = cfg.features or {}
    local web = cfg.enable_web_search == true
        or (cfg.enable_web_search == nil and features.enable_web_search == true)
    local tools = BookToolRunner.shouldUse(cfg, ui)
    if not (web or tools) then return nil end
    return { web = web, tools = tools }
end

--- The config such a retry goes out with: a copy with the offered extras off,
--- for that one send (the chat's own config and settings stay as they are).
local function withoutExtras(cfg, offer)
    local copy = {}
    for k, v in pairs(cfg) do copy[k] = v end
    copy.features = {}
    for k, v in pairs(cfg.features or {}) do copy.features[k] = v end
    if offer.web then
        copy.enable_web_search = false
        copy.features.enable_web_search = false
    end
    if offer.tools then copy.features._tools_active = false end
    return copy
end

--- A reply that got no answer, failed or stopped by the reader (B618). ONE
--- function for the two chat windows, the one a chat was made in and a chat
--- reopened from the history. The caller has taken the question back out of
--- the history (it must not ride into the next request); here it goes back
--- into the reply box, with what was attached to it, and the failure is told
--- the way a first request's is (showRequestError: a notice that stays, or a
--- dialog with Try again).
--- @param window function: the window that shows the chat NOW (a turned
---        screen builds it again, during the request or under this message)
--- @param question string: what was typed
--- @param err string|nil
--- @param offer table|nil: retryOffer of the config the reply was sent with
--- @param resend function: resend(window, without) sends the same question
---        again; `without` = the offer, when the reader picked that row
local function showReplyError(window, question, err, offer, resend)
    local shown = window()
    if shown then
        shown.reply_draft = question
        require("koassistant.request.attachments").takeBack(shown.original_history)
    end
    local text = isUserCancel(err) and err or (_("Error: ") .. (err or _("Unknown error")))
    showRequestError(text .. "\n\n" .. _("What you typed is kept: tap Reply to change it or send it again."),
        function(drop)
            local now = window()
            if not now then return end
            now.reply_draft = nil
            resend(now, drop and offer or nil)
        end, 6, offer)
end

--- Handle a predefined prompt query
--- @param prompt_type_or_action string|table: The prompt type string ID or action object
--- @param highlightedText string: The highlighted text (optional)
--- @param ui table: The UI instance
--- @param configuration table: The configuration table
--- @param existing_history table: Existing message history (unused, for compatibility)
--- @param plugin table: The plugin instance
--- @param additional_input string: Additional user input (optional)
--- @param on_complete function: Optional callback for async streaming - receives (history, temp_config) or (nil, error_string)
--- @param book_metadata table: Optional book metadata {title, author} - used when ui.document is not available
--- @return history, temp_config when not streaming; nil when streaming (result comes via callback)
handlePredefinedPrompt = function(prompt_type_or_action, highlightedText, ui, configuration, existing_history, plugin, additional_input, on_complete, book_metadata)
    -- Use passed configuration or fall back to global
    local config = configuration or CONFIGURATION

    -- On a document of pages (a PDF, a DjVu) this is a run that can wait in its
    -- middle: a long part of the text is read by a child process, behind a
    -- message a tap cancels, or behind none in a run nobody watches (B956;
    -- waiting.lua, FixedPage.rangeText)
    if on_complete and require("koassistant.ui.waiting").overPages(ui, function()
        handlePredefinedPrompt(prompt_type_or_action, highlightedText, ui, configuration, existing_history,
            plugin, additional_input, on_complete, book_metadata)
    end, {
        on_cancel = function()
            if config and config.features then dropDispatchTransients(config.features) end
            on_complete(nil, _("Request cancelled by user."))
        end,
        quiet = config and config.features and config.features._background_request
            and require("koassistant.xray.xray_auto").registerCancel or nil,
    }) then return nil end

    -- Support both action object and prompt_type string
    -- This allows executeDirectAction to pass special actions (like translate) directly
    -- without requiring them to be in the ActionService cache
    local prompt
    if type(prompt_type_or_action) == "table" then
        -- Action object passed directly - use it
        prompt = prompt_type_or_action
    else
        -- String ID - look it up from ActionService
        local prompts, _ = getAllPrompts(config, plugin)
        prompt = prompts[prompt_type_or_action]
        if not prompt then
            -- A run option (B345) set just-in-time for this dispatch must not stay
            -- on a shared config for the next request
            if config and config.features then
                config.features._run_variant = nil
            end
            local err = "Prompt '" .. prompt_type_or_action .. "' not found"
            if on_complete then
                on_complete(nil, err)
                return nil
            end
            return nil, err
        end
    end

    -- A picture of the page in place of the passage (B085, Select from Page):
    -- its entry on the run's own config, nil for a passage of words
    local picture = config and require("koassistant.request.pictures").passage(config.features, highlightedText)

    -- Who translates (B785). The plugin's own Translate on KOReader's
    -- translator sends the text and two language codes to Google and nothing
    -- else: the funnel below has nothing to ask (a page's text was asked for by
    -- Translate Page, with Google named as where it goes), and nothing of the
    -- prompt, the book or the text around the selection is gathered for it
    -- Words typed along with Translate are an instruction, and that is a model's
    -- (and so is a picture: Google is given words)
    local machine_run = false
    if prompt.id == "translate" and not picture and not prompt.local_handler and config and config.features
            and type(highlightedText) == "string" and highlightedText:find("%S")
            and not (type(additional_input) == "string" and additional_input:find("%S")) then
        -- (the run's own book where it names one: text selected in a window
        -- of another book, or of no book, B829)
        local mfile
        if config.features._xray_entry_book ~= nil then
            mfile = require("koassistant.books.book_settings").highlightRunBook(config.features, ui)
        else
            mfile = (ui and ui.document and ui.document.file)
                or (config.features.book_metadata and config.features.book_metadata.file)
        end
        machine_run = require("koassistant.books.book_settings").resolveTranslateEngine(
            mfile and SafeDocSettings.resolve(mfile, ui) or nil, config.features) == "machine"
    end

    -- B930: the result this run would save is on its way already, from a run
    -- the reader sent to the background. Refused here, before anything is
    -- asked for or read: after the funnel a reader would answer its question
    -- for a run that then does not happen. The run's one-time keys go as the
    -- funnel's own refusal drops them, and the headless mark with them (the
    -- funnel takes it off a config that may be the shared one; an engine's or
    -- a merge's other marks are on a copy of their own). The funnel's
    -- continuation comes through here again.
    if config and config.features and not prompt.local_handler then
        local already = sameResultOnItsWay(prompt, config.features,
            runBookFile(getPromptContext(config), config.features, ui))
        if already then
            dropDispatchTransients(config.features)
            config.features._data_no_question = nil
            if on_complete then
                on_complete(nil, already)
                return nil
            end
            return nil, already
        end
    end

    -- THE FUNNEL (B395 slice 2, data_access_picture.md 4.6): before anything is
    -- read or sent, every kind this run wants that is still on Ask is asked for,
    -- once, and a required kind on Never is a refusal with a door
    -- (koassistant/ui/data_access.lua). Unattended runs (a background update,
    -- a checkpoint step) and headless runs (a merge, the AI Wiki) never ask
    -- here: their starts asked, or their standing value was checked. The
    -- answer lands as the book's own value or as _data_once on the SOURCE
    -- config (consumed below with the other dispatch transients), so the
    -- re-entry finds nothing left to ask.
    if config and config.features and not prompt.local_handler then
        local cf = config.features
        local skip = cf._background_request or cf._background_create or cf._ladder_build
            or cf._data_no_question or machine_run
        cf._data_no_question = nil
        -- (nor does anything go along by itself with a run nobody is asked about, B1072)
        if skip then cf._text_along = false end
        -- (an X-Ray entry's text is no passage, in the window of its chat:
        -- what it was made from is asked for, with Google named, B1060)
        if machine_run and require("koassistant.ui.data_access").askForEntryText(plugin, cf, {
                provider = require("koassistant.request.machine_translate").PROVIDER, action_name = prompt.text,
                ui = ui, on_cancel = function() dropDispatchTransients(cf) end }, function()
            handlePredefinedPrompt(prompt, highlightedText, ui, configuration, existing_history,
                plugin, additional_input, on_complete, book_metadata)
        end) then return nil end
        if not skip then
            local DataAccess = require("koassistant.ui.data_access")
            -- The pictures that go with it, its passage and the attached ones
            -- (B085). A model that reads none is told of before anything is
            -- asked about them, and the one picked for them takes the run
            local PictureMenu = require("koassistant.ui.picture_menu")
            local pictures = PictureMenu.ofRun(prompt, highlightedText, cf, ui)
            if pictures then
                cf._run_variant = PictureMenu.variant(cf, pictures, cf._run_variant)
                if PictureMenu.askForRun(plugin, prompt, config, pictures, { variant = cf._run_variant, ui = ui,
                        on_cancel = function() dropDispatchTransients(cf) end }, function()
                    handlePredefinedPrompt(prompt, highlightedText, ui, configuration, existing_history,
                        plugin, additional_input, on_complete, book_metadata)
                end) then return nil end
            end
            local asked = DataAccess.askForDispatch(plugin, prompt, cf, ui, config, function()
                handlePredefinedPrompt(prompt, highlightedText, ui, configuration, existing_history,
                    plugin, additional_input, on_complete, book_metadata)
            end, pictures)
            if asked then return nil end  -- continuation via the question's answer
        end
    end

    -- Create a temporary configuration using the passed config as base
    local temp_config = createTempConfig(prompt, config)
    -- The X-Ray outcome marks describe THIS request's answer: a config copied
    -- from an earlier one (a re-run from its window) must not bring them along
    temp_config._xray_nothing_built = nil
    temp_config._not_saved = nil
    temp_config._refused_words = nil
    -- (and whether it was written to the book's results, and the offer of a
    -- run that may leave its window: B930)
    temp_config._result_saved = nil
    temp_config._background = nil
    -- So does the mark of an answer no model wrote (a window's re-run copies
    -- its config: "With AI" after a machine translation). The job itself is
    -- set below on this request's own features and taken off by the router at
    -- the send, so there is none to inherit.
    temp_config._machine_answer = nil
    -- The per-chat Web value (if any) rode into temp_config with the features copy;
    -- consume it from the SOURCE config so it can't go stale on the shared table.
    -- The allowance for this run (Allow once, B395) the same: the copy in
    -- temp_config is the request's (the gather below judges on
    -- temp_config.features) and the chat's, for its replies. The Quick controls
    -- (the dispatch consumables AND the chip state: the copies are the chat's
    -- live state for dialog launches) and the run option (B345, set
    -- just-in-time by executeDirectAction / the input dialog, consumed from the
    -- copy by the bake). The list is DISPATCH_TRANSIENTS.entry, one copy.
    -- (what a chat window put there is kept for this run's own Try again)
    local from_window
    if config and config.features then
        from_window = readWindowState(config.features)
        for _idx, k in ipairs(DISPATCH_TRANSIENTS.entry) do config.features[k] = nil end
    end
    -- The AI response language picked for the chat (B893) is the chat's: a
    -- result the book keeps is written in the book's language
    if temp_config.features then
        temp_config.features._session_language = require("koassistant.prompts.system_prompts").chatLanguage(
            prompt, temp_config.features._session_language)
    end
    -- A direct entry (no window) takes none of an earlier chat's picks, and the
    -- Quick preset where it is on by default (settleDirectEntry)
    settleDirectEntry(temp_config.features, prompt, ui)
    -- Minimal popup: consume its dispatch-scoped transients. The block further
    -- down re-derives them for THIS action, but only when the action is
    -- REGISTERED — so an inherited copy (viewer config → switchToAction /
    -- executeDirectAction → here) would otherwise survive untouched and label the
    -- loading window with the previous action's name, keep streaming off, and
    -- route an unregistered action into the popup (registry bypass).
    do
        local tf = temp_config.features
        if tf then
            -- Per-request by nature: whoever wants a custom notice sets it below.
            tf.loading_message = nil
            tf._corner_notice = nil
            -- The action a note of this request's answer comes from: set below
            -- for a highlight action, never inherited from the request before
            tf._note_action = nil
            -- Nor how the chat before was saved: that is for the action to say, below
            tf.storage_key, tf.expanded_from_skip, tf.chat_saved = nil, nil, nil
            if tf._minimal_popup_eligible or tf._dictionary_action then
                tf._minimal_popup_eligible = nil
                -- Streaming was forced off by the popup dispatch (or by Dictionary
                -- Settings, for the action before), not chosen by the
                -- user. Restore the GLOBAL setting rather than nil'ing: nil reads as
                -- "on" everywhere (`enable_streaming ~= false`), so it would switch
                -- streaming back on for someone who keeps it off. The per-view
                -- dictionary/translate blocks re-apply their own overrides below.
                -- Spelled out, not `cond and false or nil`: that idiom ALWAYS
                -- yields nil, because `false or nil` is nil.
                local gf = plugin and plugin.settings
                    and plugin.settings:readSetting("features")
                if gf and gf.enable_streaming == false then
                    tf.enable_streaming = false
                else
                    tf.enable_streaming = nil
                end
            end
            -- A small request whose answer nobody watches (a picked word read as
            -- text, picture_menu.lua): what is waited for, in the screen's corner
            if prompt.waiting then
                tf.loading_message, tf._corner_notice, tf.enable_streaming = prompt.waiting, true, false
            elseif prompt.unseen then
                -- (one nobody waits for: nothing is shown)
                tf._suppress_loading_dialog, tf.enable_streaming = true, false
            end
        end
    end
    -- Dispatch-scoped model writes (B295, B345): a previous dispatch's pin, tier
    -- hint, Quick preset model or run option wrote its model onto the config this
    -- dispatch copied (a viewer's config: compact-window action swap, re-run).
    -- Undo those first, so they never outlive the chat they were made for; this
    -- action's own pin is re-applied below and the bake records its writes.
    require("koassistant.request.run_options").beginDispatch(temp_config, config, prompt)
    -- Attach chip: consume the just-in-time dispatch flag from the SOURCE config,
    -- same staleness rule as above. The block itself is built from the module
    -- staging list at the injection site below (never stored on features — the
    -- shared features table is settings-flush-exposed).
    local attachments_active = config and config.features and config.features._attachments_active
    if config and config.features then
        config.features._attachments_active = nil
    end
    -- Attachments ride a freeform Send and plain actions only (D12, B395
    -- slice 5): never an action that writes an artifact, nor the dictionary
    -- and translate family, whose answers are no chat about the attachment.
    -- B525: such an action drops them and says so, or they rode the first
    -- reply of its result's chat
    if attachments_active and require("koassistant.request.attachments").skippedBy(prompt) then
        attachments_active = nil
        if require("koassistant.request.attachments").dropFor(prompt) > 0 then
            UIManager:show(require("ui/widget/notification"):new{
                text = _("This action takes no attachments: they were not sent."),
                timeout = 3,
            })
        end
    end
    -- Background auto-update (xray_background_plan.md §4): consume the dispatch flag
    -- (the fire path passes a config COPY, but consume defensively — same staleness
    -- rule as the transients above) and force the silent wire mode on the temp copy:
    -- non-streaming, no loading dialog, cancel handle registered with the auto module.
    -- Downstream checks read message_data._background_request (set below) — message_data
    -- is already captured by the closures here, so no new upvalues (60-upvalue cap).
    local background_request = config and config.features and config.features._background_request
    local background_create = config and config.features and config.features._background_create
    if config and config.features then
        config.features._background_request = nil
        config.features._background_create = nil
    end
    if background_request then
        temp_config.features = temp_config.features or {}
        temp_config.features.enable_streaming = false
        temp_config.features._suppress_loading_dialog = true
        temp_config.features._background_request = true
        temp_config._register_cancel = function(cancel)
            require("koassistant.xray.xray_auto").registerCancel(cancel)
        end
    end
    -- Version ladder build (xray_ecosystem_plan.md §6 slice 1, ref #73 #90): consume
    -- the chain's per-rung transients from the SOURCE config (the fire path passes a
    -- config COPY, but consume defensively — same staleness rule as above). All
    -- downstream reads go through message_data fields set below (message_data is
    -- already captured by the closures here — 60-upvalue cap).
    local ladder_build_flag = config and config.features and config.features._ladder_build
    local ladder_target = config and config.features and tonumber(config.features._ladder_target_ratio)
    local ladder_base = config and config.features and config.features._ladder_base
    local ladder_chapter_label = config and config.features and config.features._ladder_chapter_label
    local ladder_intro = config and config.features and config.features._ladder_intro
    local ladder_fresh = config and config.features and config.features._ladder_fresh
    if config and config.features then
        config.features._ladder_build = nil
        config.features._ladder_target_ratio = nil
        config.features._ladder_base = nil
        config.features._ladder_chapter_label = nil
        config.features._ladder_intro = nil
        config.features._ladder_fresh = nil
    end
    -- Merge engine (§6 slice 3): sentinel payload. Artifact JSON must NEVER pass
    -- through the placeholder machinery (the early passes strip lines and
    -- substitute placeholder literals INSIDE it; the late passes rescan injected
    -- content) — it is injected into the BUILT message below, after
    -- MessageBuilder.build has fully finished (XrayMerge.injectPayload).
    local merge_payload = config and config.features and config.features._merge_payload
    if config and config.features then
        config.features._merge_payload = nil
    end
    if merge_payload and temp_config.features then
        -- createTempConfig copied the features table before this consume — drop
        -- the (potentially large) payload reference from the copy too
        temp_config.features._merge_payload = nil
    end
    if prompt.provider then
        -- Set both provider and model at top level so they take precedence.
        -- provider_settings can be NIL here: it comes only from a
        -- configuration.lua that defines one (GUI-only setups have none), and
        -- createTempConfig creates it only for provider+model pins — a
        -- provider+tier pin (model nil, tier baked later) crashed on the index
        -- (device 2026-08-14). Only mirror an actual model pin into the
        -- per-provider bucket, and clone before writing: the 2-level copy
        -- leaves sub-tables SHARED with the module config.
        temp_config.provider = prompt.provider
        temp_config.model = prompt.model
        if prompt.model then
            require("koassistant.request.run_options").stashBucket(temp_config, prompt.provider)
            temp_config.provider_settings = temp_config.provider_settings or {}
            local ps = {}
            for k, v in pairs(temp_config.provider_settings[prompt.provider] or {}) do
                ps[k] = v
            end
            ps.model = prompt.model
            temp_config.provider_settings[prompt.provider] = ps
        end
    end

    -- Apply translate view settings if action has translate_view flag
    if prompt.translate_view then
        temp_config.features = temp_config.features or {}
        temp_config.features.translate_view = true

        -- Apply translate-specific settings from user preferences
        local f = config.features or {}

        -- Disable auto-save by default (like dictionary)
        if f.translate_disable_auto_save ~= false then
            temp_config.features.storage_key = "__SKIP__"
        end

        -- Streaming setting (defaults to enabled)
        if f.translate_enable_streaming == false then
            temp_config.features.enable_streaming = false
        end

        -- Determine initial hide state for original text
        -- Apply user's translate_hide_highlight_mode setting (default: hide_long per schema)
        local hide_mode = f.translate_hide_highlight_mode or "hide_long"
        local is_full_page = temp_config.features.is_full_page_translate

        if hide_mode == "always_hide" then
            temp_config.features.translate_hide_quote = true
        elseif hide_mode == "hide_long" then
            local threshold = f.translate_long_highlight_threshold or 280
            local text_length = highlightedText and ScopeResolver.utf8Len(highlightedText) or 0
            temp_config.features.translate_hide_quote = (text_length > threshold)
        elseif hide_mode == "follow_global" then
            -- Replicate global hide logic: hide_highlighted_text OR (hide_long_highlights AND over threshold)
            local text_length = highlightedText and ScopeResolver.utf8Len(highlightedText) or 0
            local global_threshold = f.long_highlight_threshold or 280
            temp_config.features.translate_hide_quote = f.hide_highlighted_text or
                (f.hide_long_highlights ~= false and text_length > global_threshold)
        elseif hide_mode == "never_hide" then
            temp_config.features.translate_hide_quote = false
        end

        -- Full page translate override: checkbox is the ultimate override when checked
        -- This ONLY affects full page translations, not regular highlight translations
        if is_full_page and f.translate_hide_full_page ~= false then
            temp_config.features.translate_hide_quote = true
        end
    end

    -- The two dictionary windows
    if prompt.compact_view or prompt.dictionary_view then
        temp_config.features = temp_config.features or {}
        if prompt.compact_view then
            temp_config.features.compact_view = true
            temp_config.features.large_stream_dialog = false  -- Small streaming dialog for compact
        end
        if prompt.dictionary_view then
            temp_config.features.dictionary_view = true
        end
        temp_config.features.hide_highlighted_text = true  -- Hide quote by default in dictionary modes
    end

    -- A dictionary action (B687), whatever window its answer opens in and
    -- whatever it was started from: its answer is kept as a definition
    -- (ChatGPTViewer:noteKind reads the mark), and Dictionary Settings say
    -- whether it is a chat by itself and whether it streams
    temp_config.features = temp_config.features or {}
    temp_config.features._dictionary_action = prompt.dictionary_action == true or nil
    if prompt.dictionary_action then
        local f = config.features or {}
        if f.dictionary_disable_auto_save ~= false then temp_config.features.storage_key = "__SKIP__" end
        if f.dictionary_enable_streaming == false then temp_config.features.enable_streaming = false end
    end

    -- Minimal popup routing (Minimal Popup settings), dispatch side: actions
    -- REGISTERED for the minimal popup (features.minimal_popup_actions, defaults
    -- in Constants) open their response in the chrome-less anchored popup. The
    -- response appears on completion — a full streaming dialog first would be a
    -- jarring two-stage UX, so skip streaming, and swap the provider/model status
    -- dialog for a one-line notice (still tap-to-cancel: that dialog's dismiss is
    -- the only way to terminate the request subprocess, so it cannot be
    -- suppressed outright). The fit decision ("When it fits") needs the
    -- FINISHED response, so it lives at the seam (showResponseDialog) behind
    -- the _minimal_popup_eligible marker set here. Highlight-only
    -- actions; never full-page translation.
    do
        local f = config.features or {}
        -- Text selected INSIDE a window (a chat window, the popup, one of
        -- KOReader's viewers), not in the book (B819): where it stands on the
        -- screen and the way its mark there comes off
        -- (ChatGPTViewer.windowSelection), handed over by that window for
        -- this one run. A run that ends in the popup keeps it on its own
        -- config, for the popup's place; any other run takes the mark off now.
        local window_selection = f._window_selection
        if config.features then config.features._window_selection = nil end
        temp_config.features = temp_config.features or {}
        temp_config.features._window_selection = nil
        local popup_run = false
        -- (the view on and the action on the popup's list: Constants' one rule;
        -- and not started with Run in background: that answer comes back
        -- through Background tasks, and opens in its window; nor one whose answer
        -- goes to whoever asked for it, above)
        if prompt.id and prompt.context == "highlight"
                and not (temp_config.features and temp_config.features.is_full_page_translate)
                and temp_config.features._start_in_background ~= true
                and not (prompt.waiting or prompt.unseen)
                -- (a whole page as a picture: Translate Page by another door, B085, or
                -- all its words; that is a window's)
                and not ((prompt.translate_view or prompt.picture_not_kept) and picture and picture.record.kind == "page")
                and require("koassistant.core.constants").answersInPopup(f, prompt.id) then
            -- Dict-window guard, dispatch side: launched FROM an open dictionary
            -- window (KOA buttons on DictQuickLookup — it stays up during the
            -- request), the show-time guard would skip the popup anyway, so don't
            -- burn streaming on it either — take the normal streamed route now.
            -- The show-time guard stays for the inverse race (a dict window that
            -- opens or closes while the request runs). Dictionary BYPASS opens no
            -- dict window, so it correctly keeps the popup.
            local dict_open = false
            local ok_dql, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
            if ok_dql and DictQuickLookup and DictQuickLookup.window_list
                    and #DictQuickLookup.window_list > 0 then
                dict_open = true
            end
            -- (the dictionary window's guard is for an answer about the word
            -- that window covers; text selected inside a window is on screen,
            -- in the dictionary window too)
            if not dict_open or window_selection ~= nil then
                popup_run = true
                temp_config.features = temp_config.features or {}
                temp_config.features.enable_streaming = false
                temp_config.features.loading_message = prompt.translate_view
                    and _("Translating…") or (prompt.text and (prompt.text .. "…")) or nil
                temp_config.features._minimal_popup_eligible = true
                if window_selection then
                    -- its mark is the window's own, already drawn
                    temp_config.features._window_selection = window_selection
                else
                    -- The selection stays marked on the page while the answer is
                    -- on its way and while the popup shows it (B810): KOReader's
                    -- own selection was cleared when the action was tapped. A
                    -- part of the page picked as a picture has a line around it
                    require("koassistant.ui.selection_mark").show(ui, picture and { place = picture.place }
                        or temp_config.features.selection_data or f.selection_data)
                end
            end
        end
        if window_selection and not popup_run and type(window_selection.clear) == "function" then
            window_selection.clear()
        end
        -- The action whose answer this is, for the seam that keeps an answer
        -- as a note automatically (Saved Answers & Anki: Auto-save Answers as Notes) and
        -- for the popup's own switch of it. A highlight action's first answer
        -- only; a page translation has no selection to keep it with.
        if prompt.id and prompt.context == "highlight"
                and not (temp_config.features and temp_config.features.is_full_page_translate) then
            temp_config.features = temp_config.features or {}
            temp_config.features._note_action = prompt.id
        end
    end

    -- Apply minimal buttons if action has minimal_buttons flag
    if prompt.minimal_buttons then
        temp_config.features = temp_config.features or {}
        temp_config.features.minimal_buttons = true
    end

    -- Propagate action-level storage_key to config features (e.g., "__SKIP__" for X-Ray)
    if prompt.storage_key then
        temp_config.features = temp_config.features or {}
        temp_config.features.storage_key = prompt.storage_key
    end

    -- Hide streaming output for interactive quiz (avoid spoiling answers)
    if prompt.interactive_quiz then
        temp_config.features = temp_config.features or {}
        temp_config.features.hidden_streaming = true
    end

    -- An answer that is data, not prose (an X-Ray build's JSON), streams as
    -- the text it is: Markdown While Streaming would flow it into one paragraph
    if prompt.cache_as_xray then
        temp_config.features = temp_config.features or {}
        temp_config.features.plain_streaming = true
    end
    -- Half of its answer is of no use: Stop cancels it (B1030)
    temp_config._whole_answer = prompt.whole_answer or nil

    -- NEW ARCHITECTURE (v0.5.2+): Unified request config for all providers
    -- System prompt is built by buildUnifiedRequestConfig and passed in config.system
    -- No longer embedded in the consolidated message

    -- Create history WITHOUT system prompt (we'll include it in the consolidated message)
    -- Pass prompt text for better chat naming
    local history = MessageHistory:new(nil, prompt.text, prompt.id)
    -- The conversation id rides the request config (B285 / #107): OpenCode's
    -- required x-opencode-session, OpenRouter session_id, OpenAI prompt_cache_key
    temp_config.conversation_id = history.conversation_id

    -- Store source data for title generation (avoids fragile regex on message content)
    -- Skip for book-level actions where highlightedText is synthetic book metadata (Title: X. Author: Y.)
    local is_book_level = config.features and config.features._is_book_level_action
    if highlightedText and highlightedText ~= "" and not is_book_level then
        history.source_highlight = highlightedText
    end
    -- For book-level actions with section scope, use section label for chat naming
    if is_book_level then
        local section_scope = config.features and (config.features._section_scope or config.features._section_xray)
        if section_scope and section_scope.label then
            history.source_highlight = section_scope.label
        end
    end
    if additional_input and additional_input ~= "" then
        history.source_input = additional_input
    end

    -- Determine context
    local context = getPromptContext(config)

    -- Resolve per-book DocSettings once here. Shared by the per-book language overrides
    -- (just below), the quiz overrides, the AI title/author override, the book-info level,
    -- and research-mode resolution further down. Which book: runBookFile.
    local per_book_file = runBookFile(context, config.features, ui)
    local per_book_ds = nil
    if per_book_file then
        per_book_ds = SafeDocSettings.resolve(per_book_file, ui)
    end

    -- Resolve effective translation + dictionary languages (uses SystemPrompts for
    -- consistency). A per-book language override (Book Settings ▸ Languages) is folded in
    -- first, so this book can target a different language than the global default.
    local SystemPrompts = require("koassistant.prompts.system_prompts")
    local lang_config = require("koassistant.books.book_settings").applyLanguageOverride({
        dictionary_language = config.features.dictionary_language,
        translation_use_primary = config.features.translation_use_primary,
        interaction_languages = config.features.interaction_languages,
        user_languages = config.features.user_languages,
        primary_language = config.features.primary_language,
        translation_language = config.features.translation_language,
    }, per_book_ds)
    local effective_translation_language = SystemPrompts.getEffectiveTranslationLanguage(lang_config)
    local effective_dictionary_language = SystemPrompts.getEffectiveDictionaryLanguage(lang_config)
    -- Store resolved languages back to temp_config for viewer's RTL detection
    -- (temp_config.features is a separate copy from config.features)
    temp_config.features.dictionary_language = effective_dictionary_language
    temp_config.features.translation_language = effective_translation_language
    -- A machine translation (B785): what the request sends is settled here,
    -- where the target language is known. The router takes the job off the
    -- config at the send, so nothing later in this window goes to Google;
    -- `_machine_answer` stays, for whoever records or shows the answer
    if machine_run then
        local MachineTranslate = require("koassistant.request.machine_translate")
        -- (an X-Ray entry's text: as much of it as a model would get)
        local text = highlightedText
        if config.features._xray_context_prefix then
            text = require("koassistant.request.attachments").xrayChatTextFor(text, temp_config.features,
                MachineTranslate.PROVIDER, ui)
        end
        local job = MachineTranslate.job(text, effective_translation_language)
        if not job then
            local no_language = MachineTranslate.noLanguageText(
                require("koassistant.core.languages").getDisplay(effective_translation_language))
            if on_complete then
                on_complete(nil, no_language)
                return nil
            end
            return nil, no_language
        end
        temp_config.features._machine_translate = job
        temp_config._machine_answer = job
        if not temp_config.features._minimal_popup_eligible then
            -- A Google translation waits as a popup run does, whatever window
            -- its answer opens in (a page's: the translate window): the small
            -- notice in the screen's corner, the page left readable. It is
            -- KOReader's own translator's way of waiting (the maintainer,
            -- 2026-12-02, of the box in the middle of the screen: "why not
            -- use the bottom left like the other quick ones?"). One line: the
            -- corner's text is a single line
            temp_config.features.loading_message = _("Translating…")
            temp_config.features._corner_notice = true
        end
    end
    -- Response language for prompt-LOCAL naming ({response_language} — the
    -- X-Ray JSON tails): the SAME primary the system instruction announces,
    -- incl. the per-book response-language override and Answer in the Book's
    -- Language. Named again at the JSON rules because thousands of chars of
    -- non-primary source text pull models off the far-away system instruction
    -- (device report 2026-08-02: Arabic book → Arabic X-Ray despite "Always
    -- respond in English" on the wire). A language picked for this chat (B893)
    -- is the one the request's system text names on the wire: these name it too.
    local effective_response_language = BookSettings.followResponseLanguage(
        config.features, per_book_ds, per_book_file, ui)
    if type(temp_config.features._session_language) == "string" and temp_config.features._session_language ~= "" then
        effective_response_language = temp_config.features._session_language
    end

    -- Build data for consolidated message
    logger.dbg("KOAssistant: buildConsolidatedMessage - highlightedText:", highlightedText and #highlightedText or "nil/empty")
    logger.dbg("KOAssistant: config.features.book_metadata=", config.features and config.features.book_metadata and "present" or "nil")
    -- Consume X-Ray context prefix (transient flag set by action buttons from chatAboutItem)
    local xray_prefix = config.features and config.features._xray_context_prefix
    if config.features then config.features._xray_context_prefix = nil end
    -- A chat about an X-Ray entry started by one of the dialog's actions is an
    -- X-Ray chat like one started by a typed question (the Send sets the same
    -- tag): the X-Ray browser's "X-Ray chats" row counts both. A run on text
    -- selected in any other window carries that window's kind (B824: a
    -- footnote, a dictionary entry, an answer), with or without the note
    local window_chat = config.features and config.features._window_chat
    if xray_prefix or window_chat then
        history.launched_from = require("koassistant.ui.window_chat").launchedFrom(window_chat)
    end
    -- What other books of the group gave to that window's text goes by their
    -- own Never, for the provider this run goes to (B1027; the note's own
    -- text the same way, in requestPrefix)
    if window_chat and window_chat.made then
        window_chat = require("koassistant.ui.window_chat").sendable(window_chat, temp_config.features,
            effectiveDispatchProvider(temp_config.features, prompt, temp_config.provider or config.features.provider),
            per_book_file, ui)
    end

    local message_data = {
        highlighted_text = highlightedText,
        additional_input = additional_input,
        book_metadata = config.features.book_metadata,
        books_info = config.features.books_info,
        book_context = config.features.book_context,
        translation_language = effective_translation_language,
        dictionary_language = effective_dictionary_language,
        response_language = effective_response_language,
        -- Context from dictionary hook (surrounding text)
        context = config.features.dictionary_context or "",
        -- Mode: dict-popup/bypass launches mark their config copies with
        -- _dictionary_context_explicit — their mode is authoritative (the popup wrote
        -- the already-resolved value, and the compact viewer's CTX+ toggle re-runs
        -- inherit the marker so its session mode beats a per-book override). Every
        -- other path resolves per-book > global, matching what its entry extracted with.
        dictionary_context_mode = (config.features._dictionary_context_explicit
                and config.features.dictionary_context_mode)
            or BookSettings.resolveDictionaryContext(per_book_ds, config.features),
        -- X-Ray context prefix (injected before action prompt in message builder)
        request_prefix = xray_prefix,
        -- Recon 2e (2026-08-16): the entry body is not book prose — label it.
        -- Only the X-Ray chat prefix flows through request_prefix, so the gate
        -- is exact. Model-facing string, untranslated like the prefix.
        -- (a selection made in a window is a selection: the note says where)
        selection_label = (xray_prefix and not window_chat) and "From the X-Ray entry:" or nil,
        -- The picture that is the passage (B085): the builder says so where a
        -- prompt quotes the passage, and the note says what was picked
        picture = picture and require("koassistant.ui.picture_menu").sent(picture, prompt, config.features, ui) or nil,
        -- Background auto-update marker (read by the abort/guard/pre-send checks)
        _background_request = background_request or nil,
        -- Auto-create marker (§5 decision 1): permits the fresh path in the §4 abort
        _background_create = background_create or nil,
        -- Ladder chain markers (§6 slice 1): _ladder_build diverts saves to the
        -- ladder file; _ladder_target re-anchors the request at the rung boundary;
        -- _ladder_base seeds the incremental path with the previous rung instead of
        -- the live cache (rungs never touch the live X-Ray until promotion)
        _ladder_build = ladder_build_flag or nil,
        _ladder_target = ladder_target,
        _ladder_base = ladder_base,
        -- P3 chapter snapping: the planned rung's chapter title, stamped into the
        -- rung entry at save so the versions list can label it
        _ladder_chapter_label = ladder_chapter_label,
        -- Round 20: introductory step — the rung saves at progress 0 with the
        -- intro flag (premise-only version, openable at any position)
        _ladder_intro = ladder_intro or nil,
        -- Pre-swap rebuild rung (2026-08-15): no-base-by-design marker — the
        -- cache-engagement fallback must not read the surviving old live
        _ladder_fresh = ladder_fresh or nil,
    }
    message_data._merge_payload = merge_payload
    if message_data.picture then
        local Pictures = require("koassistant.request.pictures")
        message_data.request_prefix = Pictures.passageNote(message_data.picture)
        -- (the text around it is in the picture or goes nowhere: what a window's
        -- re-run brought along, and its Ctx button reads, says the same)
        message_data.context = message_data.picture.lines and Pictures.LINES or ""
        temp_config.features.dictionary_context = message_data.context
    end
    logger.dbg("KOAssistant: message_data.book_metadata=", message_data.book_metadata and "present" or "nil")

    -- Build dynamic quiz instructions from settings (for interactive quiz actions).
    -- Per-book quiz overrides (Book Settings ▸ Quiz) take precedence over the globals.
    if prompt and prompt.interactive_quiz then
        local quiz = BookSettings.resolveQuiz(per_book_ds, config.features)
        message_data.quiz_instructions = require("koassistant.quiz.quiz_prompt").build(quiz)
        -- Requested count for the honesty toast at parse time (consumed once in
        -- executeDirectAction's onComplete — same transient channel as
        -- _chapter_quiz_title). Models routinely under-deliver ("asked 10, got
        -- 9") and nothing compared the counts anywhere.
        config.features._quiz_requested_count = quiz.count or 8
    end

    -- Add book info for highlight context when:
    -- 1. include_book_context is enabled for the prompt, OR
    -- 2. The prompt uses template variables that require book info
    -- Try to get from ui.document first, then fall back to passed book_metadata
    if context == "highlight" then
        -- Non-document selection (in-plugin viewer / dictionary popup / DQL origin): the
        -- selection is not the open book, so the request must not pull the open book's
        -- identity or surrounding context (B3 — tafsir/Quran leak). Consume once.
        local non_document_selection = config.features._non_document_selection
        config.features._non_document_selection = nil

        local should_include_book = prompt.include_book_context

        -- Also include if prompt uses book-related placeholders
        local prompt_text = prompt.prompt
        if not should_include_book and prompt_text then
            should_include_book = prompt_text:find("{title}") or
                                  prompt_text:find("{author}") or
                                  prompt_text:find("{author_clause}")
        end

        -- Words selected in a WINDOW that has a book (B861): the action names
        -- that book as it does for a passage of the book, and as a typed
        -- question from the same window always did (the note says only "of
        -- this book", which named nothing). The identity is the run's own
        -- book's, handed in as book_metadata (executeDirectAction derives it
        -- for the book the run names, the input window passes its own book's),
        -- never ui.doc_props: with another book's window on screen that is
        -- whatever book is open. A window of no book has none (per_book_file).
        local window_book = non_document_selection and should_include_book
            and window_chat ~= nil and per_book_file ~= nil
            and type(book_metadata) == "table" and book_metadata.title ~= nil
        if window_book then
            message_data.book_title = book_metadata.title
            message_data.book_title_from_filename = book_metadata.title_from_filename
            message_data.book_author = book_metadata.author
        end

        -- Skipped entirely for every other non-document selection: BOTH ui.doc_props AND the passed
        -- book_metadata (which executeDirectAction derives from the still-open document,
        -- unaware of this flag) are the OPEN book's identity — unrelated to the viewer/popup
        -- text. Injecting either is the identity leak (B3 — tafsir/Quran case).
        if should_include_book and not non_document_selection then
            -- Try KOReader's merged props first (includes user edits from Book Info dialog)
            if ui and ui.doc_props then
                message_data.book_title = ui.doc_props.display_title or ui.doc_props.title
                -- display_title is the file name when the metadata has no title
                message_data.book_title_from_filename =
                    not (ui.doc_props.title and ui.doc_props.title ~= "") or nil
                local raw_author = ui.doc_props.authors
                if raw_author and raw_author:find("\n") then
                    raw_author = raw_author:gsub("\n", ", ")
                end
                message_data.book_author = raw_author
            end
            -- Fall back to passed book_metadata if not available
            if not message_data.book_title and book_metadata then
                message_data.book_title = book_metadata.title
                message_data.book_author = book_metadata.author
            end
        end
        -- The DOI's line, for {doi_clause}: a passage's run is handed the title and the
        -- author alone (B1116)
        if message_data.book_title then
            local doi = require("koassistant.books.doi_resolver").ofText(per_book_ds)
            message_data.doi_clause = doi and ("\nDOI: " .. doi) or nil
        end

        -- Check both string ID and action object ID
        local action_id = type(prompt_type_or_action) == "table" and prompt_type_or_action.id or prompt_type_or_action
        -- The text the word stands in, for an action that gets it, where whoever
        -- started the run has not brought it.
        -- non_document_selection guard: a dictionary lookup launched from a viewer/popup
        -- already had its context deliberately cleared — don't re-extract from the open
        -- book's live selection (B3).
        local takes_word_context = require("koassistant.prompts.actions").takesWordContext(prompt)
        -- P5 (2026-08-16): after-side limiting for context windows — the global
        -- "before only" direction pick, and the configurable spoiler clamp while
        -- protection resolves on for this request (contextAfterLimit). Covers
        -- the dictionary AND highlight context channels; viewer/popup selections
        -- (non_document_selection) skip the spoiler half — their "after" text
        -- is chat text, not unread book.
        local ctx_spoiler_on = false
        if not non_document_selection then
            -- Session Spoiler chip first (set just-in-time for dialog-launched
            -- requests; read without consuming — buildUnifiedRequestConfig owns
            -- consumption), else the book/global posture.
            local sess_sp = config.features._spoiler_free_active
            if sess_sp ~= nil then
                ctx_spoiler_on = sess_sp and true or false
            else
                ctx_spoiler_on = BookSettings.resolveSpoilerFree(per_book_ds, config.features) or false
            end
        end
        local ctx_after_limit = contextAfterLimit(config.features, ctx_spoiler_on)
        -- (a picture has no words around it: whatever KOReader still holds
        -- selected is another passage)
        if takes_word_context and not non_document_selection and not message_data.picture
                and (not message_data.context or message_data.context == "") then
            -- Resolved per-book > global mode; "none" extracts nothing
            local context_chars = config.features.dictionary_context_chars or 100
            message_data.context = extractSurroundingContext(ui,
                highlightedText, message_data.dictionary_context_mode, context_chars,
                nil, ctx_after_limit)
            -- Input-dialog launches: the live selection died when the dialog opened
            -- (main.lua onClose), so the extraction above finds nothing — fall back
            -- to the pre-extracted raw window (audit #37 starve; also what makes
            -- the compact viewer's Ctx toggle meaningful on this path). Read-only:
            -- the ambient block below still owns consumption of the transient.
            if (not message_data.context or message_data.context == "")
                    and message_data.dictionary_context_mode
                    and message_data.dictionary_context_mode ~= "none" then
                local w = config.features._selection_context_window
                if w and w.text == highlightedText then
                    message_data.context = ScopeResolver.trimContext(w.prev, w.next,
                        highlightedText, message_data.dictionary_context_mode,
                        { char_count = context_chars, after_limit = ctx_after_limit })
                end
            end
        end
        -- Words selected in a window (B846): the dictionary's context is cut
        -- from the WINDOW's text, by the same setting, as it is cut from the
        -- page for a word of the book ("the action should behave the same as
        -- it does in the book", the maintainer 2026-12-06). What that text
        -- was made from is judged below, for the provider the request goes to.
        if takes_word_context and window_chat
                and (not message_data.context or message_data.context == "") then
            message_data.context = require("koassistant.ui.window_chat").dictionaryContext(window_chat,
                message_data.dictionary_context_mode, config.features.dictionary_context_chars or 100)
        end
        -- Mirror the resolved mode (and any context extracted here) back onto
        -- temp_config, like the languages above: the compact viewer's Ctx label and
        -- the rerun baseline (_original_context/_original_context_mode) read
        -- features — without this, a per-book mode override showed "Ctx: OFF" while
        -- context rode the request, and the Ctx toggle had nothing to restore.
        temp_config.features.dictionary_context_mode = message_data.dictionary_context_mode
        if message_data.context and message_data.context ~= ""
                and (not temp_config.features.dictionary_context or temp_config.features.dictionary_context == "") then
            temp_config.features.dictionary_context = message_data.context
        end
        -- Dictionary views can show where the word sits (display only, nothing
        -- sent): a short excerpt of the context this lookup used. It lives on
        -- the history so every re-render (quote toggle, expand, recreate)
        -- shows the same line: excerpt_line always, so the gear's Show
        -- Excerpt can bring it up later; source_excerpt (what renders) when
        -- Show Excerpt is on (Dictionary Settings, off by default). It stands
        -- in for the quote, so the quote is shown.
        if (temp_config.features.compact_view or temp_config.features.dictionary_view)
                and message_data.context and message_data.context ~= "" then
            local ex_before, ex_word, ex_after = ScopeResolver.contextExcerpt(message_data.context)
            if ex_word then
                local ex_line = table.concat({ ex_before, "**" .. ex_word .. "**", ex_after }, " ")
                    :match("^%s*(.-)%s*$")
                -- Book text opening the line ("- " dialogue, "1914. ", "#",
                -- "> ") would render as a list, heading or quote; luamd has no
                -- escapes, and its line patterns never match a no-break space
                if ex_line:find("^[%*%-] ") or ex_line:find("^> ") or ex_line:find("^#")
                        or ex_line:find("^%d+%. ") or ex_line:find("^%[.-%]%s*:")
                        or ex_line:find("^```") then
                    ex_line = "\u{00A0}" .. ex_line
                end
                history.excerpt_line = ex_line
                if temp_config.features.dictionary_show_excerpt == true then
                    history.source_excerpt = ex_line
                    temp_config.features.hide_highlighted_text = false
                end
            end
        end

        -- Surrounding context (surrounding_context_plan.md): per-action tri-state over
        -- the ambient per-book/global mode. Entry points pre-extract the raw window into
        -- the _selection_context_window transient before the selection dies with the
        -- overlay; it is trimmed to the resolved mode here. The fingerprint check
        -- (window.text) makes a stale window from another selection self-discarding.
        -- X-Ray's forced context (wiki disambiguation) keeps its flag-gated priority,
        -- and X-Ray chat launches (xray_prefix) never get ambient context.
        local sc_window = config.features._selection_context_window
        config.features._selection_context_window = nil  -- consume: one launch per entry
        -- Session override (Scope chip, highlight facet — dialog-launched only): the
        -- just-in-time _highlight_context_active transient wins over per-book/global;
        -- "none" is an explicit session OFF. Explicit per-action modes still win
        -- inside effectiveSurroundingContextMode.
        local session_ctx = config.features._highlight_context_active
        config.features._highlight_context_active = nil  -- consume
        local sc_mode = PromptsActions.effectiveSurroundingContextMode(
            prompt, config.features,
            session_ctx or BookSettings.resolveHighlightContext(per_book_ds, config.features))
        -- A machine translation sends the selection alone: the text around it
        -- is not gathered into a chat that never asked for it (B785)
        if machine_run then sc_mode = nil end
        if message_data.picture then sc_mode = nil end
        if config.features._forced_surrounding_context then
            if prompt.use_surrounding_context then
                message_data.surrounding_context = config.features._forced_surrounding_context
            end
        elseif window_chat and not xray_prefix then
            -- Words selected in a window, for an action that takes the text
            -- around a selection and no note (B877: a translation with its
            -- own context switch on): the WINDOW's text, in the section the
            -- book's text around a selection has, under a label that says
            -- which window. An action with a note has that text in its note
            -- (xray_prefix). Never for a machine translation, which sends
            -- the selection alone. What the window's text was made from is
            -- judged below, for the provider the request goes to.
            if not machine_run then
                local wc_text, wc_label = require("koassistant.ui.window_chat").sectionContext(
                    window_chat, prompt, config.features, per_book_file == nil)
                if wc_text ~= "" then
                    message_data.surrounding_context = wc_text
                    message_data.surrounding_context_label = wc_label
                end
            end
        elseif sc_mode and not xray_prefix then
            -- Session amounts (round 5): per-request Ctx-chip picks beat the
            -- globals; an action's own context_chars pin still wins.
            local sc_chars = prompt.context_chars or config.features._session_ctx_chars
                or config.features.highlight_context_chars or 100
            local sc_paragraphs = config.features._session_ctx_paragraphs
                or config.features.highlight_context_paragraphs or 1
            local sc_text
            if sc_window and sc_window.text == highlightedText then
                sc_text = ScopeResolver.trimContext(sc_window.prev, sc_window.next, highlightedText,
                    sc_mode, { char_count = sc_chars, paragraphs = sc_paragraphs,
                        after_limit = ctx_after_limit })
            elseif not non_document_selection then
                -- Surfaces that didn't pre-extract: try the live selection (may be gone).
                -- Skipped for non-document selections: the live selection is the open
                -- book's, unrelated to the viewer/popup text (B3).
                sc_text = extractSurroundingContext(ui, highlightedText, sc_mode, sc_chars,
                    sc_paragraphs, ctx_after_limit)
            end
            if sc_text and sc_text ~= "" then
                message_data.surrounding_context = sc_text
            end
        end
    end

    -- For book context, ensure book_metadata is populated
    -- This provides a fallback when config.features.book_metadata isn't set
    if context == "book" or context == "file_browser" then
        if not message_data.book_metadata and ui and ui.doc_props then
            local props = ui.doc_props
            local title = props.display_title or props.title or "Unknown"
            local authors = props.authors or ""
            if authors:find("\n") then
                authors = authors:gsub("\n", ", ")
            end
            message_data.book_metadata = {
                title = title,
                author = authors,
                author_clause = (authors ~= "") and (" by " .. authors) or "",
                title_from_filename = not (props.title and props.title ~= "") or nil,
            }
            logger.dbg("KOAssistant: book_metadata populated from ui.doc_props for book context")
        end
    end

    -- per_book_ds (per-book DocSettings) is resolved earlier, just above the quiz builder.

    -- Apply per-book AI title/author override to what the AI sees (never library metadata).
    -- Covers the highlight path (book_title/book_author read straight from doc_props) and any
    -- book_metadata built from the doc_props fallback above.
    do
        local ai_title, ai_author = BookSettings.getMetadataOverride(per_book_ds)
        -- nil = no override; "" = send empty; string = custom (so test ~= nil, not truthiness)
        if ai_title ~= nil or ai_author ~= nil then
            if message_data.book_metadata then
                message_data.book_metadata = BookSettings.applyMetadataOverride(message_data.book_metadata, per_book_ds)
            end
            if ai_title ~= nil and message_data.book_title then message_data.book_title = ai_title end
            if ai_author ~= nil and message_data.book_author then message_data.book_author = ai_author end
        end
    end

    -- Resolve the "book info" level (a run option or the dialog's Send book
    -- info switch > per-book > global) on the request's own config. "none"
    -- drops the book line and neutralizes the {title}/{author} placeholders
    -- (B500, message_builder).
    do
        local rf = temp_config.features or config.features
        message_data._book_info_level = require("koassistant.books.book_settings").resolveBookInfoLevel(
            per_book_ds, rf)
        logger.dbg("KOAssistant: book info level", message_data._book_info_level)
        -- What the text is, by the word of its Type (B973): the naming line, a
        -- missing title's stand-in and {type} say it. Book info None names nothing,
        -- the kind included; a request about no text has none
        if per_book_ds and message_data._book_info_level ~= "none"
                and context ~= "general" and context ~= "library" then
            message_data.work_word = BookSettings.typeWord(per_book_ds, rf,
                { doi = type(rf.book_metadata) == "table" and rf.book_metadata.doi or nil })
        end
    end

    -- B337(c): the shape set for the book's X-Rays (its Type's, or an older
    -- setting) picks the create's track. Academic is the research template;
    -- Fiction and Nonfiction the general one with that schema alone (applied
    -- after the category assembly). An update re-swaps to its lineage's own
    -- track in the cache branch.
    -- B388: a section X-Ray follows the same X-Ray settings (type, categories,
    -- depth) as a new X-Ray of the book; it used every category at standard
    -- depth whatever they said
    local xray_dials = prompt and ((prompt.id == "xray" and prompt.cache_as_xray
            and not (config.features and (config.features._section_scope
                or config.features._section_xray)))
        or (prompt.id == "section_xray" and config.features and config.features._section_xray ~= nil))
    local xray_type
    if xray_dials then
        xray_type = require("koassistant.books.book_settings").resolveXrayType(per_book_ds, config.features)
    end
    -- Whether this run is handled as research: an X-Ray by the shape set for it
    -- (above), else the action's own value, else the text's Type
    -- (ActionService.runsInResearch, which the marks on the buttons ask too)
    -- DOI scan always runs independently (for {doi_clause} placeholder) — this only controls behavior
    local research_mode_active = require("koassistant.prompts.action_service").runsInResearch(prompt, {
        research = context ~= "general" and context ~= "library"  -- research is about a book (B420)
            and require("koassistant.books.book_settings").resolveResearch(per_book_ds, config.features,
                { doi = config.features and config.features.book_metadata
                    and config.features.book_metadata.doi }),
        builds_xray = xray_dials and true or false, xray_type = xray_type,
    })

    -- Research mode active: swap to academic prompt track (if available)
    -- Must happen BEFORE full-document swap so doi_complete_prompt is available
    -- Stash originals so cache update can revert if needed (cache was non-research but current is research)
    if research_mode_active and prompt and prompt.doi_prompt then
        local original_prompt = prompt
        prompt = {}
        for k, v in pairs(original_prompt) do prompt[k] = v end
        prompt._is_copy = true
        prompt._original_prompt_text = original_prompt.prompt
        prompt._original_update_prompt = original_prompt.update_prompt
        prompt._original_complete_prompt = original_prompt.complete_prompt
        prompt.prompt = original_prompt.doi_prompt
        if original_prompt.doi_complete_prompt then
            prompt.complete_prompt = original_prompt.doi_complete_prompt
        end
        if original_prompt.doi_update_prompt then
            prompt.update_prompt = original_prompt.doi_update_prompt
        end
    end

    -- Full-document X-Ray: use complete_prompt (different schema, no spoiler restrictions)
    -- Must happen BEFORE extractForAction() so placeholder detection picks {full_document_section}
    if config.features and config.features._full_document_xray and prompt and prompt.complete_prompt then
        local original_prompt = prompt
        prompt = {}
        for k, v in pairs(original_prompt) do
            prompt[k] = v
        end
        prompt._is_copy = true
        prompt.prompt = original_prompt.complete_prompt
    end

    -- X-Ray category selection (presets v0.21): the per-book sidecar pick
    -- narrows which categories a NEW X-Ray tracks — the create prompt is
    -- assembled with only the selected schema blocks (a section X-Ray too,
    -- B388). Research/DOI builds stay full; UPDATE requests follow the cache
    -- STAMP instead (the update branch below overwrites prompt.prompt anyway
    -- and appends its own clause). Covers attended creates, background/auto
    -- establishment and rebuild-chain fresh rungs alike — they all pass
    -- through here.
    if xray_dials and not (research_mode_active and prompt.doi_prompt) then
        local xr_file = (ui and ui.document and ui.document.file)
            or (config.features and config.features.book_metadata
                and config.features.book_metadata.file)
        local xr_ds
        if xr_file then
            local ok_ds, got_ds = pcall(function()
                return require("koassistant.storage.doc_settings").resolve(xr_file, ui)
            end)
            if ok_ds then xr_ds = got_ds end
        end
        -- Book pick > global default > full (the resolver handles the
        -- explicit-full "full" sentinel; a nil ds still lets the global
        -- default apply)
        local xr_sel = require("koassistant.books.book_settings")
            .resolveXrayCategories(xr_ds, config.features)
        -- Depth rung (docs/xray_depth_axis_plan.md): same book > global > standard
        -- chain; nil = the shipped wording, so a nil/nil pair leaves the prompt
        -- untouched
        local xr_depth = require("koassistant.books.book_settings")
            .resolveXrayDepth(xr_ds, config.features)
        -- The status block (B271): "off", or nil = on (the shipped wording)
        local xr_status = require("koassistant.books.book_settings")
            .resolveXrayStatus(xr_ds, config.features)
        if xr_sel or xr_depth or xr_status then
            if not prompt._is_copy then
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do prompt[k] = v end
                prompt._is_copy = true
            end
            local section = prompt.id == "section_xray" and config.features._section_xray
            prompt.prompt = section
                and PromptsActions.buildSectionXrayPrompt(section.label, section.page_summary,
                    false, xr_sel, xr_depth, xr_status)
                or PromptsActions.buildXrayCategoryPrompt(xr_sel,
                    (config.features and config.features._full_document_xray)
                        and "complete" or "partial", xr_depth, xr_status)
            message_data._xray_categories_applied = xr_sel
            message_data._xray_depth_applied = xr_depth
            message_data._xray_status_applied = xr_status
            logger.dbg("KOAssistant: X-Ray create narrowed to categories:", xr_sel,
                "depth:", xr_depth, "status block:", xr_status or "on")
        end
    end
    -- B337(c): Fiction or Nonfiction set for the book: that schema alone
    if xray_type == "fiction" or xray_type == "nonfiction" then
        if not prompt._is_copy then
            local original_prompt = prompt
            prompt = {}
            for k, v in pairs(original_prompt) do prompt[k] = v end
            prompt._is_copy = true
        end
        prompt.prompt = PromptsActions.applyXrayType(prompt.prompt, xray_type)
    end
    -- A new X-Ray up to a position is updated entry by entry from then on
    -- (B1004, xray_update.lua): its first request asks every entry for an
    -- opening sentence that stays true. A whole-book X-Ray, a section's and a
    -- research paper's are never updated that way and keep their prompts.
    if xray_dials and prompt.id == "xray" and not (research_mode_active and prompt.doi_prompt)
            and not (config.features and config.features._full_document_xray) then
        local with_openings = PromptsActions.xrayPromptWithOpenings(prompt.prompt, message_data._xray_depth_applied)
        if with_openings then
            if not prompt._is_copy then
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do prompt[k] = v end
                prompt._is_copy = true
            end
            prompt.prompt = with_openings
            message_data._xray_by_entry = true
        end
    end
    -- Introduction step of a checkpoint build: the premise-only instruction
    -- goes on the FINAL create prompt, after the research, full-document and
    -- category swaps above (B336)
    if message_data._ladder_intro and prompt and prompt.id == "xray" then
        if not prompt._is_copy then
            local original_prompt = prompt
            prompt = {}
            for k, v in pairs(original_prompt) do prompt[k] = v end
            prompt._is_copy = true
        end
        prompt.prompt = (prompt.prompt or "") .. PromptsActions.XRAY_INTRO_CLAUSE
    end

    -- Source mode: skip expensive text extraction when user chose summary or AI knowledge
    -- Also propagate _source_mode to message_data for {document_context_section} resolution
    -- Capture and clear transient flags to prevent leaking across invocations
    local source_mode = config.features and config.features._source_mode
    local highlight_section = config.features and config.features._highlight_section_scope
    local forced_document_context = config.features and config.features._forced_document_context
    local smart_retrieval_lookups = config.features and config.features._smart_retrieval_lookups
    message_data._tool_task = config.features and config.features._tool_task
    if config.features then
        config.features._source_mode = nil
        config.features._highlight_section_scope = nil
        config.features._forced_document_context = nil
        config.features._smart_retrieval_lookups = nil
        config.features._tool_task = nil
    end
    -- A run that names no source (a passage's direct tap, a copy of a
    -- built-in, a custom action with the placeholder) takes the source popup's
    -- default: the book's text, up to the reader's place while the run keeps
    -- to it (B935, B941, defaultSource; the funnel's question read the same
    -- answer). Until then the text was read and the section it is for stayed
    -- empty. (`highlight_section` is the range the extraction stops at, for a
    -- run on the book too; a run on the book that keeps to the place is
    -- worded as a run on the work so far.)
    if source_mode == nil and (context == "highlight" or context == "book") then
        local tf = temp_config.features or {}
        local unpicked = require("koassistant.ui.dialogs").defaultSource(prompt, tf, ui, {
            provider = effectiveDispatchProvider(tf, prompt,
                temp_config.provider or (config.features and config.features.provider)),
            session = tf._spoiler_free_active,
        })
        if unpicked then
            if unpicked.source then
                source_mode = unpicked.source
                highlight_section = highlight_section or unpicked.scope
            end
            if unpicked.so_far then
                if not prompt._is_copy then
                    local original_prompt = prompt
                    prompt = {}
                    for k, v in pairs(original_prompt) do
                        prompt[k] = v
                    end
                    prompt._is_copy = true
                end
                prompt.prompt = require("koassistant.prompts.actions").scopedPrompt(prompt, unpicked.so_far)
            end
        end
    end
    -- Smart retrieval (D3): thread the standalone gather's lookup info to handleResponse
    -- via this invocation's message_data (folded into the response provenance there)
    if smart_retrieval_lookups then
        message_data._smart_retrieval_lookups = smart_retrieval_lookups
    end

    -- Source mode: skip extraction for non-selected sources
    -- Also propagate _source_mode to message_data for {document_context_section} resolution
    if source_mode then
        message_data._source_mode = source_mode
        if source_mode ~= "full_text" then
            -- Summary or AI knowledge: skip text extraction
            if not prompt._is_copy then
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do
                    prompt[k] = v
                end
                prompt._is_copy = true
            end
            prompt.use_book_text = false
        end
        if source_mode ~= "summary" then
            -- Full text or AI knowledge: skip summary cache loading
            if not prompt._is_copy then
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do
                    prompt[k] = v
                end
                prompt._is_copy = true
            end
            prompt.use_summary_cache = false
        end
        -- Smart retrieval (D3 — tools_ux_plan.md §4): the pre-gathered bundle stands in
        -- for extracted text; {document_context_section} resolves it via the
        -- "smart_retrieval" branch in message_builder. Mirrors _forced_surrounding_context.
        -- Safe from overwrite: use_book_text was forced false above, so the extractor's
        -- full_document block never runs. An empty bundle (zero-gather) is NOT injected —
        -- the section resolves empty and {text_fallback_nudge} fires (honest degradation).
        if source_mode == "smart_retrieval" and forced_document_context
                and forced_document_context ~= "" then
            message_data.full_document = forced_document_context
            message_data.full_document_label = message_data._tool_task and message_data._tool_task.label
        end
    end

    -- An action that never searches (enable_web_search = false) follows the
    -- reader's web search value in two kinds of run: in Research Mode where it
    -- says so (papers benefit from web enrichment), and answering from AI
    -- knowledge (without document text the web is useful for verification).
    -- ActionService.webRule decides; the marks on the buttons ask it too.
    -- Copy-on-write like every other prompt mutation here: without it this writes through
    -- to the LIVE ActionService cache entry, permanently stripping the action's web-off
    -- for every book until the cache is invalidated (injection_gating_audit).
    if prompt.enable_web_search == false
            and require("koassistant.prompts.action_service").webRule(prompt,
                { research = research_mode_active, source = source_mode }) == "follows" then
        if not prompt._is_copy then
            local original_prompt = prompt
            prompt = {}
            for k, v in pairs(original_prompt) do
                prompt[k] = v
            end
            prompt._is_copy = true
        end
        prompt.enable_web_search = nil
    end

    -- Highlight section scope: limit text extraction to a specific section's page range.
    -- Set by unified action popup when highlight actions are scoped to a section.
    -- Only affects text extraction (book_text, full_document) — not cache saving.
    if highlight_section then
        if not prompt._is_copy then
            local original_prompt = prompt
            prompt = {}
            for k, v in pairs(original_prompt) do
                prompt[k] = v
            end
            prompt._is_copy = true
        end
        prompt._section_scope = highlight_section
    end

    -- Context extraction: auto-extract data when a document is open or path is available
    -- Trust must be evaluated against the provider the request is ACTUALLY dispatched to.
    -- queryChatGPT dispatches on temp_config.provider (= the action's pinned provider when set,
    -- else the global). Evaluating trust against the global features.provider instead would let
    -- an action pinned to an untrusted provider bypass every data-sharing gate via a trusted
    -- global — data going to a provider the user never trusted. (audit v0.20.0 finding C4)
    -- The pending session ⚡ model override re-points dispatch at bake time, AFTER this
    -- gate — fold it in here so trust is judged against the post-override provider.
    local effective_provider = effectiveDispatchProvider(
        temp_config and temp_config.features, prompt,
        (temp_config and temp_config.provider)
            or (config.features and config.features.provider))

    -- An action run from an X-Ray chat: the entry's "Your highlights" block was
    -- judged when its page was built; judge it again for this action's provider
    -- (B396 d; a pin, a run option or ⚡ can send it elsewhere), on the run's
    -- own copy: it holds what was allowed once, which the source's lost at the
    -- dispatch entry (B999)
    if xray_prefix then
        message_data.highlighted_text = require("koassistant.request.attachments").xrayChatTextFor(
            message_data.highlighted_text, temp_config.features or {}, effective_provider, ui)
    end

    -- Text selected in a window (B824): the note is written here, for the
    -- provider the request goes to and with what the reader answered at the
    -- funnel (an Allow once rides temp_config; Continue without leaves the
    -- window's text out), as much of that text as the run's own mode says;
    -- the kinds that went along go on the chat's record
    if window_chat and xray_prefix then
        -- (an action takes of the window's text what it takes of the text
        -- around a selection in the book: WindowChat.actionMode, B846)
        local wc_prefix, wc_kinds = require("koassistant.ui.window_chat").requestPrefix(
            temp_config.features or {}, effective_provider,
            BookSettings.highlightRunBook(temp_config.features or {}, ui), ui, prompt)
        if wc_prefix then message_data.request_prefix = wc_prefix end
        if #wc_kinds > 0 then message_data._window_kinds = wc_kinds end
    end

    -- The text around what you tap (the eighth kind, ruled 2026-10-14) goes only
    -- where it may: the context around a selection and the dictionary's context.
    -- The funnel asked on Ask (Allow once rides temp_config); a Never for all
    -- books, for this book or for this chat, or an Ask left unanswered, drops it
    -- here, for the provider the request goes to
    if window_chat and ((message_data.context and message_data.context ~= "")
            or message_data.surrounding_context_label ~= nil) then
        -- The dictionary's context of a run on words selected in a WINDOW is
        -- that window's text (B846), and so is the section after the request
        -- of an action that takes no note (B877, marked by its own label):
        -- it goes where what the window's text was made from may go (a
        -- footnote: the text around what you tap; an X-Ray entry or a saved
        -- result: what it was built from; a reference entry: nothing of the
        -- reader's), and those kinds go on the chat's record
        local WC = require("koassistant.ui.window_chat")
        if WC.contextAllowed(window_chat, temp_config.features or {}, effective_provider,
                BookSettings.highlightRunBook(temp_config.features or {}, ui), ui) then
            if not message_data._window_kinds then
                local wc_kinds = WC.kinds(window_chat)
                if #wc_kinds > 0 then message_data._window_kinds = wc_kinds end
            end
        else
            message_data.context = nil
            if message_data.surrounding_context_label ~= nil then
                message_data.surrounding_context = nil
                message_data.surrounding_context_label = nil
            end
            if temp_config.features then temp_config.features.dictionary_context = nil end
        end
    elseif (message_data.surrounding_context and message_data.surrounding_context ~= "")
            or (message_data.context and message_data.context ~= "") then
        local NearbyGates = require("koassistant.request.privacy_gates")
        if not NearbyGates.allows("nearby_text", NearbyGates.context(temp_config.features or {},
                effective_provider, { ds = per_book_ds, path = per_book_file })) then
            message_data.surrounding_context = nil
            message_data.context = nil
            if temp_config.features then temp_config.features.dictionary_context = nil end
        end
    end

    -- Open book: full extraction (text, highlights, annotations, stats, etc.)
    -- File browser (sidecar): highlights, annotations, notebook, progress, caches from disk
    local cfg_metadata = config.features and config.features.book_metadata
    local open_doc_file = ui and ui.document and ui.document.file
    local fb_document_path = cfg_metadata and cfg_metadata.file or nil
    -- File browser target: book_metadata.file is set and it's NOT the currently open document
    -- When the target IS the open book, prefer live extraction (more data available)
    local is_file_browser_target = fb_document_path and fb_document_path ~= open_doc_file
    -- A highlight-shaped run that names its own book, or none (B829: words
    -- selected in a window of another book than the open one, or of a general
    -- chat), read nothing from the OPEN book: the extractor below adds the
    -- reading position, chapter and page of the document it is given to every
    -- request, and a quick action on another book's chat went out with the
    -- open book's place as "this book"'s (B874). Such a run is read from its
    -- own book's files, as a run started with no book open is; one that
    -- belongs to no book reads no book at all.
    if context == "highlight" and config.features and config.features._xray_entry_book ~= nil
            and per_book_file ~= open_doc_file then
        fb_document_path = per_book_file
        is_file_browser_target = true
    end

    if ui and ui.document and not is_file_browser_target then
        local extraction_success, ContextExtractor = pcall(require, "koassistant.request.context_extractor")
        if extraction_success and ContextExtractor then
            -- The privacy keys (the switches, the trusted column and list, the
            -- run's allowance) ride in through the gates module's copy (B395),
            -- from the request's own config: the source's allowance was consumed
            -- at the dispatch entry
            local extractor = ContextExtractor:new(ui, require("koassistant.request.privacy_gates").copyPrivacy(temp_config.features, {
                -- Extraction limits
                max_book_text_chars = prompt and prompt.max_book_text_chars or (config.features and config.features.max_book_text_chars),
                max_pdf_pages = config.features and config.features.max_pdf_pages,
                -- Privacy settings
                provider = effective_provider,
                _book_info_level = message_data._book_info_level,
                -- Library scanning (session folders from library dialog override permanent config)
                library_scan_folders = config.features and config.features.library_scan_folders,
                -- the folders the run reads (DataAccess.scanFolders: its folder
                -- window's pick, else the library dialog's for a run started
                -- there, else the permanent ones; 2026-10-20)
                _session_scan_folders = require("koassistant.ui.data_access").scanFolders(plugin,
                    (temp_config.features and temp_config.features.is_library_context) == true, temp_config.features),
                -- Ladder rung 1 (create from nothing): bound {book_text} extraction at
                -- the rung boundary instead of the reader's position (§6 slice 1)
                _ladder_target_ratio = message_data._ladder_target,
                -- Highlights and notes stop at the reader's place while the
                -- request keeps to it (B917; the one decision)
                _notes_stop_at_place = BookSettings.notesStopAtPlace(per_book_ds, config.features,
                    { session = temp_config.features and temp_config.features._spoiler_free_active, context = context }),
            }))
            logger.dbg("KOAssistant: Extractor settings - enable_book_text_extraction=",
                       config.features and config.features.enable_book_text_extraction and "true" or "false/nil")
            if extractor:isAvailable() then
                logger.dbg("KOAssistant: Context extraction starting for action:", prompt and prompt.id or "unknown")
                logger.dbg("KOAssistant: use_book_text=", prompt and prompt.use_book_text and "true" or "false")
                -- Background auto-update: the base prompt's {book_text_section} would trigger
                -- a full to-position extraction that the update prompt never consumes (it uses
                -- only the delta, extracted in the cache block below) — and a background run
                -- that does NOT engage the incremental path aborts anyway. Skip the expensive
                -- part on a pruned COPY (never mutate the shared action table); progress /
                -- highlights extraction still runs. EXCEPT auto-create (§5 decision 1):
                -- a first generation IS the base prompt — it needs the to-position text
                -- (bounded by the max-gap dial, same bound as an update's delta).
                local extract_prompt = prompt or {}
                local prune_book_text = message_data._background_request and extract_prompt.use_book_text
                    and not message_data._background_create
if prune_book_text then
                    local pruned = {}
                    for k, v in pairs(extract_prompt) do pruned[k] = v end
                    pruned.use_book_text = false
                    extract_prompt = pruned
                end
                local extracted = extractor:extractForAction(extract_prompt)
                -- Merge extracted data into message_data
                for key, value in pairs(extracted) do
                    message_data[key] = value
                    logger.dbg("KOAssistant: Extracted data key=", key, "value_len=", type(value) == "string" and #value or "non-string")
                end
                logger.dbg("KOAssistant: Context extraction complete")
                -- Smart-retrieval passages are book text gathered under the gather's
                -- consent. A run option or the Quick preset's model can send this
                -- request to another provider (B345): judge them again for it.
                if source_mode == "smart_retrieval" and message_data.full_document
                        and not extractor:isBookTextExtractionEnabled() then
                    message_data.full_document = nil
                    logger.warn("KOAssistant: smart retrieval passages left out: book text not allowed for",
                        effective_provider)
                    UIManager:show(require("ui/widget/notification"):new{
                        text = _("The book passages were left out: book text sharing is off for this provider."),
                        timeout = 3,
                    })
                end

                -- Compute flow fingerprint for cache staleness detection
                message_data.flow_visible_pages = ContextExtractor.getFlowFingerprint(ui.document)

                -- Truncation metadata (book_text_truncated, full_document_truncated, coverage_*)
                -- is stored in message_data via extraction merge above.
                -- Warning dialog fires later in the pre-send check chain.
            end
        else
            logger.warn("KOAssistant: Failed to load context extractor:", ContextExtractor)
        end
    elseif fb_document_path then
        -- File browser context: extract sidecar data (highlights, annotations, notebook, progress, caches)
        -- No live document — LIVE_BOOK_FLAGS (book_text, page_text, reading_stats) will return empty
        local extraction_success, ContextExtractor = pcall(require, "koassistant.request.context_extractor")
        if extraction_success and ContextExtractor then
            -- The privacy keys ride in through the gates module's copy (B395),
            -- from the request's own config (its allowance)
            local extractor = ContextExtractor:new(nil, require("koassistant.request.privacy_gates").copyPrivacy(temp_config.features, {
                document_path = fb_document_path,
                -- Privacy settings
                provider = effective_provider,
                _book_info_level = message_data._book_info_level,
                -- Library placeholders (the catalog and the engagement lists) were
                -- always empty from the file browser without these (B463)
                library_scan_folders = config.features and config.features.library_scan_folders,
                -- the folders the run reads (the folder rule, as above)
                _session_scan_folders = require("koassistant.ui.data_access").scanFolders(plugin,
                    (temp_config.features and temp_config.features.is_library_context) == true, temp_config.features),
                -- (the place rule, as above: a closed book's place is the one
                -- KOReader stored at its close)
                _notes_stop_at_place = BookSettings.notesStopAtPlace(per_book_ds, config.features,
                    { session = temp_config.features and temp_config.features._spoiler_free_active, context = context }),
            }))
            logger.dbg("KOAssistant: Sidecar extraction for file browser:", fb_document_path)
            local extracted = extractor:extractForAction(prompt or {})
            for key, value in pairs(extracted) do
                message_data[key] = value
                logger.dbg("KOAssistant: Sidecar extracted key=", key, "value_len=", type(value) == "string" and #value or "non-string")
            end
        end
    elseif prompt and prompt.use_library then
        -- No open document but action needs library data — extract library only
        -- Global toggle is absolute gate; session folders bypass folder config only
        -- Judged on the request's own config, as the extractor branches above
        -- are: the run's allowance (Allow once) rides it and nothing else
        local lib_gate = require("koassistant.request.privacy_gates").context(
            temp_config.features or {}, effective_provider, {})
        local lib_toggle = require("koassistant.request.privacy_gates").allows("book_list", lib_gate)
        local scan_folders_to_use
        if lib_toggle then
            -- the folder rule: the run's folder window pick, else the library
            -- dialog's for a run started there, else the permanent folders
            scan_folders_to_use = require("koassistant.ui.data_access").scanFolders(plugin,
                (temp_config.features and temp_config.features.is_library_context) == true, temp_config.features or {})
        end
        if scan_folders_to_use and #scan_folders_to_use > 0 then
            local scan_ok, LibraryScanner = pcall(require, "koassistant.books.library_scanner")
            if scan_ok and LibraryScanner then
                local scan_settings = { library_scan_folders = scan_folders_to_use }
                local scan_result = LibraryScanner.scan(scan_settings)
                if scan_result and scan_result.books and #scan_result.books > 0 then
                    -- Stats enrichment: engagement labels + group placeholders
                    -- Gated: enable_advanced_stats (opt-in) + use_advanced_stats per-action (double-gated)
                    local stats_gated = prompt.use_advanced_stats
                        and require("koassistant.request.privacy_gates").allows("habits", lib_gate)
                    if stats_gated then
                        local stats_ok, StatsReader = pcall(require, "koassistant.books.stats_reader")
                        if stats_ok and StatsReader then
                            local enriched = StatsReader.enrichBooks(scan_result.books)
                            if enriched then
                                -- Attach engagement labels for formatter display
                                for _idx, book in ipairs(scan_result.books) do
                                    book.engagement_label = StatsReader.getEngagementLabel(book)
                                end
                                -- Build group placeholders
                                message_data.stats_groups = StatsReader.buildAllGroups(scan_result.books)
                            end
                        end
                    end
                    local format_options = {}
                    if stats_gated and message_data.stats_groups then
                        format_options.include_engagement = true
                    end
                    message_data.library_content = LibraryScanner.format(scan_result, format_options)
                else
                    message_data.library_content = ""
                end
            end
        else
            message_data.library_content = ""
        end
    end

    -- Multi-book sidecar enrichment for library items actions
    -- When a library action declares sidecar flags (use_highlights, use_annotations, use_notebook),
    -- read per-book data from sidecars and attach to books_info entries for message_builder.
    if (context == "library" or context == "multi_file_browser")
            and message_data.books_info and prompt
            and (prompt.use_highlights or prompt.use_annotations or prompt.use_notebook) then
        local extraction_ok, ContextExtractor = pcall(require, "koassistant.request.context_extractor")
        if extraction_ok and ContextExtractor then
            -- Privacy: the same gates as single-book sidecar extraction, judged
            -- for the effective dispatch provider and each book's own values, on
            -- the request's own config (the run's allowance covers every picked book)
            local features = temp_config.features or {}

            local total_sidecar_chars = 0
            for _idx, book in ipairs(message_data.books_info) do
                if book.file then
                    -- Per-book privacy overrides (Book Settings ▸ Privacy & Data): each
                    -- scanned book can allow/deny its own channels; deny beats
                    -- trusted — same semantics as the single-book extractor.
                    local b_gate = { features = features, provider = effective_provider,
                        book = require("koassistant.request.privacy_gates").bookOverrides(book.file, ui),
                        once = require("koassistant.request.privacy_gates").onceFor(features, book.file) }
                    local b_highlights = require("koassistant.request.privacy_gates").allows("highlights", b_gate)
                    local b_annotations = require("koassistant.request.privacy_gates").allows("annotations", b_gate)
                    local b_notebook = require("koassistant.request.privacy_gates").allows("notebook", b_gate)

                    -- Highlights
                    if prompt.use_highlights and b_highlights then
                        local annotations = ContextExtractor.readSidecarAnnotations(book.file)
                        local result = ContextExtractor.formatHighlights(annotations)
                        if result.formatted ~= "" then
                            book._highlights = result.formatted
                            book._highlights_count = result.count
                            total_sidecar_chars = total_sidecar_chars + #result.formatted
                        end
                    end

                    -- Annotations (with degradation)
                    if prompt.use_annotations and b_annotations then
                        local annotations = ContextExtractor.readSidecarAnnotations(book.file)
                        local result = ContextExtractor.formatAnnotations(annotations,
                            { record = ContextExtractor.noteRecord(book.file, ui) })
                        if result.formatted ~= "" then
                            book._annotations = result.formatted
                            book._annotations_count = result.count
                            book._annotations_degraded = false
                            total_sidecar_chars = total_sidecar_chars + #result.formatted
                        end
                    elseif prompt.use_annotations and b_highlights then
                        -- Degrade to highlights-only when annotations blocked
                        local annotations = ContextExtractor.readSidecarAnnotations(book.file)
                        local result = ContextExtractor.formatHighlights(annotations)
                        if result.formatted ~= "" then
                            book._annotations = result.formatted
                            book._annotations_count = result.count
                            book._annotations_degraded = true
                            total_sidecar_chars = total_sidecar_chars + #result.formatted
                        end
                    end

                    -- Notebook
                    if prompt.use_notebook and b_notebook then
                        local notebook_content = ContextExtractor.readSidecarNotebook(book.file)
                        if notebook_content ~= "" then
                            book._notebook = notebook_content
                            total_sidecar_chars = total_sidecar_chars + #notebook_content
                        end
                    end

                    -- Progress (for display in per-book headers)
                    local progress_allowed = require("koassistant.request.privacy_gates").allows("position", b_gate)
                    if progress_allowed then
                        local progress = ContextExtractor.readSidecarProgress(book.file)
                        if progress.formatted ~= "" then
                            book._progress = progress.formatted
                        end
                    end
                end
            end
            message_data._total_sidecar_chars = total_sidecar_chars
        end
    end

    -- Full-document or update-to-100%: override progress to 100% so cache is stored at 1.0
    -- and extraction covers the entire document. A closed book's run (the file
    -- browser's, or a hub's beside an open book) goes to 100% too, with no page
    -- of the OPEN book as its own (the sweep of 2026-11-06); the complete
    -- analysis flag is consumed here (a dialog's config carries it just in time)
    local complete_analysis = config.features and config.features._complete_analysis
    if config.features then config.features._complete_analysis = nil end
    if config.features and (config.features._full_document_xray or config.features._update_to_full_progress or complete_analysis)
            and ((ui and ui.document) or is_file_browser_target) then
        message_data.progress_decimal = "1.0"
        message_data.reading_progress = "100%"
        if ui and ui.document and not is_file_browser_target then
            message_data.progress_page = ui.document.info and ui.document.info.number_of_pages
        end
    end

    -- Ladder rung (§6 slice 1): generate AS IF the reader stood at the rung boundary.
    -- This one override anchors everything downstream — prompt placeholders
    -- ({reading_progress}, the spoiler line), the incremental extraction's to_page,
    -- and the progress the rung is saved at.
    if message_data._ladder_target and ui and ui.document then
        local lt = message_data._ladder_target
        message_data.progress_decimal = tostring(lt)
        message_data.reading_progress = math.floor(lt * 100 + 0.5) .. "%"
        -- The target is a flow position; the saved page is raw (B335)
        message_data.progress_page = require("koassistant.request.context_extractor")
            .rawPageAt(ui.document, lt) or message_data.progress_page
    end

    -- B765: an X-Ray built up to a position that IS the end of the work ends
    -- with the Conclusion, as a whole-book build does (the whole-book prompt
    -- asks for it itself; an update takes its own swap in the cache branch)
    if prompt and prompt.id == "xray" and type(prompt.prompt) == "string"
            and not (config.features and config.features._full_document_xray)
            and (tonumber(message_data.progress_decimal) or 0) >= 0.995 then
        local at_end = PromptsActions.xrayPromptAtEnd(prompt.prompt)
        if at_end ~= prompt.prompt then
            local original_prompt = prompt
            prompt = {}
            for k, v in pairs(original_prompt) do prompt[k] = v end
            prompt._is_copy = true
            prompt.prompt = at_end
            message_data._xray_at_end = true
        end
    end

    -- Where the saved page starts in the text (B503): the page number holds in
    -- this layout only, the position in any (another device, a rotation, a
    -- font change), so the next update starts where this request's text ends
    if message_data.progress_page and ui and ui.document and not is_file_browser_target then
        message_data.progress_xpointer = require("koassistant.request.context_extractor")
            .pageXPointer(ui.document, message_data.progress_page)
    end

    -- Get domain context if a domain is set (skip if action opts out)
    -- Priority: prompt.domain (locked) > book domain (DocSettings) > global selected_domain
    -- Book domain "_none" = explicit override to no domain (blocks global fallthrough)
    -- Uses per_book_ds hoisted earlier (shared with research mode resolution)
    local domain_context = nil
    local skip_domain = prompt and prompt.skip_domain
    local domain_id = nil
    if not skip_domain then
        if prompt and prompt.domain then
            domain_id = prompt.domain
        else
            domain_id = require("koassistant.books.book_settings").resolveDomain(
                per_book_ds, config.features)
        end
    end
    if domain_id then
        local DomainLoader = require("koassistant.prompts.domain_loader")
        -- Get custom domains from config for lookup
        local custom_domains = config.features and config.features.custom_domains or {}
        local domain = DomainLoader.getDomainById(domain_id, custom_domains)
        if domain then
            domain_context = domain.context
        end
    end

    -- Response caching: check for cached response and switch to update prompt if applicable
    -- Cache when: action supports it and file is known (open book or file browser metadata fallback)
    local using_cache = false
    local cached_progress_display = nil
    local cache_entry_existed = false
    -- The book this request is about: per_book_file above (a highlight's is the
    -- open book; any other request's is its book_metadata target first), so a
    -- closed book's request started beside another open book (a Book Hub, a
    -- group hub) reads and writes ITS cache, never the open book's (B387).
    -- Recorded on the request's config: every reader of the answer's artifact
    -- (the dialog, executeDirectAction) opens where it was written.
    local cache_file = per_book_file
    if temp_config then temp_config._cache_file = cache_file end
    local cache_enabled = prompt and prompt.use_response_caching and cache_file

    -- A deferred rebuild leaves the outgoing X-Ray on disk while the new one is
    -- generated (round 25) — it must never be read as an incremental base
    if cache_enabled and not (config.features and (config.features._full_document_xray
            or config.features._xray_rebuild)) then
        local ActionCache = require("koassistant.artifacts.action_cache")
        -- Ladder chain: rung N+1 continues from rung N (injected by the fire path),
        -- never from the live cache — the live X-Ray tracks the reader throughout
        -- the build (§6 slice 1). A step with no base creates from scratch: a
        -- pre-swap REBUILD rung (the surviving old artifact would merge the
        -- lineage it replaces back in, 2026-08-15 device round), the
        -- introduction and the rung after it (the installed introduction read
        -- as rung 1's base, B336)
        local cached_entry = require("koassistant.xray.xray_auto").updateBaseFor(message_data,
            function() return ActionCache.get(cache_file, prompt.id) end)
        cache_entry_existed = (cached_entry ~= nil and cached_entry.result ~= nil)
        -- The base's pages in this layout (B503): saved on another device, or
        -- before a rotation or a font change, its page number points elsewhere
        -- in the text; the update starts where the base's text ended
        if cached_entry and ui and ui.document
                and require("koassistant.storage.doc_settings").samePath(ui.document.file, cache_file) then
            cached_entry = require("koassistant.request.context_extractor").entryInLayout(ui.document, cached_entry)
        end

        if cached_entry and message_data.progress_decimal then
            local current_progress = tonumber(message_data.progress_decimal) or 0
            local cached_progress = cached_entry.progress_decimal or 0

            -- Research track consistency: force-match the track that built the cache.
            -- If cache was built with research mode ON but it's now OFF (or vice versa),
            -- re-swap prompts to maintain schema consistency during updates.
            -- Only applies when cache explicitly tracked research mode (non-nil).
            -- Legacy caches (nil) follow the current research mode setting.
            local cache_research = cached_entry.used_research_mode
            -- B337(c): a build without research stamps nothing, so a nil stamp
            -- cannot tell a fiction lineage from a legacy one. An X-Ray names
            -- its track in its own JSON; read it where that can matter: this run
            -- is a paper's (the Type set since the build), or the X-Ray is one
            -- from before the stamp (until B973 a DOI brought it back to its track)
            if cache_research == nil and prompt.id == "xray" and (research_mode_active
                    or tostring(cached_entry.result):find('"type"%s*:%s*"academic"') ~= nil) then
                local lineage = require("koassistant.xray.xray_parser").parse(cached_entry.result)
                local lineage_type = type(lineage) == "table" and lineage.type
                if lineage_type == "fiction" or lineage_type == "nonfiction" then
                    cache_research = false
                elseif lineage_type == "academic" then
                    cache_research = true
                end
            end
            if cache_research ~= nil and cache_research ~= (research_mode_active or false) then
                research_mode_active = cache_research
                -- Re-apply (or undo) the academic prompt swap
                if cache_research and prompt.doi_prompt then
                    -- Cache was academic, current is not — swap to academic track
                    local original_prompt = prompt
                    prompt = {}
                    for k, v in pairs(original_prompt) do prompt[k] = v end
                    prompt.prompt = original_prompt.doi_prompt
                    if original_prompt.doi_complete_prompt then
                        prompt.complete_prompt = original_prompt.doi_complete_prompt
                    end
                    if original_prompt.doi_update_prompt then
                        prompt.update_prompt = original_prompt.doi_update_prompt
                    end
                end
                -- Note: if cache was NOT academic but current IS academic, the swap already
                -- happened at the top. We need to undo it by using the original non-doi prompts.
                -- The prompt was already copied, so doi_prompt fields are still on it.
                -- We can detect this: if prompt.prompt == prompt.doi_prompt (same swap), revert.
                -- Simpler: re-lookup the original action.
                if not cache_research and prompt._original_prompt_text then
                    local original_prompt = prompt
                    prompt = {}
                    for k, v in pairs(original_prompt) do prompt[k] = v end
                    prompt.prompt = original_prompt._original_prompt_text
                    prompt.update_prompt = original_prompt._original_update_prompt
                    prompt.complete_prompt = original_prompt._original_complete_prompt
                end
            end

            -- For X-Ray: skip incremental update if cache is legacy markdown (not JSON)
            -- Force a full regeneration to produce structured JSON output
            local XrayParser = require("koassistant.xray.xray_parser")
            local skip_legacy = prompt.id == "xray" and not XrayParser.isJSON(cached_entry.result)
            if skip_legacy then
                logger.dbg("KOAssistant: Legacy markdown X-Ray cache detected, forcing full regeneration for JSON output")
            end

            -- AI-knowledge source: skip incremental update_prompt (it expects {incremental_book_text_section})
            -- Use fresh prompt with updated {reading_progress} instead (pseudo-update like X-Ray Simple)
            local skip_incremental = source_mode == "ai_knowledge" and prompt.update_prompt

            -- Cache permission re-check (audit v0.20.0 finding G5): the update path re-sends the
            -- cached result verbatim, so re-apply the same dynamic gate the extractor uses on
            -- cache-placeholder reads. A Recap/X-Ray cache built with text extraction / highlight
            -- sharing ON must not be re-sent after the user revokes consent (Recap has no
            -- `requires` field, so nothing else protects it). Trust is evaluated against the
            -- effective dispatch provider (consistent with C4). If a needed permission is now off,
            -- skip the cache and fall through to a fresh full generation.
            -- The cache's stamps say what it was built from; the gates judge each
            -- kind for the effective dispatch provider and the cache's book (its
            -- own values win both ways): the update path re-sends the cached
            -- result verbatim, so it honours them like a fresh read.
            local cache_gate = { features = temp_config.features or {}, provider = effective_provider,
                book = require("koassistant.request.privacy_gates").bookOverrides(cache_file, ui),
                once = require("koassistant.request.privacy_gates").onceFor(temp_config.features, cache_file) }
            local cache_kinds = require("koassistant.request.privacy_gates").stampedKinds(cached_entry)
            local cache_text_ok = not cache_kinds.book_text
                or require("koassistant.request.privacy_gates").allows("book_text", cache_gate)
            local cache_highlights_ok = not cache_kinds.highlights
                or require("koassistant.request.privacy_gates").allows("highlights", cache_gate)
            local cache_read_allowed = cache_text_ok and cache_highlights_ok
            if not cache_read_allowed then
                logger.dbg("KOAssistant: Cached", prompt.id,
                    "result withheld from update - permission revoked since cache build")
            end

            -- Use cache if we've progressed by at least 1% since last time.
            -- The new text is cut from the open document, so only a request
            -- about the open book updates: a closed book's run (a file browser
            -- row, a Book Hub beside another book) starts over, where it used to
            -- fail on the missing document or read the other book's pages
            if not skip_legacy and not skip_incremental and cache_read_allowed
                    and current_progress > cached_progress + 0.01 and prompt.update_prompt
                    and ui and ui.document
                    and require("koassistant.storage.doc_settings").samePath(ui.document.file, cache_file) then
                using_cache = true
                cached_progress_display = math.floor(cached_progress * 100) .. "%"
                logger.dbg("KOAssistant: Using cached response from", cached_progress_display, "for", prompt.id)

                -- Switch to update prompt (create a shallow copy to avoid modifying original)
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do
                    prompt[k] = v
                end
                prompt.prompt = original_prompt.update_prompt

                -- Add cache data for placeholder substitution (neither the
                -- dormant carry ledger — item 49 — nor the mechanical
                -- background lines — round 28 — ever ride an update prompt;
                -- safe no-op on prose caches)
                -- An X-Ray has a block of its own for this place, made below
                -- once the new slice is read
                message_data.cached_result = prompt.id ~= "xray" and XrayParser.stripForPromptJSON(cached_entry.result) or nil
                message_data.cached_progress = cached_progress_display
                message_data.cached_progress_decimal = cached_progress
                -- Stash previous cache's metadata for sticky-true inheritance
                message_data.cached_used_book_text = cached_entry.used_book_text
                message_data.cached_used_highlights = cached_entry.used_highlights
                message_data.cached_used_annotations = cached_entry.used_annotations
                -- Timeline slice 1: base identity + coverage union at save time
                message_data.cached_timestamp = cached_entry.timestamp
                message_data.cached_coverage_spans = cached_entry.coverage_spans

                -- For X-Ray: parse the cached result for the merge-based update
                -- (its entity index is built below, once the new slice is read)
                if prompt.id == "xray" and XrayParser.isJSON(cached_entry.result) then
                    local parsed_cache = XrayParser.parse(cached_entry.result)
                    if parsed_cache and not parsed_cache.error then
                        message_data._parsed_old_xray = parsed_cache
                    end
                end

                -- Category-filtered lineage (presets v0.21): the update prompt's
                -- generic "add new characters/timeline entries" lines could
                -- reintroduce categories the create dropped — the STAMP rides
                -- as an explicit restriction clause (the cached JSON's key set
                -- already self-enforces most of it). On UPDATES the stamp is
                -- the lineage truth in BOTH directions: it must also OVERWRITE
                -- a sidecar selection the create-side block staged (a filtered
                -- preference over a full lineage must not mis-stamp the save).
                if prompt.id == "xray" then
                    -- The status block is lineage truth too (B271): an X-Ray
                    -- built without one is updated without one, and an update
                    -- with nothing new may answer an empty object
                    local cached_status = PromptsActions.normalizeXrayStatus(cached_entry.xray_status)
                    message_data._xray_status_applied = cached_status
                    -- A create prompt's end-of-work swap is not this update's
                    message_data._xray_at_end = nil
                    if cached_status then
                        prompt.prompt = PromptsActions.xrayUpdateWithoutStatus(prompt.prompt)
                    elseif current_progress >= 0.995 then
                        -- B765: the update that reaches the end of the work
                        -- asks for the Conclusion, as a whole-book build does
                        local old = message_data._parsed_old_xray
                        local at_end = PromptsActions.xrayPromptAtEnd(prompt.prompt,
                            old and (XrayParser.isAcademic(old) and "academic"
                                or XrayParser.isFiction(old) and "fiction" or "nonfiction") or nil)
                        message_data._xray_at_end = at_end ~= prompt.prompt or nil
                        prompt.prompt = at_end
                    end
                    if cached_entry.xray_categories then
                        local cat_keys = PromptsActions.xrayCategoryKeysFor(
                            cached_entry.xray_categories,
                            message_data._parsed_old_xray and message_data._parsed_old_xray.type)
                        if #cat_keys > 0 then
                            prompt.prompt = prompt.prompt
                                .. "\n\nThis X-Ray deliberately tracks ONLY these entry categories: "
                                .. table.concat(cat_keys, ", ")
                                .. ". Do not add entries in any other category or introduce new category keys."
                                .. (cached_status and "" or " The always-required status object is unaffected.")
                        end
                    end
                    message_data._xray_categories_applied =
                        PromptsActions.normalizeXrayCategories(cached_entry.xray_categories)
                    -- Depth is lineage truth too (change only at lineage start):
                    -- the update carries the stamp and tells the model the
                    -- per-entry budget it must keep, so Light lineages do not
                    -- grow Standard-sized entries on every update
                    local cached_depth = PromptsActions.normalizeXrayDepth(cached_entry.xray_depth)
                    message_data._xray_depth_applied = cached_depth
                    if cached_depth == "light" then
                        prompt.prompt = prompt.prompt
                            .. "\n\nThis X-Ray is kept LIGHT: one sentence per entry (two for the central few), only figures who return or shape what happens, only turning points in the timeline, connections only where needed to follow the work. Write new and re-emitted entries at that depth."
                    elseif cached_depth == "deep" then
                        prompt.prompt = prompt.prompt
                            .. "\n\nThis X-Ray is kept DEEP: 3-5 sentences for major entries and 1-2 for minor ones including why they matter, every figure the reader encounters, every development in the timeline, connections carrying the relationship and what it changes. Write new and re-emitted entries at that depth."
                    end
                end

                -- Get incremental book text (from cached to current position)
                -- If text extraction is disabled, getBookTextRange returns empty — AI updates from training knowledge
                local extraction_success, ContextExtractor = pcall(require, "koassistant.request.context_extractor")
                -- An action whose text the reader unticked sends none, its
                -- update included (B395 slice 5, P6): the model updates from
                -- the cached result alone
                if extraction_success and ContextExtractor and prompt.use_book_text ~= false then
                    local extractor = ContextExtractor:new(ui, require("koassistant.request.privacy_gates").copyPrivacy(temp_config.features, {
                        max_book_text_chars = prompt.max_book_text_chars or (config.features and config.features.max_book_text_chars),
                        max_pdf_pages = config.features and config.features.max_pdf_pages,
                        -- The provider this extractor judges for, as its siblings (audit G5 rider).
                        provider = effective_provider,
                    }))
                    -- Use raw page numbers for extraction range
                    -- (flow-aware progress * total_pages gives wrong pages when hidden flows active)
                    local total_pages = ui.document.info and ui.document.info.number_of_pages or 0
                    local from_page = cached_entry.progress_page
                        or ContextExtractor.rawPageAt(ui.document, cached_progress) or 0
                    local to_page = tonumber(message_data.progress_page)
                        or ContextExtractor.rawPageAt(ui.document, current_progress) or 0
                    local from_raw = total_pages > 0 and from_page / total_pages or cached_progress
                    local to_raw = total_pages > 0 and to_page / total_pages or current_progress
                    local range_result = extractor:getBookTextRange(from_raw, to_raw, { chapters = prompt.cache_as_xray })
                    message_data.incremental_book_text = range_result.text
                    logger.dbg("KOAssistant: Extracted incremental book text:", range_result.char_count, "chars")
                    -- Nothing readable in what is new, for an action that updates from it (Step 0.5)
                    message_data.incremental_text_empty = (not range_result.disabled
                        and (range_result.char_count or 0) == 0 and type(prompt.prompt) == "string"
                        and prompt.prompt:find("{incremental_book_text", 1, true) ~= nil) or nil

                    -- Store truncation metadata for pre-send warning dialog
                    if range_result.truncated and not range_result.disabled then
                        message_data.incremental_book_text_truncated = true
                        message_data.incremental_coverage_start = range_result.coverage_start
                        message_data.incremental_coverage_end = range_result.coverage_end
                        message_data.incremental_cut_by = range_result.cut_by
                    end
                end

                -- The entity index for the merge-based update. Built after the
                -- slice is read (B394 slice 4): of the names carried from other
                -- books it lists only the ones this slice mentions. With no
                -- slice text it lists them all, as before.
                if message_data._parsed_old_xray then
                    local old_xray = message_data._parsed_old_xray
                    -- a Never book's carried names stay off the bridge (B395 slice 5)
                    local exclude_files = require("koassistant.xray.xray_merge").neverSourceFiles(
                        old_xray, temp_config.features, effective_provider, ui)
                    -- Entry by entry (B1004), an X-Ray from before there was
                    -- this way too (B1053): the entries as a list, each with a
                    -- number, in full the ones the new slice names; the answer
                    -- brings only what is new, and XrayUpdate.merge puts it in
                    -- its place. nil = asked for in the way below
                    local status = message_data._xray_status_applied == "off" and "off"
                        or message_data._xray_at_end and "end" or nil
                    local xray_kind = XrayParser.isFiction(old_xray) and "fiction" or "nonfiction"
                    local step = require("koassistant.xray.xray_update").request(old_xray, prompt.prompt, {
                        at = math.floor(current_progress * 100 + 0.5),
                        from = math.floor(cached_progress * 100 + 0.5),
                        text = message_data.incremental_book_text,
                        status = status, status_line = PromptsActions.xrayUpdateStatusLine(status, xray_kind),
                        last_step = current_progress >= 0.995,
                        depth = message_data._xray_depth_applied,
                        categories = PromptsActions.xrayCategoryKeysFor(cached_entry.xray_categories, xray_kind),
                        never_pairs = require("koassistant.artifacts.action_cache").getNeverMergePairs(cache_file),
                        exclude_files = exclude_files,
                    })
                    if step then
                        prompt.prompt = step.prompt
                        message_data.cached_result = step.context
                        -- one number for the place the X-Ray stands at
                        message_data.cached_progress = step.opts.from .. "%"
                        message_data._xray_step = step
                    else
                        message_data.entity_index = XrayParser.buildEntityIndex(old_xray,
                            { text = message_data.incremental_book_text, exclude_files = exclude_files })
                    end
                end
                -- (without a step: the stored result whole)
                message_data.cached_result = message_data.cached_result
                    or XrayParser.stripForPromptJSON(cached_entry.result)

                -- The update prompt sends only {cached_result} + the incremental
                -- delta; the generic to-position extraction (book_text) never
                -- rides an update request. Drop it so the large-extraction
                -- warning counts what is actually sent (a 73->83% extend of a
                -- big book warned at ~1M chars while the request carried the
                -- ~119K delta) and the dead string is freed before the send.
                -- Guarded on the placeholders so a custom update_prompt that
                -- DOES reference them keeps its text.
                if type(prompt.prompt) == "string"
                        and not prompt.prompt:find("{book_text", 1, true)
                        and not prompt.prompt:find("{full_document", 1, true) then
                    message_data.book_text = nil
                    message_data.full_document = nil
                end
            end
        end
    end

    -- Background auto-update invariant (xray_background_plan.md §4 — outcome-based,
    -- "abort, never fall through"): a user tap that misses the incremental path falls
    -- through to a FULL generation, which is correct; an unattended fire doing the same
    -- is an unconsented full-book spend. If `using_cache` did not engage — for ANY
    -- reason (missing entry, legacy cache, ai_knowledge source, revoked read gate,
    -- delta too small) — abort before any further extraction or send.
    if message_data._background_request and not using_cache then
        -- Auto-create carve-out (xray_ecosystem_plan.md §5 decision 1): the
        -- explicitly-flagged create path may run the fresh generation — but ONLY
        -- when no X-Ray exists at all. An existing-but-ineligible artifact
        -- (legacy, ai_knowledge, revoked read gate) stays manual.
        if message_data._background_create and not cache_entry_existed then
            logger.dbg("KOAssistant: background X-Ray create - fresh generation engaged")
        else
            logger.dbg("KOAssistant: background X-Ray update aborted - incremental path did not engage")
            if on_complete then on_complete(nil, "background: incremental update not applicable") end
            return nil
        end
    end

    -- Action-scoped history stopgap (action_history_plan.md v0.5): general
    -- actions whose prompt references {previous_results} get the assistant
    -- replies from their own recent saved runs injected. Which saved chats
    -- are the action's own is Attachments.isRunOf's rule (the id a chat kept,
    -- the name for an older chat); needs
    -- saved runs (auto_save_all_chats default covers this). Inline requires:
    -- no new file-local upvalues in this function (60-upvalue cap).
    if context == "general" and prompt and type(prompt.prompt) == "string"
            and prompt.prompt:find("{previous_results", 1, true) then
        local ok_prev, prev = pcall(function()
            local Attachments = require("koassistant.request.attachments")
            local chats = require("koassistant.chat.chat_history_manager"):new():getGeneralChats()
            return Attachments.buildPreviousResults(chats, prompt.text, 3, prompt.id)
        end)
        if ok_prev and prev then
            message_data.previous_results = prev
            logger.dbg("KOAssistant: previous_results injected, len=" .. #prev)
        end
    end

    -- Whether web search will be active for this request: the bake's own
    -- layers, read before it runs (B588: a run option's web pick and the
    -- Quick preset were left out, so the nudge told the model to search
    -- with web off). MessageBuilder picks the web-aware hallucination nudge
    -- (the request's own copy, temp_config.features: the run option's pick
    -- and the Quick preset's flags were consumed from the source config at
    -- the dispatch entry and live only on the copy now).
    -- With the request's own model (the copy's, an action's pin included):
    -- the wording goes only where that provider and model can search (B798).
    message_data.web_search_active = webSearchPreview(prompt, temp_config.features,
        temp_config.provider or config.provider or config.default_provider, temp_config.model,
        plugin and plugin.ui)

    -- Spoiler protection, message side (spoiler_posture_plan.md §3, B3/B4): resolve
    -- the request-layer posture for this action so prompts carrying
    -- {spoiler_free_nudge} (wiki, custom actions) resolve it in place. Same rule as
    -- the system-side bake in buildUnifiedRequestConfig — session chip (the copy that
    -- rode into temp_config at dispatch; direct/headless entries carry none) >
    -- the Type > book > global; skip_spoiler = true opts out; book/highlight
    -- contexts only. A text whose Type leaves nothing to spoil is told as one
    -- (Templates.spoilerLine). B4: prefer the live position over the (possibly
    -- scrubbed) metadata table so the nudge keeps its progress-bounded variant,
    -- where the reader's place may go out at all (as the live line asks).
    -- (A highlight-shaped run of NO book, B829: nothing to protect and no
    -- position. One of another book than the open one: that book's saved
    -- place from the extraction above, never the open book's, B874.)
    if context ~= "general" and context ~= "library"
            and not (prompt and prompt.skip_spoiler == true)
            and not (context == "highlight" and config.features and config.features._xray_entry_book == false) then
        local sp = BookSettings.resolveSpoilerPosture(per_book_ds, config.features,
            { session = temp_config.features and temp_config.features._spoiler_free_active })
        local nothing_to_spoil = not sp.protected
            and BookSettings.typeWithoutSpoilers(per_book_ds, config.features) ~= nil
        if sp.protected or nothing_to_spoil then
            message_data.spoiler_free = sp.protected or nil
            message_data.nothing_to_spoil = nothing_to_spoil or nil
            if not message_data.reading_progress and require("koassistant.request.privacy_gates").allows("position",
                    { features = temp_config.features or {}, provider = effective_provider }) then
                message_data.reading_progress =
                    (message_data.book_metadata and message_data.book_metadata.reading_progress)
                    or (ui and ui.document and not is_file_browser_target
                        and require("koassistant.request.context_extractor")
                            :new(ui):getReadingProgress().formatted)
                    or nil
            end
        end
    end

    -- Build and add the consolidated message
    -- System prompt and domain are now in config.system (unified approach)
    local consolidated_message = buildConsolidatedMessage(prompt, context, message_data, nil, nil, true)
    -- Merge payload injection (§6 slice 3 wire-safety): the artifact JSON enters
    -- the message ONLY here — after every placeholder pass has run — via
    -- brace-free sentinel tokens (single-pass replace, inserted content never
    -- rescanned). Inline require: no new file-local upvalues (60-upvalue cap).
    if message_data._merge_payload then
        consolidated_message = require("koassistant.xray.xray_merge").injectPayload(
            consolidated_message, message_data._merge_payload)
    end
    -- B337(b): an X-Ray create carries the table of contents of the text it
    -- sends, up to where that text ends (a checkpoint's target, the reader's
    -- page, or the whole book), so front matter reads as front matter. After
    -- the placeholder pass, like the payload: titles are book data.
    if prompt and prompt.cache_as_xray and not using_cache and ui and ui.document
            and ((message_data.book_text or "") ~= "" or (message_data.full_document or "") ~= "")
            and not (config.features and (config.features._section_scope
                or config.features._section_xray)) then
        local full = config.features and config.features._full_document_xray
        local end_page = message_data._ladder_target and require("koassistant.request.context_extractor")
            .rawPageAt(ui.document, message_data._ladder_target, true)
        local outline = require("koassistant.tools.book_tools").xrayOutlineBlock(ui, end_page, full)
        if outline then consolidated_message = consolidated_message .. "\n\n" .. outline end
    end
    history:addUserMessage(consolidated_message, true, message_data.picture and { message_data.picture } or nil)

    -- Attach chip (attach_plan.md §4): staged attachments follow the action's
    -- consolidated message as their own is_context message (gather-bundle
    -- pattern). AFTER, not before: Notebook.saveChat (and friends) treat the
    -- FIRST user message as THE context message.
    if attachments_active then
        local Attachments = require("koassistant.request.attachments")
        -- Their consent, again, for the provider this request goes to: on the
        -- run's own copy, which holds what was allowed once (B999)
        message_data._attached_kinds = Attachments.addTo(history, Attachments.forProvider(
            Attachments.getList(), temp_config.features, effective_provider, ui), temp_config.features, per_book_file)
        -- Consume-and-clear: attachments are single-send context. Clearing here
        -- (not only at the next fresh input-open) keeps the module list empty when
        -- the viewer opens, so a reply's Attach chip starts fresh and can't inherit
        -- this send's leftovers (reply parity, slice (b)).
        Attachments.clear()
    end

    -- A part of the text that goes along with it (B1072): what stands on the Scope button of
    -- the window it was started from, else Send with Every Request. It joins the chat once
    -- its size is settled (runPreSendWarnings)
    message_data._along = require("koassistant.ui.book_part").forRun(prompt, temp_config.features, {
        plugin = plugin, ui = ui, provider = effective_provider,
        session = temp_config.features._spoiler_free_active,
    })

    -- Store domain in history for saving with chat
    if domain_id then
        history.domain = domain_id
    end

    -- Track if user provided additional input
    local has_additional_input = additional_input and additional_input ~= ""

    -- Build unified request config for ALL providers
    -- Pass the prompt/action object which contains behavior_variant/behavior_override
    -- Pass resolved research mode as transient flag (consumed by buildUnifiedSystem)
    temp_config.features = temp_config.features or {}
    temp_config.features._research_mode_active = research_mode_active or nil
    local action = prompt._action or prompt  -- Use underlying action if available
    buildUnifiedRequestConfig(temp_config, domain_context, action, plugin)
    -- The answer language once more at the request's end (B891): a built-in
    -- action tapped with nothing typed. The prompt as this request sends it
    -- (an X-Ray's, a section's) says whether it names a language itself;
    -- BookToolRunner.queryWith puts the line on the wire of the first request.
    -- A language picked for the chat (B893) is the one it names
    temp_config.features._answer_language_line = require("koassistant.prompts.system_prompts").answerLanguageLine(
        prompt, temp_config.features._session_language or (temp_config.system and temp_config.system.response_language),
        additional_input, temp_config.features._session_language)
    -- What this action's request is to look up itself (BookToolRunner.queryWith takes it)
    temp_config.features._tool_task = message_data._tool_task

    -- Capture the original action ID before any prompt modifications (for cache save)
    local original_action_id = prompt and prompt.id

    -- Round 28 (#90): exact-retry handle for the unusable-X-Ray dialog in
    -- handleResponse — one upvalue instead of nine (upvalue-cap discipline)
    local retry_args = { prompt_type_or_action, highlightedText, ui, configuration,
        existing_history, plugin, additional_input, on_complete, book_metadata }
    -- The run's data allowance (Allow once, B395) covers its retry: the source
    -- consumed it, the retry puts it back
    retry_args.data_once = temp_config.features and temp_config.features._data_once
    -- So are its chat window's chips and picks: a book kept out of the first
    -- request (Send book info off) was named in the second (B1003)
    retry_args.from_window = from_window
    -- The model a run option applied (B345): the unusable-X-Ray retry runs on it
    -- again (X-Ray takes a run option's model only; the bake consumed the pick)
    local applied_run_model = temp_config.features and temp_config.features._run_model
    if type(applied_run_model) == "table" and applied_run_model.provider then
        retry_args.run_variant = { provider = applied_run_model.provider, model = applied_run_model.model }
    end

    -- B930: a run that is waited for in a window, for a caller that only shows
    -- its answer, can leave that window. From here on the run's completion is
    -- the one that knows about it (the retry above keeps the caller's own:
    -- it is a new run, with an offer of its own).
    on_complete = offerBackground(on_complete, temp_config, prompt, config.features, cache_file, cache_enabled,
        message_data, book_metadata, { history = history, config = temp_config, document_path = per_book_file,
            plugin = plugin, book_metadata = message_data.book_metadata or book_metadata }, additional_input)

    -- Get response from AI with callback for async streaming
    local function handleResponse(success, answer, err, reasoning, web_search_used, usage)
        -- Token usage rides on message_data (a captured table; no new upvalue for the
        -- nested cache-write closures) and is stamped into every artifact cache entry
        -- (tokens_in/out/reasoning) so builds can be compared afterwards
        message_data._usage = type(usage) == "table" and usage or nil
        -- (an X-Ray update that was asked for twice cost both requests)
        if message_data._usage_before then
            message_data._usage = require("koassistant.tools.book_tool_runner").mergeUsage(
                message_data._usage_before, message_data._usage)
        end
        -- Smart retrieval (D3): the gather ran standalone before this request — fold its
        -- lookups into this response's provenance (per-message indicator + Show Sources)
        if success and message_data._smart_retrieval_lookups then
            if type(web_search_used) ~= "table" then
                web_search_used = web_search_used and { web_search = true } or {}
            end
            web_search_used.book_tools = web_search_used.book_tools
                or message_data._smart_retrieval_lookups
        end
        -- Plain boolean for cache metadata: a provenance TABLE means web search only
        -- when its web_search field says so (it may carry only book_tools)
        local web_search_flag = type(web_search_used) == "table"
            and (web_search_used.web_search == true)
            or (web_search_used == true)
        if success and answer and answer ~= "" then
            -- An X-Ray's text says which chapter it is in, and a model may name one in our words
            if action.cache_as_xray or action.id == "section_xray" then
                answer = require("koassistant.request.chapter_marks").without(answer,
                    require("koassistant.request.context_extractor").contents(ui))
            end
            -- For X-Ray: parse structured JSON response and prepare display/cache versions
            -- display_answer = rendered markdown for chat history (human-readable)
            -- cache_answer = raw response for cache storage (JSON for structured browsing)
            local display_answer = answer
            local cache_answer = answer
            local xray_unusable  -- round 28 (#90): reason text when the response must not become the artifact
            if action.cache_as_xray then
                local XrayParser = require("koassistant.xray.xray_parser")
                local RP = require("koassistant.api.response_parser")
                local incomplete = RP.isIncomplete(answer)
                -- An update entry by entry (B1004) has an answer of its own shape
                local step = using_cache and message_data._xray_step or nil
                local parsed, parse_err
                if step then
                    parsed, parse_err = XrayParser.parseUpdate(answer)
                    -- Nothing readable, or nothing for the entries though the new
                    -- text names some: asked for once more, the same request. The
                    -- second answer stands ("nothing new" is one).
                    if not incomplete and not message_data._xray_asked_again
                            and require("koassistant.xray.xray_update").askAgain(step, parsed) then
                        message_data._xray_asked_again = true
                        message_data._usage_before = require("koassistant.tools.book_tool_runner").mergeUsage(
                            nil, message_data._usage)
                        logger.info("KOAssistant: X-Ray update sent once more, the answer",
                            parsed and "brought nothing for the entries" or "could not be read")
                        if not (message_data._background_request or message_data._ladder_build
                                or runIsAway(temp_config)) then
                            UIManager:show(require("ui/widget/notification"):new{
                                text = _("The answer was incomplete. Asking once more..."),
                                timeout = 3,
                            })
                        end
                        message_data._xray_resend()
                        return
                    end
                else
                    parsed, parse_err = XrayParser.parse(answer)
                    if parsed and not using_cache then XrayParser.settleLists(parsed) end
                end
                -- B271: an X-Ray that keeps no status block can have nothing to
                -- report from a slice. Its update then answers an empty object,
                -- which is an empty delta ("nothing new up to here"), never junk:
                -- the X-Ray is saved unchanged at the new position.
                if not parsed and using_cache and message_data._xray_status_applied == "off"
                        and XrayParser.isEmptyObject(answer) then
                    parsed = {}
                    logger.dbg("KOAssistant: X-Ray update answered an empty object: nothing new in this slice")
                end
                -- B353/B378: a create the model built nothing from (it declined,
                -- or answered no entries; at a book's start, front matter) marks
                -- the config, and a checkpoint step skips the step on it. Never
                -- an update, nor a cut-off answer (a longer slice cuts off too)
                if not using_cache and not incomplete and parsed
                        and not XrayParser.hasEntityContent(parsed) then
                    temp_config._xray_nothing_built = true
                end
                if parsed and parsed.error then
                    -- The model made nothing of the text: said in our words, skip caching
                    display_answer = require("koassistant.xray.xray_rows").refusedWords(parsed.error,
                        ui, using_cache)
                    temp_config._refused_words = display_answer
                    cache_answer = nil  -- Signal to skip caching below
                    logger.warn("KOAssistant: X-Ray returned error response, skipping cache:",
                        #tostring(parsed.error), "bytes")
                elseif parsed and not using_cache and not XrayParser.hasEntityContent(parsed) then
                    -- Round 28 (#90 field report): a CREATE that parsed but holds no
                    -- entity categories (e.g. a lone current_state — seen from
                    -- flash-lite) must not become the artifact: nothing is browsable,
                    -- and on a rebuild it would replace a real X-Ray with dead
                    -- weight. Updates are exempt — a small delta touching only
                    -- current_state is legitimate.
                    xray_unusable = require("koassistant.xray.xray_rows").notAnXray(parsed)
                    cache_answer = nil
                    logger.dbg("KOAssistant: X-Ray create had no entity categories, skipping cache")
                elseif parsed then
                    -- Carry ledger (item 49): the model never authors the ledger
                    parsed[XrayParser.DORMANT_KEY] = nil
                    -- Round 28 (#90): background is code-owned end-to-end. A model
                    -- that has seen the mechanical background lines in a prompt can
                    -- echo them back (mangled, self-labeled) and a rewrite carrying
                    -- a background field would replace the stored one — drop them
                    -- from every fresh response before any merge
                    XrayParser.dropModelBackground(parsed)
                    -- A new X-Ray's entries get what their updates need (B1004)
                    -- before the check below: at Light depth an entry may hold
                    -- its opening sentence alone
                    if not using_cache and message_data._xray_by_entry and not XrayParser.isAcademic(parsed) then
                        require("koassistant.xray.xray_update").begin(parsed,
                            math.floor((tonumber(message_data.progress_decimal) or 0) * 100 + 0.5))
                    end
                    -- 2026-08-15 (A0): drop foreign-schema/no-content entries
                    -- before they can become (or merge into) the artifact —
                    -- weak local models emitted entries with no description
                    -- that polluted the installed X-Ray verbatim
                    -- (an update entry by entry checks its new entries itself)
                    if not step then XrayParser.sanitizeEntries(parsed) end
                    -- B271: an X-Ray that keeps no status block never gains one
                    -- from an answer that sent it anyway (nothing would update
                    -- it afterwards, and it would read as current)
                    if message_data._xray_status_applied == "off" then
                        parsed.current_state, parsed.current_position, parsed.conclusion = nil, nil, nil
                    elseif using_cache and not message_data._xray_at_end then
                        -- B765: a Conclusion is written by the request that
                        -- reaches the end of the work, and by no update before
                        -- it (it would hide every later status behind it)
                        parsed.conclusion = nil
                    end
                    -- Merge partial update into existing data when available
                    if using_cache and message_data._parsed_old_xray then
                        -- To debug X-Ray merge: uncomment koassistant_debug_utils.dumpXrayMerge() below
                        -- the reader's never-merge pairs, and the update's own
                        -- rule for a name that is only somebody's alias (B732)
                        local merge_opts = cache_file
                            and require("koassistant.artifacts.action_cache").updateMergeOptions(cache_file)
                        if step then
                            local XrayUpdate = require("koassistant.xray.xray_update")
                            local notes
                            parsed, notes = XrayUpdate.merge(step, parsed, merge_opts or nil)
                            logger.dbg("KOAssistant: X-Ray update merged entry by entry:", XrayUpdate.countNotes(notes))
                        else
                            parsed = XrayParser.merge(message_data._parsed_old_xray, parsed, merge_opts or nil)
                            logger.dbg("KOAssistant: Merged incremental X-Ray update into existing data")
                        end
                        -- An entry the reader renamed keeps their name for it
                        -- when the update calls it by another (B579)
                        XrayParser.keepRenames(parsed, merge_opts and merge_opts.records)
                        -- Wake-pass (carry layer 2): entities arriving in this
                        -- slice promote their carried history, but for a pair
                        -- the reader keeps apart (B580)
                        local woken = XrayParser.wakeDormant(parsed, merge_opts or nil)
                        if #woken > 0 then
                            logger.dbg("KOAssistant: X-Ray update woke", #woken, "dormant entit(y/ies)")
                        end
                    elseif not (config.features and (config.features._section_scope
                            or config.features._section_xray)) then
                        -- Carry layer 3(i): a fresh (or rebuilt) main X-Ray seeds
                        -- its dormant ledger from the nearest X-Rayed predecessor
                        -- in the book's group — locally, zero tokens, visible
                        -- content untouched — then the wake-pass promotes any
                        -- skip-volume entities already present. Runs for
                        -- background and ladder creates too (the seed never
                        -- interrupts).
                        -- Round 25: FIRST carry the outgoing X-Ray's own ledger
                        -- across. Re-seeding alone silently lost carried history
                        -- whenever the predecessor walk came back empty (its
                        -- X-Ray deleted, its text-extraction consent revoked) —
                        -- a rebuild must never cost knowledge the book already
                        -- held. populateDormant unions by name, so the seed
                        -- below refreshes these rather than duplicating them.
                        local prev_live = require("koassistant.artifacts.action_cache").getXrayCache(cache_file)
                        local prev_parsed = prev_live and prev_live.result
                            and XrayParser.isJSON(prev_live.result)
                            and XrayParser.parse(prev_live.result) or nil
                        -- B533: an entry the reader renamed keeps the reader's
                        -- name. Before anything carried meets the entries: the
                        -- pairs the reader keeps apart hold that name (B580)
                        local reader_file = require("koassistant.artifacts.action_cache").getUserAliases(cache_file)
                        local renamed = XrayParser.keepRenames(parsed, reader_file, prev_parsed)
                        if renamed > 0 then
                            logger.dbg("KOAssistant: X-Ray create kept", renamed, "renamed entit(y/ies)")
                        end
                        if prev_parsed then
                            local prev_ledger = prev_parsed and not prev_parsed.error
                                and prev_parsed[XrayParser.DORMANT_KEY]
                            if type(prev_ledger) == "table" and #prev_ledger > 0 then
                                parsed[XrayParser.DORMANT_KEY] = prev_ledger
                                logger.dbg("KOAssistant: X-Ray rebuild carried",
                                    #prev_ledger, "dormant entit(y/ies) from the outgoing version")
                            end
                            -- Round 26: the ledger alone was half the promise —
                            -- background already folded onto LIVE entities died
                            -- with the replaced artifact. Re-stub those carriers
                            -- so the wake-pass below restores them onto the
                            -- fresh read (device-confirmed loss).
                            if prev_parsed and not prev_parsed.error then
                                local carried = require("koassistant.xray.xray_merge")
                                    .carryActiveBackground(prev_parsed, parsed)
                                if carried > 0 then
                                    logger.dbg("KOAssistant: X-Ray rebuild carried background of",
                                        carried, "entit(y/ies) from the outgoing version")
                                end
                            end
                        end
                        local seeded, seed_src = require("koassistant.xray.xray_merge").seedDormant(
                            cache_file, parsed, config.features,
                            temp_config and temp_config.provider, ui)
                        if seeded > 0 then
                            logger.dbg("KOAssistant: X-Ray create seeded", seeded,
                                "dormant entit(y/ies) from", seed_src)
                        end
                        local woken = XrayParser.wakeDormant(parsed, {
                            never_pairs = require("koassistant.artifacts.action_cache").neverMergePairsFrom(reader_file) })
                        if #woken > 0 then
                            logger.dbg("KOAssistant: X-Ray create woke", #woken, "dormant entit(y/ies)")
                        end
                        -- B400: an entry the reader added by hand from the
                        -- carried list stays an entry across a rebuild
                        local kept = XrayParser.keepPromoted(parsed,
                            require("koassistant.artifacts.action_cache").getPromotedStubs(cache_file))
                        if kept > 0 then
                            logger.dbg("KOAssistant: X-Ray create kept", kept, "hand-added entit(y/ies)")
                        end
                    end
                    -- B765: the Conclusion takes the place of the status it
                    -- follows. An answer that sent none keeps what there is
                    if message_data._xray_at_end and type(parsed.conclusion) == "table" then
                        parsed.current_state, parsed.current_position = nil, nil
                    end
                    -- Round 28 (#90): reconcile mechanical background against the
                    -- book's group — backfill file identities onto legacy labeled
                    -- lines, drop self-lines, dedupe per source book, order by
                    -- series position. Heals existing artifacts on their next write.
                    if cache_file then
                        pcall(function()
                            require("koassistant.xray.xray_merge").reconcileBackground(
                                parsed, cache_file, ui)
                        end)
                    end
                    if not using_cache and not XrayParser.hasEntityContent(parsed) then
                        -- Post-sanitize re-check (2026-08-15, A0): a create whose
                        -- entries were ALL dropped as malformed must not become an
                        -- empty artifact — same verdict as the round-28 no-entity
                        -- gate above (updates stay exempt: a small delta may
                        -- legitimately touch only singletons). Raw text stays on
                        -- display so the user can see what the model produced.
                        xray_unusable = require("koassistant.xray.xray_rows").notAnXray(parsed)
                        cache_answer = nil
                        logger.warn("KOAssistant: X-Ray create had only malformed entries after sanitize, skipping cache")
                    else
                        local book_meta = message_data.book_metadata or {}
                        local display_progress = message_data.reading_progress or ""
                        if config.features and config.features._full_document_xray then
                            display_progress = "Complete"
                        end
                        -- Round 28 (#90 crash.log): a render crash must cost the
                        -- markdown view only — never the merged artifact or the app
                        local render_ok, rendered = pcall(XrayParser.renderToMarkdown,
                            parsed,
                            book_meta.title or "",
                            display_progress
                        )
                        if render_ok then
                            display_answer = rendered
                        else
                            logger.warn("KOAssistant: X-Ray render failed, showing raw response:", rendered)
                        end
                        -- Pretty-print cached JSON so future updates receive readable structured data
                        local json_mod = require("json")
                        cache_answer = json_mod.encode(parsed, { pretty = true, indent = true })
                        logger.dbg("KOAssistant: X-Ray JSON parsed successfully, rendered to markdown for display")
                    end
                else
                    -- An answer no repair can read never becomes the X-Ray. Over an
                    -- existing one it would replace it with junk (round 28, #90).
                    -- As a first build it was saved as it came and opened as a
                    -- window of raw text under the X-Ray's title, and every later
                    -- update had to build on that (B966): now it is shown with
                    -- "X-Ray not saved" and its Try again, like the other answers
                    -- that cannot become one.
                    xray_unusable = require("koassistant.xray.xray_rows").notAnXray(nil)
                    cache_answer = nil
                    -- Dump the offending response. Two rungs of a real
                    -- ladder failed here on 2026-08-18 and the cause was
                    -- unrecoverable afterwards: the run log keeps only a
                    -- few KB of the response, so "not valid JSON" was the
                    -- whole evidence. A parse failure is rare, so the
                    -- bytes cost nothing in normal operation.
                    logger.warn("KOAssistant: X-Ray response is not valid JSON - nothing saved (an existing X-Ray stays)")
                    logger.dbg("KOAssistant: X-Ray parse rejected because:",
                        tostring(parse_err))
                    logger.dbg("KOAssistant: unparseable X-Ray response, length",
                        type(answer) == "string" and #answer or "n/a",
                        "head:", type(answer) == "string" and answer:sub(1, 1200) or "n/a")
                    logger.dbg("KOAssistant: unparseable X-Ray response, tail:",
                        type(answer) == "string" and answer:sub(-1200) or "n/a")
                end
                -- B362: a cut-off answer is never saved (is_truncated below blocks
                -- every write), but the parser's repair reads it as whole: name the
                -- cut, keep its notice under the rendered part, save nothing
                if incomplete then
                    xray_unusable = RP.cutReason(answer)
                    display_answer = RP.withNoticeOf(display_answer, answer)
                    cache_answer = nil
                end
                -- B361: nothing from this answer becomes the X-Ray (the model's
                -- error answer, no entries, unreadable over an existing one,
                -- cut off); an attended run shows the answer, never the X-Ray
                -- on disk. The mark carries the reason when there is one.
                if cache_answer == nil then
                    temp_config._not_saved = xray_unusable or true
                end
            elseif config.features and config.features._section_xray then
                -- A section's X-Ray is run as a copy of the action that no longer
                -- says it is an X-Ray (main.lua: _generateSectionXray) and is kept
                -- as it came. An answer that is none would stand as the section's
                -- X-Ray, over the one it had
                local RP = require("koassistant.api.response_parser")
                local XrayRows = require("koassistant.xray.xray_rows")
                local parsed = require("koassistant.xray.xray_parser").parse(answer)
                if parsed and parsed.error then
                    display_answer = XrayRows.refusedWords(parsed.error, ui)
                    temp_config._refused_words = display_answer
                    temp_config._not_saved = true
                else
                    xray_unusable = RP.isIncomplete(answer) and RP.cutReason(answer) or XrayRows.notAnXray(parsed)
                    temp_config._not_saved = xray_unusable
                end
                if temp_config._not_saved then
                    cache_answer = nil
                    logger.warn("KOAssistant: a section's X-Ray was not saved, the answer is none")
                end
            end

            -- If user typed additional input, add it as a visible message before the response
            if has_additional_input then
                history:addUserMessage(additional_input, false)
            end
            if temp_config._machine_answer then
                -- no model wrote it: the translator's name where a model's stands
                local MachineTranslate = require("koassistant.request.machine_translate")
                history:addAssistantMessage(display_answer, MachineTranslate.LABEL, nil,
                    MachineTranslate.debugInfo(temp_config._machine_answer), nil)
            else
                history:addAssistantMessage(display_answer, ConfigHelper:getModelInfo(temp_config), reasoning, ConfigHelper:buildDebugInfo(temp_config), web_search_used)
            end

            -- Determine if book text was provided (for cache metadata tracking)
            -- Includes incremental text for update scenarios
            local ResponseParser = require("koassistant.api.response_parser")
            -- Both markers count: a provider-interrupted answer is as incomplete
            -- as a token-truncated one and must not be cached as whole.
            local is_truncated = ResponseParser.isIncomplete(answer)
            -- B362: a cut-off answer is never saved, for any action (every write
            -- below checks is_truncated): completions that open the saved copy
            -- show this answer instead of the older one on disk
            if is_truncated and not temp_config._not_saved then
                temp_config._not_saved = true
            end
            local book_text_was_provided = message_data._tool_task ~= nil
                or (message_data.book_text and message_data.book_text ~= "")
                or (message_data.full_document and message_data.full_document ~= "")
                or (message_data.incremental_book_text and message_data.incremental_book_text ~= "")
                or false
            -- Sticky-true: if previous cache used text, keep it true even if this update didn't
            if using_cache and message_data.cached_used_book_text == true then
                book_text_was_provided = true
            end
            -- An artifact inherits the stamps of the artifacts it read (B395 slice 5)
            if message_data._inherited_stamps and message_data._inherited_stamps.book_text then
                book_text_was_provided = true
            end

            -- Pre-format unavailable data for cache metadata (artifact viewers use this)
            local unavailable_text
            if message_data._unavailable_data and #message_data._unavailable_data > 0 then
                unavailable_text = table.concat(message_data._unavailable_data, ", ")
            end

            -- Background completion guard (compare-and-write, xray_background_plan.md §4):
            -- re-load BOTH cache keys from disk and verify the entry this run started from
            -- is still there with the same progress. Deleted mid-flight → discard (never
            -- resurrect — delete paths clear different key sets). Progress moved → a manual
            -- update won the race; theirs is newer → discard. Disk-vs-disk compare with an
            -- epsilon — never against in-memory floats.
            local background_discard = false
            -- Ladder rungs never write the live cache, so the live-cache guards below
            -- don't apply — a manual run racing a rung is fine (promotion re-checks
            -- disk truth, and pickPromotableRung only ever moves the live entry
            -- FORWARD past whatever won the race).
            if message_data._ladder_build then --luacheck: ignore 542
                -- no guard: the rung write below is additive
            elseif message_data._background_request and using_cache then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local started_from = tonumber(message_data.cached_progress_decimal)
                local function still_current(e)
                    return e and e.result and tonumber(e.progress_decimal) and started_from
                        and math.abs(tonumber(e.progress_decimal) - started_from) < 1e-6
                end
                if not (still_current(ActionCache.get(cache_file, original_action_id))
                        and still_current(ActionCache.getXrayCache(cache_file))) then
                    background_discard = true
                    -- Let the fire callback classify this as a skip, not a success
                    require("koassistant.xray.xray_auto").markDiscarded()
                    logger.info("KOAssistant: background X-Ray update DISCARDED - cache changed mid-flight")
                end
            elseif message_data._background_create then
                -- Create-mode guard (started from nothing): if any X-Ray appeared
                -- mid-flight, a manual run won the race — theirs is newer; discard
                local ActionCache = require("koassistant.artifacts.action_cache")
                local e1 = ActionCache.get(cache_file, original_action_id)
                local e2 = ActionCache.getXrayCache(cache_file)
                if (e1 and e1.result) or (e2 and e2.result) then
                    background_discard = true
                    require("koassistant.xray.xray_auto").markDiscarded()
                    logger.info("KOAssistant: background X-Ray create DISCARDED - an X-Ray appeared mid-flight")
                end
            end

            -- Timeline slice 1 (xray_ecosystem_plan.md item 37): coverage spans +
            -- provenance for X-Ray-lineage writes, computed ONCE and stamped into
            -- both cache keys and rung writes below. Spans record what the content
            -- honestly covers: fresh prefix builds claim [1→page]; updates claim
            -- base spans ∪ [base end+1→page] (a base with holes keeps its holes).
            -- Whole-book one-shots stay flag-based (full_document — page totals
            -- drift on reflow); intro rungs claim nothing (premise-only).
            local xray_spans, xray_producer, xray_base_ts, xray_fold_ts
            if action.cache_as_xray then
                local WriteBack = require("koassistant.xray.artifact_writeback")
                xray_producer = message_data._ladder_build and "ladder"
                    or ((message_data._background_request or message_data._background_create) and "auto")
                    or "manual"
                xray_base_ts = using_cache and message_data.cached_timestamp or nil
                -- Slice 2 (item 37(c)): a MANUAL incremental point joins the
                -- timeline as a KEPT grid point (auto fills stay
                -- overwrite+ring — item 9: fills are prunable). One timestamp
                -- shared by the live write and the rung push below gives them
                -- the identity the shared archive rule matches on.
                if xray_producer == "manual"
                    and not (config.features and (config.features._full_document_xray
                        or config.features._section_scope or config.features._section_xray))
                    and source_mode ~= "ai_knowledge" then
                    xray_fold_ts = os.time()
                end
                local end_page = tonumber(message_data.progress_page)
                if not message_data._ladder_intro
                    and not (config.features and config.features._full_document_xray)
                    -- Whole-book claims (incl. update-to-100 and the terminal
                    -- ladder rung) stay FLAG-based per decision 37(b): a
                    -- stamped page total would go stale on reflow, while
                    -- progress 1.0 derives correctly at read time
                    and (tonumber(message_data.progress_decimal) or 0) < 1
                    and end_page and end_page > 0 then
                    local base_spans = using_cache and message_data.cached_coverage_spans or nil
                    local from_page = 1
                    local norm = WriteBack.parseSpans(base_spans)
                    if norm[#norm] then from_page = norm[#norm].to + 1 end
                    if from_page <= end_page then
                        xray_spans = WriteBack.unionSpans(base_spans, from_page .. "-" .. end_page)
                    else
                        xray_spans = WriteBack.formatSpans(base_spans)
                    end
                end
            end

            -- Save to response cache if enabled (for incremental updates)
            -- Skip caching if response was truncated or was an error response (cache_answer set to nil)
            -- For progress actions: require progress_decimal (extraction must succeed)
            -- For non-progress actions (book_info, etc.): save with default 1.0 even without extraction
            if cache_enabled and original_action_id and not background_discard
                    and not message_data._ladder_build
                    and (message_data.progress_decimal or not (prompt and prompt.use_reading_progress))
                    and not is_truncated and cache_answer then
                local ActionCache = require("koassistant.artifacts.action_cache")
                -- Track highlights for response cache (e.g., Recap uses highlights)
                local highlights_were_provided = (message_data.highlights and message_data.highlights ~= "")
                if using_cache and message_data.cached_used_highlights == true then
                    highlights_were_provided = true
                end
                if message_data._inherited_stamps and message_data._inherited_stamps.highlights then
                    highlights_were_provided = true
                end
                -- The reader's notes (B617): the annotations section carries them
                -- unless it was degraded to a highlights-only copy (notes refused,
                -- highlights allowed), which is highlights. No write stamped
                -- used_annotations, so a result built with notes read as built
                -- with highlights alone and a chat about it never asked for notes.
                local annotations_sent = type(message_data.annotations) == "string" and message_data.annotations ~= ""
                local annotations_were_provided = annotations_sent and message_data._annotations_degraded ~= true
                -- either form holds the highlighted passages themselves
                if annotations_sent then highlights_were_provided = true end
                if using_cache and message_data.cached_used_annotations == true
                        and message_data.cached_used_highlights ~= nil then
                    annotations_were_provided = true
                end
                if message_data._inherited_stamps and message_data._inherited_stamps.annotations then
                    annotations_were_provided = true
                end
                -- Position-irrelevant actions (no use_reading_progress) store 1.0
                -- so the popup correctly shows "Redo" instead of misleading "Update to X%"
                local save_progress = prompt and prompt.use_reading_progress
                    and (tonumber(message_data.progress_decimal) or 0)
                    or 1.0
                local save_success = ActionCache.set(
                    cache_file,
                    original_action_id,
                    cache_answer,
                    save_progress,
                    { model = ConfigHelper:getModelInfo(temp_config), used_book_text = book_text_was_provided, provider = temp_config.provider,
                      used_highlights = highlights_were_provided,
                      -- stamped beside a stated used_highlights only: alone, an old
                      -- entry's used_annotations means highlights (Gates.stampedKinds)
                      used_annotations = annotations_were_provided or nil,
                      -- the notebook, stamped since B395 slice 5
                      used_notebook = (message_data.notebook_content ~= nil and message_data.notebook_content ~= "") or nil,
                      used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                      tokens_in = message_data._usage and message_data._usage.input_tokens or nil,
                      tokens_out = message_data._usage and message_data._usage.output_tokens or nil,
                      tokens_reasoning = message_data._usage and message_data._usage.reasoning_tokens or nil,
                      web_search_used = web_search_flag,
                      used_research_mode = research_mode_active or nil,
                      updated_by_auto = message_data._background_request or nil,
                      previous_progress_decimal = message_data.cached_progress_decimal,
                      flow_visible_pages = message_data.flow_visible_pages,
                      progress_page = message_data.progress_page,
                      progress_xpointer = message_data.progress_xpointer,
                      full_document = config.features and config.features._full_document_xray or nil,
                      source_mode = source_mode,
                      coverage_spans = xray_spans,
                      producer = xray_producer,
                      base_timestamp = xray_base_ts,
                      timestamp = xray_fold_ts,
                      -- The category selection is a LINEAGE stamp, and this
                      -- generic entry is the one the incremental-update branch
                      -- reads back (ActionCache.get(cache_file, prompt.id)).
                      -- Without it here a narrowed X-Ray kept its narrowing for
                      -- exactly one write: the next attended update found no
                      -- stamp, skipped the restriction clause, and the generic
                      -- guidelines re-invited every dropped category. The X-Ray
                      -- twin, promotions and ring restores already carry it.
                      xray_categories = message_data._xray_categories_applied,
                      xray_depth = message_data._xray_depth_applied,
                      xray_status = message_data._xray_status_applied,
                      unavailable_data_text = unavailable_text }
                )
                if save_success then
                    temp_config._result_saved = true
                    logger.dbg("KOAssistant: Saved response to cache for", original_action_id, "at", save_progress, "used_book_text=", book_text_was_provided, "used_highlights=", highlights_were_provided)
                end
            elseif is_truncated and cache_enabled then
                logger.warn("KOAssistant: Skipping cache for", original_action_id, "- response was truncated")
            end

            -- Save to document caches if action has cache_as_* flags (for reuse by other actions)
            -- Always cache regardless of text extraction — tracks used_book_text for dynamic permission gating
            if not is_truncated and cache_file and not background_discard then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local progress = tonumber(message_data.progress_decimal) or 0
                local model_name = ConfigHelper:getModelInfo(temp_config)

                if action.cache_as_xray and message_data._ladder_build then
                    -- Ladder rung (§6 slice 1): the rung goes to the ladder sidecar, never
                    -- the live cache — the live X-Ray keeps tracking the reader while the
                    -- chain runs ahead; promotion swaps rungs in locally later. Same
                    -- sticky-true permission reconciliation as the live write below.
                    -- DEFERRED REBUILD SWAP (2026-08-14, the absolute round-25 rule):
                    -- a rebuild chain touches nothing until THIS moment — its first
                    -- successful write, the introduction when it has one (B361: a
                    -- rebuild is a create). Archive the outgoing live (even a promoted
                    -- rung: the old ladder dies in the same breath, so this is the only
                    -- copy kept), clear the live cache and the OLD ladder, then store
                    -- the new rung below. A chain cancelled or failed before this point
                    -- leaves the book exactly as it was.
                    local xa_build = require("koassistant.xray.xray_auto").ladderBuild()
                    if xa_build and xa_build.rebuild and not xa_build.rebuild_swapped
                        and cache_answer then
                        local prev_live = ActionCache.getXrayCache(cache_file)
                        if prev_live and prev_live.result then
                            ActionCache.pushXrayCheckpoint(cache_file, prev_live,
                                ActionCache.checkpointLimitFromFeatures(config.features))
                        end
                        ActionCache.clearXrayCache(cache_file)
                        ActionCache.clear(cache_file, "xray")
                        ActionCache.clearXrayLadder(cache_file)
                        xa_build.rebuild_swapped = true
                        logger.info("KOAssistant: rebuild swap - outgoing X-Ray archived, old checkpoints cleared")
                    end
                    local rung_used_highlights = (message_data.highlights and message_data.highlights ~= "")
                    if using_cache and (message_data.cached_used_highlights == true
                        or (message_data.cached_used_highlights == nil and message_data.cached_used_annotations == true)) then
                        rung_used_highlights = true
                    end
                    -- Intro step (round 20): saved at progress 0 — the version is
                    -- premise-only and must be promotable at ANY position; storing
                    -- the extraction target would spoiler-gate it AND collide with
                    -- rung 1 in the ladder's tolerance dedup
                    local rung_ok = cache_answer and ActionCache.pushXrayLadderRung(cache_file, {
                        result = cache_answer,
                        progress_decimal = message_data._ladder_intro and 0 or progress,
                        progress_page = message_data._ladder_intro and 0 or message_data.progress_page,
                        progress_xpointer = (not message_data._ladder_intro) and message_data.progress_xpointer or nil,
                        timestamp = os.time(),
                        model = model_name,
                        used_highlights = rung_used_highlights,
                        used_book_text = book_text_was_provided, provider = temp_config.provider,
                        flow_visible_pages = message_data.flow_visible_pages,
                        source_mode = source_mode,
                        chapter_label = message_data._ladder_chapter_label,
                        intro = message_data._ladder_intro or nil,
                        coverage_spans = xray_spans,
                        producer = xray_producer,
                        base_timestamp = xray_base_ts,
                        xray_categories = message_data._xray_categories_applied,
                      xray_depth = message_data._xray_depth_applied,
                      xray_status = message_data._xray_status_applied,
                    })
                    if rung_ok then
                        logger.dbg("KOAssistant: ladder rung saved at", progress)
                    elseif cache_answer then
                        -- A built rung that did not land on disk: paid work lost.
                        -- (No answer to save = a rejected response, logged where
                        -- it was rejected: an error answer, no entries.)
                        logger.warn("KOAssistant: ladder rung SAVE FAILED at", progress)
                    end
                elseif action.cache_as_xray then
                    -- Track what data was used when building this cache
                    -- Reading the cache will only require permissions for data that was actually used
                    local used_highlights = (message_data.highlights and message_data.highlights ~= "")
                    -- Sticky-true: if previous cache used highlights, keep it true even if this update didn't
                    -- Legacy compat: old caches used used_annotations to mean highlights
                    if using_cache and (message_data.cached_used_highlights == true
                        or (message_data.cached_used_highlights == nil and message_data.cached_used_annotations == true)) then
                        used_highlights = true
                    end
                    local xray_metadata = {
                        model = model_name,
                        used_highlights = used_highlights,
                        used_book_text = book_text_was_provided, provider = temp_config.provider,
                        used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                        tokens_in = message_data._usage and message_data._usage.input_tokens or nil,
                        tokens_out = message_data._usage and message_data._usage.output_tokens or nil,
                        tokens_reasoning = message_data._usage and message_data._usage.reasoning_tokens or nil,
                        web_search_used = web_search_flag,
                        used_research_mode = research_mode_active or nil,
                        updated_by_auto = message_data._background_request or nil,
                        previous_progress_decimal = message_data.cached_progress_decimal,
                        flow_visible_pages = message_data.flow_visible_pages,
                        progress_page = message_data.progress_page,
                        progress_xpointer = message_data.progress_xpointer,
                        full_document = config.features and config.features._full_document_xray or nil,
                        coverage_spans = xray_spans,
                        producer = xray_producer,
                        base_timestamp = xray_base_ts,
                        timestamp = xray_fold_ts,
                        unavailable_data_text = unavailable_text,
                        xray_categories = message_data._xray_categories_applied,
                      xray_depth = message_data._xray_depth_applied,
                      xray_status = message_data._xray_status_applied,
                    }
                    -- Archive the pre-overwrite snapshot (ring of 5; incremental updates
                    -- AND redos/regenerations, manual AND background — xray_ecosystem_plan.md
                    -- §5 decision 2). Read disk truth rather than message_data.cached_*:
                    -- it carries the full permission metadata and archives whatever entry
                    -- is actually being overwritten (a racing write may be newer than the
                    -- one this run started from). SKIP when the outgoing entry is a ladder
                    -- rung (shared archive rule, slice 2): a promoted rung getting
                    -- ring-archived on the next update would dup it and evict real history.
                    -- Deferred rebuild (round 25): this IS the rebuild's
                    -- destructive moment. The outgoing version is archived even
                    -- when it is a promoted rung — the rebuild deletes the old
                    -- lineage's ladder right below, so the rung would otherwise
                    -- be the copy nothing kept.
                    local rebuilding = config.features and config.features._xray_rebuild
                    local prev_xray = ActionCache.getXrayCache(cache_file)
                    -- The AI merges this X-Ray holds stay on record across an
                    -- update or a rebuild (their lines and carried rows are
                    -- carried forward): the series chain skips done merges by
                    -- it, and it keeps them when the groups change (B536)
                    if prev_xray and xray_metadata.merged_from == nil then
                        xray_metadata.merged_from = prev_xray.merged_from
                        xray_metadata.merged_from_books = prev_xray.merged_from_books
                    end
                    -- cache_answer guard (round 28): a skipped write must not
                    -- ring-archive the survivor it is leaving in place
                    if cache_answer and prev_xray and prev_xray.result and prev_xray.result ~= cache_answer
                        and (rebuilding or not ActionCache.isXrayLadderRung(cache_file, prev_xray)) then
                        ActionCache.pushXrayCheckpoint(cache_file, prev_xray,
                            ActionCache.checkpointLimitFromFeatures(config.features))
                    end
                    local xray_success = ActionCache.setXrayCache(cache_file, cache_answer, progress, xray_metadata)
                    if xray_success then
                        temp_config._result_saved = true
                        -- Post-update dedup ask (round 18): ATTENDED X-Ray
                        -- writes offer a duplicate review when the scan finds
                        -- pairs never offered before (background/ladder runs
                        -- stay silent — xray_producer gates them out)
                        -- (nor a run the reader sent to the background, B930:
                        -- no window opens in the middle of reading)
                        if xray_producer == "manual" and plugin and plugin.maybeOfferDedupAsk
                                and not runIsAway(temp_config) then
                            local ask_file = cache_file
                            UIManager:scheduleIn(1, function()
                                plugin:maybeOfferDedupAsk(ask_file)
                            end)
                        end
                        -- Old-lineage rungs die WITH the successful write, never
                        -- before it (must precede this run's own rung push)
                        if rebuilding then
                            ActionCache.clearXrayLadder(cache_file)
                            logger.info("KOAssistant: rebuild committed - old X-Ray archived, old ladder cleared")
                        end
                        logger.dbg("KOAssistant: Saved X-Ray to reusable cache at", progress, "used_highlights=", used_highlights, "used_book_text=", book_text_was_provided)
                        -- Slice 2 (item 37(c)): fold the manual point into the
                        -- ladder — it is now a timeline point kept like any
                        -- checkpoint, not just live until the ring prunes its
                        -- archive. Non-JSON results stay out (rungs feed delta
                        -- merges); the shared timestamp makes isXrayLadderRung
                        -- recognize live == this rung on the next overwrite.
                        if xray_fold_ts and progress > 0
                            and require("koassistant.xray.xray_parser").isJSON(cache_answer) then
                            ActionCache.pushXrayLadderRung(cache_file, {
                                result = cache_answer,
                                progress_decimal = progress,
                                progress_page = message_data.progress_page,
                                progress_xpointer = message_data.progress_xpointer,
                                timestamp = xray_fold_ts,
                                model = model_name,
                                used_highlights = used_highlights,
                                used_book_text = book_text_was_provided, provider = temp_config.provider,
                                flow_visible_pages = message_data.flow_visible_pages,
                                source_mode = source_mode,
                                coverage_spans = xray_spans,
                                producer = xray_producer,
                                base_timestamp = xray_base_ts,
                            })
                        end
                        -- Nothing further than this version is left: an older one
                        -- installed by hand no longer holds the X-Ray back (B1078)
                        if xray_producer == "manual" and plugin and plugin._settleXrayInstallHold then
                            plugin:_settleXrayInstallHold(cache_file)
                        end
                        -- Keep the background auto-update pre-filter in sync with the fresh
                        -- cache: a book opted in BEFORE its first X-Ray existed (or whose
                        -- cache just moved via a manual update) would otherwise stay
                        -- stale in memory until reopen (plan §3 "refreshed best-effort
                        -- after popup actions and background completions")
                        if plugin and plugin._refreshXrayAutoState then
                            plugin:_refreshXrayAutoState()
                        end
                    end
                end

                -- Section scope: save to section-specific cache key (any action type)
                -- Transient flag: _section_scope for generic sections, _section_xray for legacy X-Ray path
                local section_scope = config.features and (config.features._section_scope or config.features._section_xray)
                if section_scope and cache_answer then
                    local section_metadata = {
                        model = model_name,
                        used_book_text = book_text_was_provided, provider = temp_config.provider,
                        used_highlights = (message_data.highlights and message_data.highlights ~= "") or false,
                        used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                        tokens_in = message_data._usage and message_data._usage.input_tokens or nil,
                        tokens_out = message_data._usage and message_data._usage.output_tokens or nil,
                        tokens_reasoning = message_data._usage and message_data._usage.reasoning_tokens or nil,
                        web_search_used = web_search_flag,
                        full_document = true,
                        source_mode = source_mode,
                        scope_label = section_scope.label,
                        scope_start_page = section_scope.start_page,
                        scope_end_page = section_scope.end_page,
                        scope_start_xpointer = section_scope.start_xpointer,
                        scope_end_xpointer = section_scope.end_xpointer,
                        scope_heading = section_scope.starts_at and section_scope.starts_at.title,
                        scope_next_heading = section_scope.ends_at and section_scope.ends_at.title,
                        scope_page_summary = section_scope.page_summary,
                        -- Timeline slice 1: a section point covers exactly its scope
                        coverage_spans = (section_scope.start_page and section_scope.end_page)
                            and (section_scope.start_page .. "-" .. section_scope.end_page) or nil,
                        producer = "manual",
                        unavailable_data_text = unavailable_text,
                    }
                    local section_success = ActionCache.set(cache_file, section_scope.cache_key, cache_answer, 1.0, section_metadata)
                    if section_success then
                        temp_config._result_saved = true
                        logger.dbg("KOAssistant: Saved section artifact to", section_scope.cache_key)
                        ActionCache.clearReplaced(cache_file, section_scope)
                    end
                end

                if action.cache_as_analyze then
                    local analyze_metadata = {
                        model = model_name,
                        used_book_text = book_text_was_provided, provider = temp_config.provider,
                        used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                        tokens_in = message_data._usage and message_data._usage.input_tokens or nil,
                        tokens_out = message_data._usage and message_data._usage.output_tokens or nil,
                        tokens_reasoning = message_data._usage and message_data._usage.reasoning_tokens or nil,
                        web_search_used = web_search_flag,
                        flow_visible_pages = message_data.flow_visible_pages,
                        unavailable_data_text = unavailable_text,
                    }
                    local analyze_success = ActionCache.setAnalyzeCache(cache_file, answer, 1.0, analyze_metadata)
                    if analyze_success then
                        temp_config._result_saved = true
                        logger.dbg("KOAssistant: Saved document analysis to reusable cache, used_book_text=", book_text_was_provided)
                    end
                end

                if action.cache_as_summary then
                    -- Include language in metadata for cache viewer awareness
                    local summary_metadata = {
                        model = model_name,
                        language = temp_config.features and temp_config.features.translation_language or "English",
                        used_book_text = book_text_was_provided, provider = temp_config.provider,
                        used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                        tokens_in = message_data._usage and message_data._usage.input_tokens or nil,
                        tokens_out = message_data._usage and message_data._usage.output_tokens or nil,
                        tokens_reasoning = message_data._usage and message_data._usage.reasoning_tokens or nil,
                        web_search_used = web_search_flag,
                        flow_visible_pages = message_data.flow_visible_pages,
                        unavailable_data_text = unavailable_text,
                    }
                    local summary_success = ActionCache.setSummaryCache(cache_file, answer, 1.0, summary_metadata)
                    if summary_success then
                        temp_config._result_saved = true
                        logger.dbg("KOAssistant: Saved document summary to reusable cache with language:", summary_metadata.language, "used_book_text=", book_text_was_provided)
                    end
                end
            end

            -- Invalidate file browser row cache so new artifacts appear immediately
            if plugin and plugin._file_dialog_row_cache then
                plugin._file_dialog_row_cache = { file = nil, rows = nil }
            end

            -- Store cache info in history for viewer to display notice
            if using_cache then
                history.used_cache = true
                history.cached_progress = cached_progress_display
                history.cache_action_id = original_action_id
            end

            -- Store book text truncation info in history for viewer to display notice
            if message_data.book_text_truncated then
                history.book_text_truncated = true
                history.book_text_coverage_start = message_data.book_text_coverage_start
                history.book_text_coverage_end = message_data.book_text_coverage_end
            elseif message_data.full_document_truncated then
                history.book_text_truncated = true
                history.book_text_coverage_start = message_data.full_document_coverage_start
                history.book_text_coverage_end = message_data.full_document_coverage_end
            end

            -- Store unavailable data info for viewer to display notice
            -- Shows when action requested data (book text, annotations, notebook) but didn't receive it
            if message_data._unavailable_data and #message_data._unavailable_data > 0 then
                history.unavailable_data = message_data._unavailable_data
            end
            -- The kinds this chat's context carried and the provider that
            -- answered (B395 slice 5): a resume checks them against the book's
            -- values then, and a pin made from the chat carries them as stamps
            history.data_kinds = require("koassistant.ui.data_access").carriedKinds(message_data)
            history.provider = temp_config.provider
            -- A page that was translated is the text around what you tap, though
            -- the request carried it as its selection: it goes on the chat's
            -- record, so a chat saved from it and continued with another
            -- provider asks for it (after a machine translation that is every
            -- continuation: the first provider it reaches is an AI's)
            if temp_config.features and temp_config.features.is_full_page_translate then
                local with_page = {}
                for k, v in pairs(message_data) do with_page[k] = v end
                with_page.page_text = highlightedText
                history.data_kinds = require("koassistant.ui.data_access").carriedKinds(with_page)
            end
            -- a translation no model wrote was answered by the translator (B785)
            if temp_config._machine_answer then
                history.provider = require("koassistant.request.machine_translate").PROVIDER
            end

            -- Carry layer 3(iii): the pre-create fold ask already ran (Step 0)
            -- — an accepted fold now executes against the freshly written
            -- cache; when no ask applied, the one uncovered case (previous
            -- book without an X-Ray) gets its informational gap note.
            -- Background and ladder builds seed silently instead — no dialog
            -- while reading (maintainer decision 2026-08-06); updates never
            -- re-offer
            if action.cache_as_xray and cache_answer and cache_file
                and not is_truncated and not background_discard
                and xray_producer == "manual" and not using_cache
                and not (config.features and (config.features._section_scope
                    or config.features._section_xray))
                and require("koassistant.xray.xray_parser").isJSON(cache_answer) then
                local offer_meta = message_data.book_metadata or {}
                local fold_mode = message_data._fold_after_create
                -- (the note is for a reader at the window: a run in the
                -- background leaves it out, B930)
                local was_asked = message_data._precreate_fold_asked or runIsAway(temp_config)
                UIManager:nextTick(function()
                    local XrayMerge = require("koassistant.xray.xray_merge")
                    if fold_mode then
                        XrayMerge.runPostCreateFold({
                            file = cache_file,
                            title = offer_meta.title,
                            author = offer_meta.author,
                            ui = ui, plugin = plugin, configuration = config,
                            mode = fold_mode,
                        })
                    elseif not was_asked then
                        XrayMerge.maybeNotePredecessorGap({ file = cache_file, ui = ui })
                    end
                end)
            end

            -- Round 28 (#90, field-requested): an unusable X-Ray response on an
            -- ATTENDED run gets a one-tap retry — same action, same scope, full
            -- re-run (extraction is local). The artifact was left untouched
            -- above. Unattended machinery (auto/ladder) keeps its own
            -- transient-retry path and must not pop dialogs mid-read.
            -- A run the reader sent to the background (B930) is told
            -- once, by its task, with the reason and no question.
            if xray_unusable and not (message_data._background_request
                or message_data._background_create or message_data._ladder_build)
                and not runIsAway(temp_config) then
                local ConfirmBox = require("ui/widget/confirmbox")
                -- B362: the same request cuts off again at the same limit. An
                -- update keeps its X-Ray's depth and categories, so only a smaller
                -- step helps it
                local unusable_text
                if not is_truncated then
                    unusable_text = T(_("X-Ray not saved: %1.\n\nNothing was overwritten. Models sometimes return a broken response; trying again usually works."), xray_unusable)
                elseif not answer:find(ResponseParser.TRUNCATION_NOTICE, 1, true) then
                    unusable_text = T(_("X-Ray not saved: %1.\n\nNothing was overwritten. Trying again usually works."), xray_unusable)
                elseif using_cache then
                    unusable_text = T(_("X-Ray not saved: %1.\n\nNothing was overwritten. Updating in checkpoints keeps each answer shorter; a model or plan that allows longer answers helps too."), xray_unusable)
                else
                    unusable_text = T(_("X-Ray not saved: %1.\n\nNothing was overwritten. A lighter depth or fewer categories makes a shorter X-Ray; a model or plan that allows longer answers helps too."), xray_unusable)
                end
                UIManager:nextTick(function()
                    UIManager:show(ConfirmBox:new{
                        text = unusable_text,
                        ok_text = _("Try again"),
                        ok_callback = function()
                            local src = retry_args[4]
                            putWindowState(src and src.features, retry_args.from_window)
                            if retry_args.run_variant and src and src.features then
                                src.features._run_variant = retry_args.run_variant
                            end
                            if retry_args.data_once and src and src.features then
                                src.features._data_once = retry_args.data_once
                            end
                            handlePredefinedPrompt(unpack(retry_args, 1, 9))
                        end,
                        cancel_text = _("Close"),
                    })
                end)
            end

            if on_complete then
                on_complete(history, temp_config)
            end
        else
            -- Treat empty answer as error. When the model returned REASONING but
            -- no answer, say so — the generic message sent issue #98 chasing the
            -- wrong cause for two rounds. The streaming path makes the same
            -- distinction; this branch is its non-streaming twin (no truncation
            -- signal is available here, so it uses the softer of the two).
            if success and (not answer or answer == "") then
                if type(reasoning) == "string" and reasoning ~= "" then
                    err = _("The model produced only reasoning and no answer text. Try again.")
                else
                    err = _("No response received from AI")
                end
            end
            if on_complete then
                on_complete(nil, err or "Unknown error")
            end
        end
    end

    -- Wrap the API call so it can be deferred by the large extraction warning dialog
    local function sendQuery()
        -- Through queryWith, as every send of a chat (never queryChatGPT itself): it
        -- puts on the copy that is sent what the streaming window has to know.
        -- Predefined actions carry _tools_active=false, so shouldUse returns false and
        -- this stays a plain send.
        -- An answer that is saved as a result has no later turn: no cache mark (B728).
        -- A run on a section is one too: its answer is saved under the section's
        -- key, whatever the action's own caching says (the section runner turns
        -- that off on its copy of the action)
        local section_saved = config.features and (config.features._section_scope or config.features._section_xray)
        markOneShot(temp_config, cache_enabled or (type(section_saved) == "table" and section_saved.cache_key ~= nil))
        -- A run that may leave its window (B930): what a sleep stopped while it
        -- was in the background is sent again by this function, a chat's with
        -- the plugin and the reader that are there by then
        local background_offer = require("koassistant.ui.background_tasks").offerOf(temp_config)
        if background_offer and not background_offer.resend then
            background_offer.resend = function()
                if background_offer.now_open then plugin, ui = background_offer.now_open() end
                sendQuery()
            end
        end
        -- Highlights the place rule left out (B917): said once, as the
        -- request goes, never by a run nobody watches
        if (message_data._notes_left_out or 0) > 0 and not message_data._background_request then
            UIManager:show(require("ui/widget/notification"):new{
                text = T(_("Spoiler protection left out later highlights: %1"), message_data._notes_left_out),
                timeout = 3,
            })
            message_data._notes_left_out = nil
        end
        local result = BookToolRunner.queryWith(queryChatGPT, history:getMessages(), temp_config, handleResponse, plugin, ui)

        -- If streaming is in progress, return nil (result comes via callback)
        if isStreamingInProgress(result) then
            return nil
        end

        -- Non-streaming: handleResponse callback was already called by queryChatGPT
        -- Return history and config for backward compatibility with callers that don't use callback
        return history, temp_config
    end
    -- (what an X-Ray update that is asked for once more goes out with)
    message_data._xray_resend = sendQuery

    -- Pre-send check chain: truncation warning → large extraction warning → sendQuery
    -- Each check is blocking — user must Continue or Cancel before proceeding.

    -- Compute extracted chars for large extraction check
    local extracted_chars = 0
    if message_data.book_text then extracted_chars = extracted_chars + #message_data.book_text end
    if message_data.full_document then extracted_chars = extracted_chars + #message_data.full_document end
    -- Item 50 follow-up 2: deltas count everywhere — a manual "update to 100%"
    -- of a big book is as large as a create, and book_text/full_document miss it
    if message_data.incremental_book_text then extracted_chars = extracted_chars + #message_data.incremental_book_text end

    -- Model-aware context pre-check (fail-open): speaks only when the dispatch
    -- model's input window is KNOWN (ModelConstraints._context_windows) and even
    -- the LOW token estimate exceeds it — so it can fire BELOW the char
    -- threshold on small-window models, and stays silent on unknown models.
    -- Rides the same warning dialogs and the same suppress flag.
    local function contextWindowNote(chars)
        -- One model id per request (audit B3): the same resolver the memo key
        -- and the answer budget use, so a nil config.model (first API key save,
        -- a tier pin the provider lacks) still checks the model that is sent.
        -- The per-request config, when there is one, answers ALONE: an action
        -- pinned to another provider carries no model of its own, and falling
        -- back to the global model here would check a foreign provider's id
        -- (re-audit 2026-09-04).
        local src = temp_config or config
        local p = src.provider
        local m = ModelConstraints.dispatchModel({ provider = p, model = src.model,
            features = src.features })
        local exceeded, window = ModelConstraints.checkContextWindow(p, m, chars)
        if not exceeded then return nil end
        return T(_("This likely exceeds the current model's context window (%1: ~%2K tokens). Pick a smaller scope or switch models."),
            m, math.floor(window / 1000))
    end

    -- Step 3: Large sidecar data warning for multi-book actions (always warn, no suppress)
    local sidecar_chars = message_data._total_sidecar_chars or 0
    local function checkSidecarDataAndSend()
        local cw_note = contextWindowNote(sidecar_chars)
        if sidecar_chars > Constants.LARGE_EXTRACTION_THRESHOLD or cw_note then
            local chars_k = math.floor(sidecar_chars / 1000)
            local tokens_low = math.floor(sidecar_chars / 4000)
            local tokens_high = math.floor(sidecar_chars / 2000)
            local book_count = message_data.books_info and #message_data.books_info or 0
            local warning_title = T(_("Large sidecar data: ~%1K characters (~%2K-%3K tokens) across %4 books. Make sure your model's context window can accommodate this.\n\nConsider selecting fewer books or using actions that don't require highlights/annotations."), chars_k, tokens_low, tokens_high, book_count)
            if cw_note then warning_title = warning_title .. "\n\n" .. cw_note end
            local warning_dialog
            warning_dialog = ButtonDialog:new{
                title = warning_title,
                buttons = {
                    {{
                        text = _("Cancel"),
                        callback = function()
                            UIManager:close(warning_dialog)
                        end,
                    }},
                    {{
                        text = _("Continue"),
                        callback = function()
                            UIManager:close(warning_dialog)
                            sendQuery()
                        end,
                    }},
                },
            }
            UIManager:show(warning_dialog)
            return nil
        end

        return sendQuery()
    end

    -- Step 2: Large extraction warning (existing check, now wrapped in function for chaining)
    local function checkLargeExtractionAndSend()
        local cw_note = contextWindowNote(extracted_chars)
        if (extracted_chars > Constants.LARGE_EXTRACTION_THRESHOLD or cw_note)
                and not (config.features and config.features.suppress_large_extraction_warning) then
            local chars_k = math.floor(extracted_chars / 1000)
            local tokens_low = math.floor(extracted_chars / 4000)
            local tokens_high = math.floor(extracted_chars / 2000)
            -- Round 22 (§25(f)): for a one-request X-Ray run on the open
            -- book, the checkpoint escape is a button, not just prose.
            -- Item 50 follow-up 3: incremental UPDATES offer it too — an
            -- extend-from-base ladder covers the same base→goal range in
            -- bounded steps (the round-22 exclusion predates extend
            -- planning). Section-scoped runs stay excluded: a checkpoint
            -- build would silently change their scope.
            local is_incremental = message_data.incremental_book_text ~= nil
            local section_scoped = config.features
                and (config.features._section_scope or config.features._section_xray) or false
            local xray_checkpoint_offer = prompt and prompt.cache_as_xray
                and not section_scoped
                and plugin and plugin._startXrayLadderBuild
                and require("koassistant.xray.xray_auto").buildsCheckpoints(ui and ui.document)
            -- Item 50 follow-up 4: the advice line matches what is actually
            -- being sent — section-scoped runs must not be told to "use
            -- sections", and the checkpoint sentence appears only when the
            -- checkpoint button actually exists (it was showing on non-X-Ray
            -- actions too)
            local warning_title = T(_("Large text extraction: ~%1K characters (~%2K-%3K tokens). Make sure your model's context window can accommodate this."), chars_k, tokens_low, tokens_high)
            local advice
            if is_incremental then
                advice = xray_checkpoint_offer
                    and _("This update reads the rest of the range in one request. \"Continue in checkpoints instead\" covers it in bounded steps, so each individual request stays small.")
                    or nil
            elseif section_scoped then
                advice = _("This section scope is still a large request. You can pick a smaller range, or use KOReader's Hidden Flows to exclude irrelevant content.")
            else
                advice = _("You can focus on a specific section or section range instead, or use KOReader's Hidden Flows to exclude irrelevant content.")
            end
            if xray_checkpoint_offer and not is_incremental then
                advice = advice .. " " .. _("\"Build in checkpoints\" reads the same text in bounded steps, so each individual request stays small.")
            end
            if advice then
                warning_title = warning_title .. "\n\n" .. advice
            end
            if cw_note then
                warning_title = warning_title .. "\n\n" .. cw_note
            end
            local warning_dialog
            local warning_buttons = {}
            warning_buttons[#warning_buttons + 1] = {{
                text = _("Cancel"),
                callback = function()
                    UIManager:close(warning_dialog)
                end,
            }}
            if xray_checkpoint_offer then
                warning_buttons[#warning_buttons + 1] = {{
                    text = is_incremental and _("Continue in checkpoints instead…")
                        or _("Build in checkpoints instead…"),
                    callback = function()
                        UIManager:close(warning_dialog)
                        local target
                        local to_full = is_incremental and config.features
                            and config.features._update_to_full_progress
                        if not message_data.full_document and not to_full then
                            -- "Up to where I am" (create) or a position-target
                            -- update: bound the checkpoint build to the same
                            -- coverage
                            local ContextExtractor = require("koassistant.request.context_extractor")
                            local prog = ContextExtractor:new(ui):getReadingProgress()
                            local d = prog and tonumber(prog.decimal)
                            if d and d > 0.01 and d < 0.995 then target = d end
                        end
                        plugin:_startXrayLadderBuild({ target = target,
                            book_info = from_window and from_window.state._session_book_info })
                    end,
                }}
            end
            warning_buttons[#warning_buttons + 1] = {{
                text = _("Continue"),
                callback = function()
                    UIManager:close(warning_dialog)
                    checkSidecarDataAndSend()
                end,
            }}
            warning_dialog = ButtonDialog:new{
                title = warning_title,
                buttons = warning_buttons,
            }
            UIManager:show(warning_dialog)
            return nil  -- Early return; continuation via callback
        end

        return checkSidecarDataAndSend()
    end

    -- The naming canon (carry layer 3(iii)): a fresh main X-Ray of a grouped
    -- book lists the previous book's names in its request, so a recurring
    -- person, place or term can be linked by alias. Part of the free carry:
    -- every name-birthing request gets it (first checkpoint, introduction,
    -- one-request create, rebuild), attended or not, whatever the reader
    -- answers at the fold ask (B394 slice 3: declining the paid merge used to
    -- drop it from an attended create). Updates carry the entity index
    -- instead. Appended after the build, so the block never meets the
    -- placeholder pass (merge-module wire-safety rule).
    local function injectNamingCanon()
        if not (prompt and prompt.cache_as_xray and not using_cache and cache_file) then return end
        if config.features and (config.features._section_scope
                or config.features._section_xray) then
            return
        end
        local XrayMerge = require("koassistant.xray.xray_merge")
        local src = XrayMerge.seedSource(cache_file, config.features,
            temp_config and temp_config.provider, ui)
        -- the source itself is not Never (seedSource); its own carried names
        -- from a Never book (B395 slice 5) or a project's stay out. Book info
        -- on None names no book, the earlier volume included (B1003)
        local canon = src and XrayMerge.namingCanonBlock(src.parsed,
            message_data._book_info_level ~= "none" and src.title or nil,
            XrayMerge.canonLeavesOut(cache_file, src, config.features, temp_config and temp_config.provider, ui))
        if not canon then return end
        local msgs = history:getMessages()
        for i = 1, #msgs do
            if msgs[i].role == "user" and msgs[i].is_context then
                msgs[i].content = msgs[i].content .. "\n\n" .. canon
                break
            end
        end
        logger.dbg("KOAssistant: naming canon injected into X-Ray create, source:", src.file)
    end

    -- Background auto-update: no dialogs may fire. The only chain step reachable on an
    -- update run is the incremental-truncation warning (extracted_chars counts only
    -- book_text/full_document; the sidecar warning is multi-book only) — under
    -- _background_request that is an ABORT, not a suppression: a silently-sent truncated
    -- delta would record progress the artifact text doesn't cover.
    if message_data._background_request then
        -- The reason names the limit (XrayAuto.classifyStopReason: over_limit).
        local function overTheLimit(from, to, cut_by)
            logger.dbg("KOAssistant: background X-Ray step aborted - its text is over the reader's limit")
            if on_complete then
                on_complete(nil, "background: over the limit: "
                    .. require("koassistant.request.context_extractor").cutWords(from, to, cut_by))
            end
            return nil
        end
        if message_data.incremental_book_text_truncated then
            return overTheLimit(message_data.incremental_coverage_start,
                message_data.incremental_coverage_end, message_data.incremental_cut_by)
        end
        -- Create mode: same honesty rule for the base to-position extraction — a
        -- silently-truncated first X-Ray would record progress its text doesn't cover
        if message_data._background_create and message_data.book_text_truncated then
            return overTheLimit(message_data.book_text_coverage_start,
                message_data.book_text_coverage_end, message_data.book_text_cut_by)
        end
        -- B335: a background X-Ray step with no book text never sends. The
        -- model could only refuse or answer from memory, and the step would
        -- be saved as a reading of the book. The chain stops and names it.
        if prompt and prompt.cache_as_xray and (message_data.book_text_extraction_empty
                or (using_cache and (message_data.incremental_book_text or "") == "")) then
            logger.dbg("KOAssistant: background X-Ray aborted - no book text in its range")
            if on_complete then on_complete(nil, "background: no book text") end
            return nil
        end
        -- A2 naming canon on the DEFAULT create path (maintainer 2026-08-11:
        -- silent injection). Background and ladder creates never reach the
        -- attended fold ask (Step 0 below); the fold itself stays manual at
        -- the group screen / attended surfaces.
        injectNamingCanon()
        -- Item 50 follow-up (rounds 2): background size safeguard. The FIRST
        -- request of a user-initiated build may dialog — it fires right after
        -- the confirm tap, so that moment is attended; acceptance sticks on
        -- the build state (module singleton, same channel as the retry
        -- counter). LATER steps never dialog: an oversized one with no
        -- standing acceptance PAUSES the chain for review (resuming re-arms
        -- the attended warning). Non-ladder background requests (scheduled
        -- auto updates) keep today's silent send. The announce toast rides
        -- _ladder_send_toast and fires only when the request actually goes —
        -- nothing may announce a build the size warning can still cancel.
        local xb_build = message_data._ladder_build
            and require("koassistant.xray.xray_auto").ladderBuild() or nil
        local function ladderSendToast()
            local toast = config.features and config.features._ladder_send_toast
            if toast then
                -- The build's one place to say where it is (its window, or a notice)
                if plugin and plugin._sayXrayBuildStep then
                    plugin:_sayXrayBuildStep(toast)
                else
                    UIManager:show(require("ui/widget/notification"):new{ text = toast })
                end
            end
        end
        local ladder_cw_note = contextWindowNote(extracted_chars)
        local size_ok = (extracted_chars <= Constants.LARGE_EXTRACTION_THRESHOLD
                and not ladder_cw_note)
            or (config.features and config.features.suppress_large_extraction_warning)
            or (xb_build and xb_build.size_ack)
        if not size_ok and config.features and config.features._ladder_size_check then
            local chars_k = math.floor(extracted_chars / 1000)
            local tokens_low = math.floor(extracted_chars / 4000)
            local tokens_high = math.floor(extracted_chars / 2000)
            local size_dialog
            local size_buttons = {}
            size_buttons[#size_buttons + 1] = {{
                text = _("Cancel"),
                callback = function()
                    UIManager:close(size_dialog)
                    if on_complete then on_complete(nil, "size_warning_declined") end
                end,
            }}
            -- Follow-up 3: one-shots offer the checkpoint escape here too
            -- (chains don't — they ARE checkpoints; their recourse is the
            -- confirm's spacing adjuster)
            if xb_build and xb_build.single_step
                    and require("koassistant.xray.xray_auto").buildsCheckpoints(ui and ui.document) then
                size_buttons[#size_buttons + 1] = {{
                    text = _("In checkpoints instead…"),
                    callback = function()
                        UIManager:close(size_dialog)
                        if on_complete then on_complete(nil, "size_switch_checkpoints") end
                    end,
                }}
            end
            size_buttons[#size_buttons + 1] = {{
                text = _("Continue"),
                callback = function()
                    UIManager:close(size_dialog)
                    if xb_build then xb_build.size_ack = true end
                    ladderSendToast()
                    sendQuery()
                end,
            }}
            size_dialog = ButtonDialog:new{
                title = T(_("Large text extraction: ~%1K characters (~%2K-%3K tokens) in this background request. Make sure your model's context window can accommodate this."), chars_k, tokens_low, tokens_high)
                    .. (ladder_cw_note and ("\n\n" .. ladder_cw_note) or ""),
                buttons = size_buttons,
                -- A tap outside is Cancel: the build step waits for this
                -- answer, and without one it never finishes (B360)
                tap_close_callback = function()
                    if on_complete then on_complete(nil, "size_warning_declined") end
                end,
            }
            UIManager:show(size_dialog)
            return nil
        elseif not size_ok and xb_build then
            logger.dbg("KOAssistant: ladder step paused - oversized request needs review")
            if on_complete then on_complete(nil, "size_needs_review") end
            return nil
        end
        ladderSendToast()
        return sendQuery()
    end

    -- Steps 1-3 bundled (the fold ask below must be able to defer them): the
    -- attended warning chain exactly as it always ran.
    local function runPreSendWarnings()

    -- Step 0.3 (B1072): the part of the text that goes along. A very long one is asked
    -- about, and what stands in the chat after this step is what goes
    if message_data._along then
        local along = message_data._along
        message_data._along = nil
        if require("koassistant.ui.book_part").joinRun(plugin, history, along, {
                ui = ui, features = temp_config.features, provider = temp_config.provider,
                model = require("koassistant.request.model_constraints").dispatchModel(temp_config),
                smaller = _("You can pick a smaller scope on the Scope chip, or use KOReader's Hidden Flows to exclude irrelevant content."),
                data = message_data, cancel = function()
                    if on_complete then on_complete(nil, _("Request cancelled by user.")) end
                end,
            }, runPreSendWarnings) then
            return nil  -- Early return; continuation via callback
        end
    end

    -- Step 0.4 (B917): an action that needs the reader's highlights, and every
    -- one of them lies past the reader's place: the place rule left nothing
    -- to send. Said before the request is paid for, with the way to include them.
    if not message_data._background_request and (message_data._notes_left_out or 0) > 0
            and (message_data._notes_kept or 0) == 0 and prompt and type(prompt.requires) == "table" then
        local needs_marks = false
        for _idx, req in ipairs(prompt.requires) do
            if req == "highlights" then needs_marks = true end
        end
        if needs_marks then
            local notes_count = message_data._notes_left_out
            -- (asked once: the answer below comes back through this chain)
            message_data._notes_left_out = nil
            local notes_dialog
            notes_dialog = ButtonDialog:new{
                title = T(_("All highlights in this book (%1) are on pages after the one you are on. Spoiler protection leaves them out, so this would be sent without any.\n\nTo include them, run the action as complete where it offers that, or turn spoiler protection off for this book."), notes_count),
                buttons = {
                    {{
                        text = _("Cancel"),
                        callback = function()
                            UIManager:close(notes_dialog)
                        end,
                    }},
                    {{
                        text = _("Send without them"),
                        callback = function()
                            UIManager:close(notes_dialog)
                            runPreSendWarnings()
                        end,
                    }},
                },
            }
            UIManager:show(notes_dialog)
            return nil  -- Early return; continuation via callback
        end
    end

    -- Step 0.5 (A8): extraction attempted but produced ZERO text — a scanned
    -- or image-only file is the real case, and one whose letters are missing.
    -- Without this the request sends with {text_fallback_nudge} and the reader
    -- pays for an answer that never saw their book. Attended paths only; a
    -- background X-Ray with no text stops before this (the "no book text"
    -- abort above). An X-Ray is made from the text alone: it has no Send
    -- anyway (the AI could only refuse, or write it from memory).
    if not message_data._background_request
            and (message_data.book_text_extraction_empty
                or message_data.full_document_extraction_empty
                or message_data.incremental_text_empty) then
        local for_xray = prompt and (prompt.cache_as_xray or prompt.id == "section_xray")
        local at_start = message_data.extraction_empty_at_start
        local empty_dialog
        local empty_title
        if for_xray then
            empty_title = at_start
                and _("You're at the very beginning of this book, so there is no text before your position to make an X-Ray from yet.")
                or require("koassistant.xray.xray_rows").noTextWords("no_text", ui)
        else
            empty_title = at_start
                and _("You're at the very beginning of this book, so there is no text before your position to send.\n\nSending anyway means the AI answers from general knowledge, not this book's text.")
                or _("No readable text was found here. These may be scanned pages, or the file's text is damaged even though its pages look fine.\n\nSending anyway means the AI answers from general knowledge, not this book's text.")
        end
        empty_dialog = ButtonDialog:new{
            title = empty_title,
            buttons = {
                {{
                    text = for_xray and _("Close") or _("Cancel"),
                    callback = function()
                        UIManager:close(empty_dialog)
                    end,
                }},
                not for_xray and {{
                    text = _("Send anyway"),
                    callback = function()
                        UIManager:close(empty_dialog)
                        checkLargeExtractionAndSend()
                    end,
                }} or nil,
            },
        }
        UIManager:show(empty_dialog)
        return nil  -- Early return; continuation via callback
    end

    -- Step 1: a text one of the reader's two limits cut (before the size
    -- check): what would go and which limit it is, in the extractor's words
    -- (ContextExtractor.cutWords), with the way to that limit. One request
    -- carries one of the three texts.
    local truncation_msg
    if not (config.features and config.features.suppress_truncation_warning) then
        local cutWords = require("koassistant.request.context_extractor").cutWords
        if message_data.book_text_truncated then
            truncation_msg = cutWords(message_data.book_text_coverage_start,
                message_data.book_text_coverage_end, message_data.book_text_cut_by)
        elseif message_data.full_document_truncated then
            truncation_msg = cutWords(message_data.full_document_coverage_start,
                message_data.full_document_coverage_end, message_data.full_document_cut_by)
        elseif message_data.incremental_book_text_truncated then
            truncation_msg = cutWords(message_data.incremental_coverage_start,
                message_data.incremental_coverage_end, message_data.incremental_cut_by)
        end
    end

    if truncation_msg then
        -- Item 50 follow-up 4: same source-awareness as the size warning —
        -- no "use sections" advice on already-section-scoped runs, and the
        -- checkpoint sentence only on runs the escape actually applies to
        local trunc_section_scoped = config.features
            and (config.features._section_scope or config.features._section_xray)
        truncation_msg = truncation_msg .. "\n\n"
            .. (trunc_section_scoped
                and _("You can change the limit, pick a smaller range, or leave pages out with KOReader's Hidden Flows.")
                or _("You can change the limit, pick a section or a section range, or leave pages out with KOReader's Hidden Flows."))
        if prompt and prompt.cache_as_xray and not trunc_section_scoped
                and not message_data.incremental_book_text
                and require("koassistant.xray.xray_auto").buildsCheckpoints(ui and ui.document) then
            truncation_msg = truncation_msg .. " " .. _("\"Build in checkpoints\" reads the same text in bounded steps, so each individual request stays small.")
        end
        local truncation_dialog
        local truncation_rows = {
            {{
                text = _("Cancel"),
                callback = function()
                    UIManager:close(truncation_dialog)
                end,
            }},
            {{
                text = _("Send this part"),
                callback = function()
                    UIManager:close(truncation_dialog)
                    checkLargeExtractionAndSend()
                end,
            }},
        }
        if plugin and plugin.onKOAssistantSettings then
            table.insert(truncation_rows, 2, {{
                text = _("Change the limit…"),
                callback = function()
                    UIManager:close(truncation_dialog)
                    plugin:onKOAssistantSettings("text_extraction")
                end,
            }})
        end
        truncation_dialog = ButtonDialog:new{
            title = truncation_msg,
            buttons = truncation_rows,
        }
        UIManager:show(truncation_dialog)
        return nil  -- Early return; continuation via callback
    end

    return checkLargeExtractionAndSend()

    end -- runPreSendWarnings

    -- Step 0 (carry layer 3(iii), 2026-08-06): pre-create fold ask — an
    -- attended FRESH main X-Ray of a grouped book whose previous book has an
    -- X-Ray asks about the optional AI merge BEFORE the create runs.
    -- Accepting stashes the choice for handleResponse (the merge runs when
    -- the create lands). The naming canon rides the create either way (B394
    -- slice 3): it belongs to the free carry, and "Just this book" declines
    -- the paid merge, not the carry. Background and ladder paths returned
    -- above and never reach this; they inject the canon in their own branch.
    if prompt and prompt.cache_as_xray and not using_cache and cache_file
        and not (config.features and (config.features._section_scope
            or config.features._section_xray)) then
        local asked = require("koassistant.xray.xray_merge").preCreateFoldAsk(
            { file = cache_file, ui = ui, configuration = config },
            function(mode)
                -- Round 28: explicit abort — nothing was sent, so there is
                -- nothing to clean up; just don't continue the pre-send chain
                if mode == "cancel" then return end
                message_data._precreate_fold_asked = true
                if mode then message_data._fold_after_create = mode end
                injectNamingCanon()
                runPreSendWarnings()
            end)
        if asked then return nil end -- continuation via the ask's callback
        injectNamingCanon()
    end

    return runPreSendWarnings()
end

-- Smart-retrieval pre-flight (D3 — tools_ux_plan.md §4), shared by the popup dispatch
-- (explicit source choice on the input-dialog path) and direct entry points (silent
-- default — maintainer 2026-07-11): stashes the source transients on config.features, then
-- proceed()s into the normal action flow (which consumes them in handlePredefinedPrompt).
-- They are what the action's own request looks up (one conversation, B1073) or, where that
-- request cannot, what a search made first has found. On gather failure the action does NOT
-- run with a different source than intended (error popup; silent on user cancel).
-- target = runTarget's answer for the run: the search goes out with its config
local function runSmartRetrieval(action, action_id, highlighted_text, ui_instance, target, plugin, proceed)
    local config = target.config
    config.features = config.features or {}
    config.features._source_mode = "smart_retrieval"
    local Pictures = require("koassistant.request.pictures")
    local picked = Pictures.passage(config.features, highlighted_text)
    local picture = picked and require("koassistant.ui.picture_menu").sent(picked, action, config.features, ui_instance)
    -- (an X-Ray entry's text: as much of it as the answer's request will carry, B1060)
    local passage = picture and Pictures.passageNote(picture)
        or require("koassistant.request.attachments").xrayChatTextFor(highlighted_text, config.features,
            config.provider or config.default_provider, ui_instance)
    BookToolRunner.gatherForAction({
        -- (what that request will do about the web is read before it is built. run() asks
        -- again of the built one, and searches first by itself where this was wrong)
        in_answer = BookToolRunner.oneConversation(config, {
            web = webSearchPreview(action, target.features, target.provider, target.model, ui_instance),
            data = action.interactive_quiz or action.cache_as_xray or action.whole_answer or false,
        }),
        -- What the action asks, not its name alone (B992)
        question = BookToolRunner.actionTask({ text = action.text or action_id, prompt = action.prompt }),
        passage = passage,
        passage_page = picked and picked.page or nil,
        pictures = picture and { picture } or nil,
        query_fn = queryChatGPT,
        config = config,
        ui = ui_instance,
        settings = plugin and plugin.settings,
        on_complete = function(bundle, info)
            if bundle == nil then
                -- The run will not happen: what was put on the config for its
                -- dispatch goes, as when the funnel's question is cancelled.
                -- The scope popup's Allow once is among it, and left here it
                -- was the next run's on any copy that does not clear it (B651)
                dropDispatchTransients(config.features)
                if not (info and info.cancelled) then
                    UIManager:show(InfoMessage:new{
                        text = T(_("Text search failed: %1"),
                            tostring(info and info.error or _("Unknown error"))),
                    })
                end
                return
            end
            config.features._forced_document_context = bundle
            config.features._tool_task = info and info.task
            if config.features._tool_task then return proceed() end
            local n = info and info.tool_calls or 0
            -- What was looked up goes with the run: handlePredefinedPrompt folds
            -- it into the answer's provenance (the link at its end, Show Sources).
            -- BookToolRunner.run's rule: a search that made no lookup says
            -- nothing, since no lookups there means the text was read in full
            if n > 0 or (info and info.whole_text) then
                config.features._smart_retrieval_lookups = {
                    lookups = n, trace = info.trace, whole_text = info.whole_text and true or nil,
                }
            end
            -- Answer now ended the search: the answer is asked for at once too,
            -- unless it is one that cannot be (that one follows as it is set to be)
            local answer_now = info and info.answer_now
            if answer_now and ActionServiceModule.canAnswerNow(action) then
                config.features._answering_now = true
            end
            local Notification = require("ui/widget/notification")
            local note
            if info and info.whole_text then
                -- The readable text fit the whole-text budget: sent in full, no lookups.
                note = _("Read the text in full")
            elseif n == 0 then
                -- Model decided no lookups were needed (zero-gather): the action
                -- proceeds on AI knowledge with the fallback nudge.
                note = not answer_now and _("No lookups needed")
            elseif n == 1 then
                note = _("Searched the text: 1 lookup")
            else
                note = T(_("Searched the text: %1 lookups"), n)
            end
            if note then UIManager:show(Notification:new{ text = note, timeout = 2 }) end
            proceed()
        end,
    })
end

-- A picture as the passage (B085): a search of the book reads it too, so the
-- question about a model that reads none comes before the search, as it does
-- at the dispatch (which then finds it answered).
-- @param again function  starts the run again after an answer
-- @return boolean true when the question is up, table|nil the run option to go on with
local function pictureModelFirst(spec, again)
    local PictureMenu = require("koassistant.ui.picture_menu")
    local features = spec.config.features
    local pictures = PictureMenu.ofRun(spec.action, spec.text, features, spec.ui)
    if not pictures then return false, spec.run_variant end
    local variant = PictureMenu.variant(features, pictures, spec.run_variant)
    return PictureMenu.askForRun(spec.plugin, spec.action, spec.config, pictures, { variant = variant, ui = spec.ui,
        from_window = spec.from_window,
        on_cancel = function() dropDispatchTransients(features) end }, again), variant, pictures
end

--- A passage's run with its source decided (B974): THE one path from a pick
--- to a run, for the input window and for every direct door, so that a pick
--- means the same wherever it was made. `pick` is the scope and source
--- popup's state (AskGPT:_showUnifiedActionPopup), or what the popup would
--- have opened with (runDefaultSource).
--- It records the pick on the run's configuration, where
--- handlePredefinedPrompt reads it. For the search (smart retrieval, D3:
--- tools_ux_plan.md section 4) the gather runs FIRST and its bundle stands in
--- for extracted text; and the run's question comes before the gather, which
--- reads the book: the funnel's own (DataAccess.askForDispatch, the source
--- named), so the dispatch finds nothing left to ask. Until B974 a direct
--- tap tried to gather before anything was asked, so on Ask it never
--- searched: it asked, then sent the text.
--- The search runs on the provider and the model the answer comes from, and
--- the question names them (runTarget, B1012).
--- @param spec table { action, action_id, text = the passage, ui, plugin,
---   config = the run's configuration (its features take the transients),
---   book = the run's book (the popup's Allow once is recorded for it),
---   run_variant = a run option (B345), from_window = the window that starts
---   it (nil at a direct door), run = function() that starts the request on
---   spec.config }
--- @param pick table { source, scope, section_entry, data_once,
---   in_background = the popup's Run in background: the answer's request
---   leaves for the background, once the search (if any) is through }
local function runWithSource(spec, pick)
    local config = spec.config
    config.features = config.features or {}
    local features = config.features
    features._source_mode = pick.source
    features._start_in_background = pick.in_background or nil
    -- The popup's question allowed these kinds once (B395): on the run's
    -- config, read by the gather and consumed at the dispatch; merged with
    -- what a chat allowed: grantOnce replaces only another book's record
    if pick.data_once then
        require("koassistant.request.privacy_gates").grantOnce(features, spec.book, pick.data_once)
    end
    if pick.section_entry and (pick.scope == "section" or pick.scope == "range") then
        features._highlight_section_scope = {
            start_page = pick.section_entry.start_page,
            end_page = pick.section_entry.end_page,
            starts_at = pick.section_entry.starts_at,
            ends_at = pick.section_entry.ends_at,
        }
    elseif pick.scope == "read_so_far" or pick.scope == "from_section" then
        -- Consolidation P5: bounded so-far scopes for highlight actions: page
        -- 1 (or the picked section's start) up to the reader's place, riding
        -- the same extraction bound as the section scope above (the range a
        -- run with no source pick reads too: rangeToPlace, B935)
        local from = pick.scope == "from_section" and pick.section_entry or {}
        local to_place = rangeToPlace(spec.ui, from.start_page, from.starts_at)
        if to_place then
            features._highlight_section_scope = to_place
        end
    end
    if pick.source ~= "smart_retrieval" then
        spec.run()
        return
    end
    local model_asked, variant, pictures = pictureModelFirst(spec, function() runWithSource(spec, pick) end)
    if model_asked then return end
    -- (kept for the run whose model cannot search, below)
    local picked_scope = features._highlight_section_scope
    -- Round 4 (maintainer): the SCOPE pick governs the tool session: "full" =
    -- the whole document (the Run consent covered unread reach under
    -- protection), "read_so_far" = tools clamped to the current position
    -- whatever the posture, a section, a range or "from section" = the tools
    -- read that part alone (B148). The section-extraction transient is dropped:
    -- the tools own the bound here, and the gathered bundle replaces extraction.
    features._highlight_section_scope = nil
    local target = runTarget(spec.action, config,
        { run_variant = variant, from_window = spec.from_window, ui = spec.ui })
    local can_search, why_not = BookToolRunner.smartRetrievalAllowed(target.config, spec.ui, { offer = true })
    if not can_search and why_not ~= "consent" then
        -- (the text on Never for that provider: the question below refuses.)
        -- No gather: the book's text instead (judged for the run's provider),
        -- the part the popup's scope names. (Until B935 the source was
        -- cleared here, and the text was read and none of it sent.)
        features._source_mode = "full_text"
        features._highlight_section_scope = picked_scope
        UIManager:show(InfoMessage:new{
            text = _("The chosen model can't search the text, so the text is sent instead."),
            timeout = 3,
        })
        spec.run()
        return
    end
    local function gather()
        -- Consumed once by gatherForAction, so it can never leak into a
        -- later chat session: set only now, past the question
        if pick.scope == "read_so_far" or picked_scope and picked_scope.to_place then
            features._tool_reading_scope = "current"
        else
            features._tool_reading_scope = picked_scope or "full"
        end
        runSmartRetrieval(spec.action, spec.action_id, spec.text, spec.ui, target, spec.plugin, spec.run)
    end
    -- (a Cancel or a refusal drops the run's transients there, as at the dispatch)
    local asked = require("koassistant.ui.data_access").askForDispatch(spec.plugin, spec.action,
        features, spec.ui, target.config, gather, pictures, target.provider)
    if not asked then gather() end
end

--- What a run takes when nobody picks a source: defaultSource, asked for the
--- provider and the model the run goes out with. The scope and source popup
--- opens with it picked, at every door, and a run with nothing to pick takes
--- it (runDefaultSource).
--- @param spec table  runWithSource's (its action, config, ui, run_variant, from_window)
--- @param opts table|nil { session = the chat's Spoiler chip for this run }
--- @return table|nil  defaultSource's answer
local function sourceForRun(spec, opts)
    opts = opts or {}
    local target = runTarget(spec.action, spec.config, spec)
    return defaultSource(spec.action, target.features, spec.ui, {
        provider = target.provider, config = target.config,
        session = opts.session, quick_on = target.quick,
    })
end

--- A passage's run that nobody picked a source for (B974): there is nothing
--- to pick (opensSourcePicker). It takes what the popup would have opened with,
--- by the one function (defaultSource): the search where that says so, and
--- otherwise nothing is recorded here: the dispatch asks the same function
--- for the text (up to the reader's place while the run keeps to it).
--- @param spec table as runWithSource's
--- @param opts table|nil as sourceForRun's
local function runDefaultSource(spec, opts)
    local default = sourceForRun(spec, opts)
    if default and default.search then
        runWithSource(spec, {
            source = "smart_retrieval",
            scope = default.scope and "read_so_far" or "full",
        })
        return
    end
    spec.run()
end

-- Attach chip label (attach_plan.md v1): a count, not ON/OFF — attach is a
-- collection, not a toggle (empty shows 0/plain). Shared by the input dialog's
-- Attach chip and the reply dialog's Attach chip.
local function attachChipLabel(enable_emoji, more)
    local count = require("koassistant.request.attachments").count() + (more or 0)
    if count > 0 then
        return enable_emoji and ("\u{1F4CE} " .. tostring(count))
            or T(_("Attach (%1)"), count)
    end
    return enable_emoji and "\u{1F4CE} 0" or _("Attach")
end

-- Attach chip menu (attach_plan.md v1) — the type-picker + manage submenu, factored
-- out of showChatGPTDialog so the reply dialog (chatgptviewer) can open the SAME menu
-- via a runtime require (runtime self-require pattern; no load-time cycle). The
-- staged list is MODULE-resident in koassistant_attachments; `on_change` re-renders
-- whichever dialog opened the menu (the input dialog's refreshInputDialog, or the
-- reply dialog's reopenWithDraft). Returns { open = typeMenuFn, manage = manageFn } so
-- callers can wire tap vs hold. opts = { configuration, ui, document_path, enable_emoji,
-- chips_book_or_highlight, on_change, about, list, providers, scope_list, spoiler }. about
-- = function() that gives the passage the window is about and what is typed in it, for the
-- X-Ray entries to suggest. list = the list to change in place of the chat's staged one: a
-- picture's own (Generate Image), which goes to everybody in providers. scope_list =
-- function() that gives the opener of the window's own list of book text (its Scope button's),
-- nil where it shows none; spoiler = the chat's own Spoiler button (nil: none).
local function showAttachMenu(opts)
    opts = opts or {}
    local configuration = opts.configuration or {}
    local feats = configuration.features or {}
    local enable_emoji = opts.enable_emoji == true
    local ui_instance = opts.ui
    local document_path = opts.document_path
    local chips_book_or_highlight = opts.chips_book_or_highlight
    local on_change = opts.on_change or function() end
    local plugin = opts.plugin
    local own = opts.list

    -- (where the next Send goes: a model picked in this window counts)
    local provider = effectiveDispatchProvider(feats, nil, configuration.provider)
    -- A pick asks nothing: what is attached is asked about where it is sent
    -- (B1025). What may never go (its setting is Never) is refused here, with
    -- the way to that setting
    local function unlessNever(path, kinds, stage)
        require("koassistant.ui.data_access").withAccess(plugin, nil, {
            path = path, kinds = kinds, features = feats, provider = provider, ui = ui_instance,
            providers = opts.providers, ask_later = true, action_name = _("Attach"),
        }, stage)
    end
    local function add(entry)
        require("koassistant.request.attachments").add(entry, own)
        on_change()
    end

    -- Entries of the book's X-Ray, picked one by one (B546): the pictures' own
    -- picker, with the ones the passage and the typed words name on top. One
    -- attachment holds them all, so picking again changes that one
    local function pickXrayEntries(path)
        local Attachments = require("koassistant.request.attachments")
        local ImageGenerator = require("koassistant.images.image_generator")
        require("koassistant.xray.story_guide_import").settle(plugin, path)
        local data, xray = ImageGenerator.pictureXray(path, feats, { provider }, ui_instance)
        if not xray then return end
        unlessNever(path, require("koassistant.request.privacy_gates").stampedList(xray.entry), function()
            local old = Attachments.xrayEntries(path)
            local picks, max = old and old.names or {}, Attachments.XRAY_ENTRIES_MAX
            local passage, typed
            if opts.about then passage, typed = opts.about() end
            -- (in a book's own window that is its title, which names nobody)
            if feats.is_book_context then passage = nil end
            ImageGenerator.pickEntries(
                require("koassistant.images.prompt_writer").pickerTiers(data, passage, typed, picks),
                picks, function(names)
                    if table.concat(names, "\n") == table.concat(picks, "\n") then return end
                    Attachments.replace(old, Attachments.makeXrayEntries(names, data, xray.entry, path))
                    on_change()
                end, { max = max, full = T(_("You can attach %1 entries at most."), max) })
        end)
    end

    -- Manage list (hold, or the "manage…" row): stays open across removals,
    -- fires on_change once at close — the Toolbar-Buttons-manager pattern.
    local manage_dialog
    local showManage
    showManage = function(changed)
        local Attachments = require("koassistant.request.attachments")
        local list = own or Attachments.getList() or {}
        local rows = {}
        for i, entry in ipairs(list) do
            local idx = i
            local entry_label = entry.label
            table.insert(rows, {{
                text = T(_("Remove: %1"), entry_label),
                callback = function()
                    UIManager:close(manage_dialog)
                    Attachments.remove(idx, own)
                    if Attachments.count(own) > 0 then
                        showManage(true)
                    else
                        on_change()
                    end
                end,
            }})
        end
        if #list > 1 then
            table.insert(rows, {{
                text = _("Remove all"),
                callback = function()
                    UIManager:close(manage_dialog)
                    Attachments.clear(own)
                    on_change()
                end,
            }})
        end
        table.insert(rows, {{
            text = _("Close"),
            callback = function()
                UIManager:close(manage_dialog)
                if changed then on_change() end
            end,
        }})
        manage_dialog = require("ui/widget/buttondialog"):new{
            title = own and _("Attached to this picture") or _("Attached to this chat"),
            buttons = rows,
            tap_close_callback = function()
                if changed then on_change() end
            end,
        }
        UIManager:show(manage_dialog)
    end
    local function showTypeMenu()
        local Attachments = require("koassistant.request.attachments")
        local book_path = document_path
            or (ui_instance and ui_instance.document and ui_instance.document.file)
        local type_dialog
        local rows = {}
        local n = Attachments.count(own)
        if n > 0 then
            table.insert(rows, {{
                text = T(_("Attached (%1): manage…"), n),
                callback = function()
                    UIManager:close(type_dialog)
                    showManage()
                end,
            }})
        end
        -- A part of the open book's text: the Scope button's list where this
        -- window has one, else attached as everything here is
        if not own and plugin and ui_instance and ui_instance.document then
            table.insert(rows, {{
                text = _("Book text…"),
                callback = function()
                    UIManager:close(type_dialog)
                    local scope_list = opts.scope_list and opts.scope_list()
                    if scope_list then return scope_list() end
                    local to_provider, to_model = require("koassistant.ui.picture_menu").target(nil, configuration)
                    require("koassistant.ui.book_part").attach(plugin, {
                        ui = ui_instance, features = feats, provider = to_provider, model = to_model,
                        chat_path = chips_book_or_highlight and document_path or nil,
                        spoiler = opts.spoiler, done = on_change,
                    })
                end,
            }})
        end
        if chips_book_or_highlight and book_path then
            table.insert(rows, {{
                text = _("Notebook (this book)"),
                callback = function()
                    unlessNever(book_path, { "notebook" }, function()
                        local entry, err = Attachments.makeNotebook(book_path)
                        if not entry then
                            UIManager:show(InfoMessage:new{ text = err })
                            return
                        end
                        UIManager:close(type_dialog)
                        add(entry)
                    end)
                end,
            }})
        end
        -- (not for a picture: its popup has a list of X-Ray entries of its own)
        if chips_book_or_highlight and book_path and not own
                and require("koassistant.artifacts.action_cache").parsedXrayFor(book_path) then
            table.insert(rows, {{
                text = _("X-Ray entries…"),
                callback = function()
                    UIManager:close(type_dialog)
                    pickXrayEntries(book_path)
                end,
            }})
        end
        -- The page on the screen, or a part of it, as a picture (B085)
        if require("koassistant.ui.picture_menu").canAttach(ui_instance) then
            table.insert(rows, {{
                text = T(_("%1…"), require("koassistant.ui.page_picker").NAME),
                callback = function()
                    UIManager:close(type_dialog)
                    require("koassistant.ui.picture_menu").attach(plugin, {
                        features = feats, provider = provider, ui = ui_instance,
                        list = own, providers = opts.providers, done = on_change,
                    })
                end,
            }})
        end
        table.insert(rows, {{
            text = _("Artifact…"),
            callback = function()
                UIManager:close(type_dialog)
                -- With a current book: open ITS selector directly (no
                -- browser stacked underneath — maintainer 2026-07-17);
                -- the selector offers "All books…" when launched this
                -- way. Bookless contexts go straight to the browser.
                local AB = require("koassistant.artifacts.artifact_browser")
                local sel_opts = {
                    enable_emoji = enable_emoji,
                    select_mode = {
                        on_select = function(entry)
                            -- (stored material follows its stamps, B395 slice 5)
                            unlessNever(entry.path, require("koassistant.request.privacy_gates").stampedList(entry),
                                function() add(entry) end)
                        end,
                    },
                }
                if book_path then
                    AB:showArtifactSelector(book_path, nil, sel_opts)
                else
                    AB:showArtifactBrowser(sel_opts)
                end
            end,
        }})
        table.insert(rows, {{
            text = _("Chat…"),
            callback = function()
                UIManager:close(type_dialog)
                local chm = require("koassistant.chat.chat_history_manager"):new()
                require("koassistant.chat.chat_history_dialog"):showChatHistoryBrowser(
                    ui_instance, book_path, chm, configuration, {
                        level = "documents",
                        came_from_document = book_path ~= nil,
                        initial_document = book_path,
                        select_mode = { on_select = function(entry) add(entry) end },
                    })
            end,
        }})
        table.insert(rows, {{
            text = _("Text file…"),
            callback = function()
                UIManager:close(type_dialog)
                local PathChooser = require("ui/widget/pathchooser")
                local start_path = G_reader_settings:readSetting("home_dir")
                    or require("device").home_dir
                    or require("datastorage"):getDataDir()
                UIManager:show(PathChooser:new{
                    title = _("Select a text file to attach"),
                    path = start_path,
                    select_file = true,
                    select_directory = false,
                    file_filter = function(filename)
                        local lower = filename:lower()
                        return lower:match("%.txt$") ~= nil or lower:match("%.md$") ~= nil
                    end,
                    onConfirm = function(file_path)
                        local entry, err = require("koassistant.request.attachments").makeFile(file_path)
                        if not entry then
                            UIManager:show(InfoMessage:new{ text = err })
                            return
                        end
                        add(entry)
                    end,
                })
            end,
        }})
        table.insert(rows, {{
            text = _("Note…"),
            callback = function()
                UIManager:close(type_dialog)
                local note_dialog
                note_dialog = require("ui/widget/inputdialog"):new{
                    title = _("Attach a note"),
                    input_hint = _("Background context for this whole chat. Sent alongside your messages as a note from you, not as a question.\ne.g. \"this is the 2nd edition\", \"I'm reading this for a course\", \"the file's author metadata is wrong\""),
                    allow_newline = true,
                    -- Multi-line by default; only text_height works for
                    -- InputDialog sizing (input_height is a no-op)
                    text_height = require("device").screen:scaleBySize(160),
                    buttons = {{
                        {
                            text = _("Cancel"),
                            id = "close",
                            callback = function()
                                UIManager:close(note_dialog)
                            end,
                        },
                        {
                            text = _("Attach"),
                            callback = function()
                                local entry, err = require("koassistant.request.attachments").makeNote(
                                    note_dialog:getInputText())
                                if not entry then
                                    UIManager:show(InfoMessage:new{ text = err })
                                    return
                                end
                                UIManager:close(note_dialog)
                                add(entry)
                            end,
                        },
                    }},
                }
                UIManager:show(note_dialog)
                note_dialog:onShowKeyboard()
            end,
        }})
        -- (not for a picture: its popup has a box of its own for the reader's words)
        if own then table.remove(rows) end
        table.insert(rows, {{
            text = _("Cancel"),
            callback = function() UIManager:close(type_dialog) end,
        }})
        type_dialog = require("ui/widget/buttondialog"):new{
            title = own and _("Attach to this picture") or _("Attach to this chat"),
            buttons = rows,
        }
        UIManager:show(type_dialog)
    end
    return { open = showTypeMenu, manage = showManage }
end

local function showChatGPTDialog(ui_instance, highlighted_text, config, prompt_type, plugin, book_metadata, initial_input)
    -- Use the passed configuration or fall back to the global CONFIGURATION
    local configuration = config or CONFIGURATION

    -- Close any existing input dialog to prevent duplicates
    -- This handles the case where a new book chat is opened while one is already open
    if plugin and plugin.current_input_dialog then
        UIManager:close(plugin.current_input_dialog)
        plugin.current_input_dialog = nil
    end

    -- Consume transient config flags (set by X-Ray browser "Chat about this", etc.)
    -- Must read and clear immediately so they don't persist to subsequent calls
    local hide_artifacts = ((configuration or {}).features or {})._hide_artifacts
    local exclude_action_flags = ((configuration or {}).features or {})._exclude_action_flags
    local is_xray_chat = ((configuration or {}).features or {})._xray_chat_context
    local xray_context_prefix = ((configuration or {}).features or {})._xray_context_prefix
    local show_all_actions = ((configuration or {}).features or {})._show_all_actions or false
    local session_spoiler_free = ((configuration or {}).features or {})._session_spoiler_free
    local session_book_tools = ((configuration or {}).features or {})._session_book_tools
    local session_web_search = ((configuration or {}).features or {})._session_web_search
    -- NOTE: the _selection_context_window transient (pre-extracted selection window,
    -- surrounding context) deliberately STAYS on configuration.features — no dialog
    -- local. It is consumed at its two read points (handlePredefinedPrompt + freeform
    -- Send), every highlight entry sets-or-clears it, and the {prev,next,text}
    -- fingerprint makes a stale value self-discarding. A dialog-local here would add
    -- upvalues to closures already at LuaJIT's 60-upvalue cap.
    if configuration and configuration.features then
        configuration.features._hide_artifacts = nil
        configuration.features._exclude_action_flags = nil
        configuration.features._xray_chat_context = nil
        configuration.features._xray_context_prefix = nil
        configuration.features._show_all_actions = nil
        configuration.features._session_spoiler_free = nil
        configuration.features._session_book_tools = nil
        configuration.features._session_web_search = nil
        -- Stale-request hygiene: a per-chat web value from an earlier session must not
        -- outlive its dialog (it is normally consumed at bake/dispatch).
        configuration.features._web_search_active = nil
        -- Same hygiene for the X-Ray-chat marker: performSend re-derives it per
        -- send (is_xray_chat), but a fresh non-X-Ray dialog must not inherit a
        -- stale true from an earlier X-Ray chat (reply Tools toggle + shouldUse
        -- both read it off the chat's config).
        configuration.features._xray_chat_active = nil
        -- Quick-controls dispatch consumables: same hygiene (normally consumed at bake).
        configuration.features._quick_answer_active = nil
        configuration.features._reasoning_override_active = nil
        configuration.features._model_override_active = nil
        -- Scope-chip session state (flexible_scope_plan.md phase 3) is CONFIG-RESIDENT
        -- (no dialog local — the Send/chip closures sit at LuaJIT's 60-upvalue cap, see
        -- the _selection_context_window note below). A refresh preserves it via the
        -- _session_keep_scope marker; a fresh open clears it here.
        if not configuration.features._session_keep_scope then
            configuration.features._session_scope = nil
            configuration.features._session_highlight_context = nil
            -- Quick-pin touch marks (A9 (b)): same lifecycle as the chip state —
            -- survive a refresh, cleared on a fresh open
            configuration.features._session_web_touched = nil
            configuration.features._session_tools_touched = nil
            -- Per-request context dials (round 5, maintainer): direction and
            -- amount overrides picked from the Ctx chip's tap popup — same
            -- config-resident session lifecycle as the mode above.
            configuration.features._session_ctx_direction = nil
            configuration.features._session_ctx_chars = nil
            configuration.features._session_ctx_paragraphs = nil
            configuration.features._session_ctx_spoiler_limit = nil
            configuration.features._session_ctx_label_stale = nil
            -- An allowance for one chat (the Send's question) is that chat's: a
            -- new dialog starts without it. The X-Ray chat's too: it is asked
            -- at its Send, not before this dialog opens (B839)
            configuration.features._data_once = nil
            -- Quick-controls chip state (controls_parity_plan.md §2/§9): same
            -- config-resident lifecycle as the scope pick — survives a refresh
            -- via the marker, cleared on a fresh open — then SEEDED from the
            -- resolved Quick Answer DEFAULT (global + per-book override, §8c.7
            -- tools-posture parity, 2026-07-20): true = chip starts ON; the
            -- session chip wins once touched. Book-scoped contexts consult the
            -- TARGET book's override (a closed book's, an X-Ray chat's, a Book
            -- Hub's: not the open one, injection_gating_audit #55);
            -- general/library follow the global only. The rule itself is
            -- BookSettings.quickDefaultSettings.
            local qa_ds = BookSettings.quickDefaultSettings(configuration.features, ui_instance)
            configuration.features._session_quick_answer =
                BookSettings.resolveQuickAnswerDefault(qa_ds, configuration.features)
                and true or nil
            configuration.features._session_reasoning = nil
            configuration.features._session_model = nil
            -- The AI response language picked in the gear (B893): a fresh
            -- dialog follows the setting again
            configuration.features._session_language = nil
            -- Attach chip staging (attach_plan.md): MODULE-resident, not on
            -- features — configuration.features shares identity with the
            -- persisted settings table, and staged text must never reach a
            -- settings flush (see koassistant/request/attachments.lua header). Same
            -- lifetime rules as the scope pick.
            require("koassistant.request.attachments").clear()
        end
        configuration.features._session_keep_scope = nil
        -- Stale-request hygiene (mirrors _web_search_active above): the
        -- attach-consume flag is normally consumed at dispatch.
        configuration.features._attachments_active = nil
        -- About something picked from a page: what this window's buttons say (Web,
        -- Text, the marks) is said of the model the reader keeps for those
        local picture_model = require("koassistant.request.pictures").modelFor(configuration.features)
        if picture_model then
            configuration.provider, configuration.model = picture_model.provider, picture_model.model
        end
    end

    -- session_spoiler_free is initialized further below, once the book's DocSettings is
    -- resolved (per-book override > global default) — unless it was restored from a refresh.

    -- Log which provider we're using
    local logger = require("koassistant.core.logger")
    logger.dbg("Using AI provider: " .. (configuration.provider or "anthropic"))
    
    -- Log configuration structure
    if configuration and configuration.features then
        logger.dbg("Configuration has features")
        if configuration.features.prompts then
            local count = 0
            for k, v in pairs(configuration.features.prompts) do
                count = count + 1
                logger.dbg("  Found configured prompt: " .. k)
            end
            logger.dbg("Total configured prompts: " .. count)
        else
            logger.dbg("No prompts in configuration.features")
        end
    else
        logger.warn("Configuration missing or no features")
    end
    
    -- Check if this is a general context chat (no book association)
    -- Use getPromptContext() which properly prioritizes: library > book > general > highlight
    -- This prevents stale is_general_context flags from affecting book context dialogs
    local is_general_context = getPromptContext(configuration) == "general"

    -- Capture book info from KOReader's merged props (includes user edits from Book Info dialog)
    local ui_doc_props = ui_instance and ui_instance.doc_props
    local doc_title = ui_doc_props and (ui_doc_props.display_title or ui_doc_props.title) or nil
    local doc_author = ui_doc_props and ui_doc_props.authors or nil
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if doc_author and doc_author:find("\n") then
        doc_author = doc_author:gsub("\n", ", ")
    end
    local doc_file = ui_instance and ui_instance.document and ui_instance.document.file or nil

    -- For general/library context, don't use document_path - these chats aren't tied to a single document
    -- But capture launch_context so we know where the chat was started from
    local document_path = nil
    local launch_context = nil
    -- Reset book_metadata to allow conditional assignment below
    book_metadata = nil

    local is_library_context = configuration and configuration.features and configuration.features.is_library_context
    if is_general_context or is_library_context then
        -- General/library chat: don't associate with a document, but track launch context
        local ctx_label = is_library_context and "Library" or "General"
        if doc_title and doc_file then
            launch_context = {
                title = doc_title,
                author = doc_author,
                file = doc_file
            }
            logger.dbg("KOAssistant: " .. ctx_label .. " chat launched from book -", doc_file)
        else
            logger.dbg("KOAssistant: " .. ctx_label .. " chat with no launch context")
        end
    elseif doc_file and not (configuration and configuration.features
            and configuration.features.is_book_context
            and configuration.features.book_metadata
            and configuration.features.book_metadata.file
            and configuration.features.book_metadata.file ~= doc_file) then
        -- Document is open, use its metadata and path. A chat about ANOTHER
        -- book started while this one is open (a Book Hub, a group hub, the
        -- artifact browser) takes the branch below: that book's title, author,
        -- path and settings, so the chat is never saved or framed as the open
        -- book's (B387; has_open_book below makes the same comparison)
        document_path = doc_file

        -- Extract filename as fallback for missing title metadata
        local filename_fallback = nil
        if doc_file then
            filename_fallback = doc_file:match("([^/\\]+)$")  -- Get filename
            if filename_fallback then
                filename_fallback = filename_fallback:gsub("%.[^%.]+$", "")  -- Remove extension
                filename_fallback = filename_fallback:gsub("[_-]", " ")  -- Convert separators to spaces
            end
        end

        book_metadata = {
            title = (doc_title and doc_title ~= "") and doc_title or filename_fallback or "Unknown",
            author = (doc_author and doc_author ~= "") and doc_author or "",  -- Empty, not "Unknown"
            -- display_title is the file name when the metadata has no title; the
            -- prompt says so instead of calling the file name the title
            title_from_filename = not (ui_doc_props and ui_doc_props.title and ui_doc_props.title ~= "") or nil,
        }
        logger.dbg("KOAssistant: Document context -", document_path)
    elseif configuration and configuration.features and configuration.features.book_metadata then
        -- File browser context, use metadata from configuration
        book_metadata = {
            title = configuration.features.book_metadata.title,
            author = configuration.features.book_metadata.author,
            title_from_filename = configuration.features.book_metadata.title_from_filename,
        }
        -- For file browser context, get the document path from configuration
        if configuration.features.book_metadata.file then
            document_path = configuration.features.book_metadata.file
            -- a chat about a book that is not the one on screen records what
            -- was: another book, or the file browser (as a general chat does)
            launch_context = require("koassistant.ui.window_chat").launchContext(document_path)
        end
        logger.dbg("KOAssistant: File browser context -", document_path)
    else
        logger.dbg("KOAssistant: No metadata available in either context")
        -- a chat about text selected in a window of no book (a general or a
        -- library chat's): its record says which book was open, as a general
        -- chat's does
        if configuration and configuration.features and configuration.features._xray_entry_book == false then
            launch_context = require("koassistant.ui.window_chat").launchContext(nil)
        end
    end

    -- AI-facing copy of the book identity: apply the per-book AI title/author override
    -- (Book Settings ▸ AI title/author). The freeform-Send [Context] block embeds this in
    -- the request, so it must honor the override; book_metadata itself stays raw for local
    -- bookkeeping (chat save metadata, artifact viewer titles). Predefined actions apply
    -- the override themselves in handlePredefinedPrompt.
    local ai_book_metadata = book_metadata
    if book_metadata and document_path then
        ai_book_metadata = require("koassistant.books.book_settings").applyMetadataOverride(
            book_metadata, SafeDocSettings.resolve(document_path, ui_instance))
    end

    -- Determine input context for per-context action ordering. "Open" means
    -- THIS dialog's book is the open document: a closed book's dialog launched
    -- while another book is open (a group hub's Book Hub, the artifact
    -- browser) is the not-open kind — its actions, chips and title must not be
    -- the open book's (device round 2026-09-07); the extraction side already
    -- routes that case to sidecar mode (is_file_browser_target)
    local has_open_book = ui_instance and ui_instance.document ~= nil
    if has_open_book and configuration and configuration.features and configuration.features.is_book_context then
        local target = configuration.features.book_metadata and configuration.features.book_metadata.file
        if target and target ~= ui_instance.document.file then has_open_book = false end
    end
    local input_context
    if is_general_context then
        input_context = "general"  -- Uses existing getGeneralMenuActionObjects()
    elseif is_xray_chat then
        input_context = "xray_chat"
    elseif configuration and configuration.features and configuration.features.is_library_context then
        input_context = "library"
    elseif configuration and configuration.features and configuration.features.is_book_context then
        if has_open_book then
            input_context = "book"
        else
            input_context = "book_filebrowser"
        end
    else
        input_context = "highlight"
    end

    -- Track selected domain for this dialog (initialize from config if set)
    local selected_domain = configuration and configuration.features and configuration.features.selected_domain or nil

    -- Track per-book domain for any context that targets a specific book
    -- General and library contexts explicitly disassociate from any specific book
    -- Use document_path (the relevant book) to load the right DocSettings,
    -- not ui_instance.doc_settings (which is the currently open book — may differ)
    local doc_settings = nil
    if document_path then
        doc_settings = SafeDocSettings.resolve(document_path, ui_instance)
    end
    local book_domain_id = getBookDomain(doc_settings)

    -- Initialize session spoiler-free from the resolved posture (request layer:
    -- the Type > per-book override > global — spoiler_posture_plan.md §2, so
    -- a paper seeds unchecked; tapping the chip back on is the session override
    -- and wins). Skipped when restored from a refresh (the user's session choice
    -- is preserved).
    if session_spoiler_free == nil then
        session_spoiler_free = require("koassistant.books.book_settings").resolveSpoilerFree(
            doc_settings, configuration and configuration.features)
    end

    -- What goes along by itself (Send with Every Request, B1072) stands picked on the Scope
    -- button from the start, and is worked out again whenever the window is drawn: the
    -- Spoiler button moves its end. A pick made in the window stays.
    if has_open_book and not configuration.features._window_chat
            and (input_context == "book" or input_context == "highlight"
                and BookSettings.passageOfOpenBook(configuration.features, ui_instance)) then
        require("koassistant.ui.book_part").seed(configuration.features, {
            plugin = plugin, ui = ui_instance, features = configuration.features,
            provider = require("koassistant.ui.dialogs").effectiveDispatchProvider(
                configuration.features, nil, configuration.provider),
            protected = session_spoiler_free == true,
        })
    end

    -- (session_book_tools stays nil until the Text button is tapped: the chat then has no On
    -- or Off of its own and follows the settings, BookToolRunner.inWindow)

    -- Initialize the session web-search toggle: per-book override > global default
    -- > provider native default (Perplexity seeds ON — it searches unless told not
    -- to, so the chip reflects reality and tapping it off actually disables via
    -- disable_search). Skipped when restored from a refresh (session choice
    -- preserved). Session-only — the top-row Web button no longer writes the global
    -- setting (lasting defaults live in Quick Settings and Book Settings).
    if session_web_search == nil then
        session_web_search = BookSettings.resolveWebSearch(
            doc_settings, configuration and configuration.features,
            configuration and configuration.provider)
    end

    -- Forward declaration (showDomainSelector uses refreshInputDialog, defined later)
    local refreshInputDialog

    -- Domain target: "book" or "global" — controls where selection is saved
    -- Default to "book" whenever the dialog is about a book (2026-09-07: it used
    -- to need an existing override, so the first visit opened on Global);
    -- general and library chats keep the global target
    local domain_target = (doc_settings and input_context ~= "general" and input_context ~= "library")
        and "book" or "global"

    -- The Domain chip (B586): the chip opens Book Settings' own Domain &
    -- Type screen, one engine for the book's value, its group's (a book
    -- that follows its group keeps following; the chip's own list wrote a
    -- plain value over the marker) and the global one, as the Web and Tools
    -- chips' holds open the engine. Its close re-reads what the chip shows.
    local function showDomainSelector(note)
        local function protected()
            return BookSettings.resolveSpoilerFree(doc_settings, configuration and configuration.features)
        end
        local was_protected = protected()
        BookSettings.showDomainResearch({
            plugin = plugin, ui = ui_instance, doc_settings = doc_settings,
            document_path = document_path, global_only = doc_settings == nil,
            note = note,
            on_close = function()
                book_domain_id = getBookDomain(doc_settings)
                -- A Global pick is written to the settings and to the plugin's
                -- shared configuration; this dialog may run on a COPY of it (a
                -- chat about an X-Ray entry does), which the pick never
                -- reached: the chip and the Send kept the old domain (audit
                -- 2026-11-12). The global values are read from the settings and
                -- put on this dialog's own configuration (the Type's with the
                -- two older ones it takes the place of).
                local saved = plugin and plugin.settings and plugin.settings:readSetting("features")
                if type(saved) == "table" and configuration and configuration.features then
                    for _idx, key in ipairs({ "selected_domain", "work_type", "research_mode", "xray_default_type" }) do
                        configuration.features[key] = saved[key]
                    end
                end
                selected_domain = configuration and configuration.features
                    and configuration.features.selected_domain or nil
                -- A Type picked there can end what there is to spoil, or bring
                -- it back: the Spoiler button starts anew from it
                if protected() ~= was_protected then session_spoiler_free = nil end
                refreshInputDialog()
            end,
        })
    end

    -- Get domain display name for button
    -- Shows effective domain: book domain takes priority over global
    -- "_none" sentinel = explicit no-domain override for this book
    -- @param plain: true = bare name, no " (book)" override marker (the toolbar chip
    -- shows just the domain — maintainer 2026-07-12; pickers keep the marker)
    local function getDomainDisplayName(plain)
        if book_domain_id == "_none" then
            return plain and _("None") or (_("None") .. _(" (book)"))
        end
        local effective_id = book_domain_id or selected_domain
        if not effective_id then
            return _("None")
        end
        local DomainLoader = require("koassistant.prompts.domain_loader")
        -- Get custom domains from settings for lookup
        local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        local custom_domains = features.custom_domains or {}
        local domain = DomainLoader.getDomainById(effective_id, custom_domains)
        if domain then
            -- Chip shows the bare name — provenance suffixes ("(file)"/"(custom)")
            -- stay in the picker lists only (maintainer 2026-07-17).
            local name = domain.name or domain.display_name or effective_id
            if book_domain_id and not plain then
                return name .. _(" (book)")
            end
            return name
        end
        return effective_id
    end

    -- Emoji helper for this dialog (scoped to dialog lifecycle)
    local enable_emoji = configuration and configuration.features
        and configuration.features.enable_emoji_icons == true

    -- @return string the Web button's words, boolean whether Quick changed them
    local function getWebToggleText()
        -- Emoji SWAPS the word (globe = web) to keep the chip narrow; the state suffix
        -- stays. Unsupported provider/model: N/A (tap explains, doesn't toggle).
        if not ConfigHelper:supportsWebSearch(configuration) then
            return enable_emoji and ("\u{1F310} " .. _("N/A")) or _("Web N/A")
        end
        -- Effective state (A9 sitting 2026-08-17, pin-beats-preset (b)): while
        -- Quick holds an UNTOUCHED facet off, the chip says so instead of lying
        -- ON, with an asterisk (it goes for what is typed and for the actions
        -- that take Quick, not for the others: B1052); a touched chip shows its
        -- own value (the pin), which dispatch honors.
        local QuickPreset = require("koassistant.request.quick_preset")
        local qf = configuration.features
        local eff, by_quick = QuickPreset.shown("web", session_web_search, qf._session_quick_answer, qf)
        local words
        if enable_emoji then
            words = "\u{1F310} " .. (eff and _("ON") or _("OFF"))
        else
            words = eff and _("Web ON") or _("Web OFF")
        end
        return QuickPreset.signed(words, by_quick), by_quick
    end

    -- Shared action execution for grid buttons, More Actions, and expanded in-grid buttons.
    -- Handles: getInputText, close dialog, _checkRequirements, showCacheActionPopup,
    -- cache viewer redirect, and handlePredefinedPrompt with full onPromptComplete.
    -- run_variant / run_label: a run option from the action's hold menu (B345)
    -- popup: the X-Ray's popup, also where a tap opens the X-Ray itself
    local function executeInputAction(action, action_id, run_variant, run_label, popup)
        -- Pre-flight checks run BEFORE closing dialog so it stays open on failure

        -- Pre-flight: block when declared requirements are unmet, and the book
        -- has nothing saved of the action to look at
        if plugin and plugin._doorRefuses then
            -- This dialog's book: its own privacy overrides, not the open
            -- book's, decide for a closed book's chat (B387)
            if plugin:_doorRefuses(action, action_id, document_path, run_variant and run_variant.provider) then
                return
            end
        end

        -- Pre-flight: block selection-required library actions when no books selected
        if action.requires_selected_books then
            local books = configuration and configuration.features and configuration.features.books_info
            if not books or #books < 2 then
                UIManager:show(InfoMessage:new{
                    text = _("Select at least 2 items first using [Items]."),
                    timeout = 3,
                })
                return
            end
        end

        -- The CURRENT spoiler chip governs this action launch (spoiler_posture_plan.md
        -- §3 + C1): the smart-retrieval gather's reading scope reads the flag directly,
        -- and buildUnifiedRequestConfig folds it in as the SESSION layer of the
        -- per-action posture resolution (chip > research > book > global;
        -- skip_spoiler actions ignore it). Set just-in-time so a stale value from an
        -- earlier chat's Send never applies.
        configuration.features = configuration.features or {}
        configuration.features._spoiler_free_active = session_spoiler_free == true

        local additional_input = input_dialog:getInputText()
        -- Input safety net: stash typed input on the plugin instance (session-scoped,
        -- never flushed to disk) so a failed/cancelled send is recoverable via the
        -- gear's "Restore last input". See the gear menu + performSend stash below.
        if plugin and additional_input and additional_input ~= "" then
            plugin._last_input = additional_input
        end
        UIManager:close(input_dialog)
        if plugin then plugin.current_input_dialog = nil end
        -- This window's part of the run (WINDOW_STATE), read once, now that the
        -- window is closed; runAction and the popups' own runs take it from here
        local cf = configuration.features
        local from_window = { typed = additional_input, state = {
            _spoiler_free_active = cf._spoiler_free_active,
            -- The Web chip: actions with enable_web_search = nil follow it (as
            -- they used to follow the then-persisted global); forced true/false
            -- flags still win.
            _web_search_active = session_web_search == true,
            -- Quick controls (controls_parity_plan.md §10): the *_active
            -- consumables carry the one-shot session overrides into the
            -- dispatch. Model/reasoning follow the Web pattern (explicit action
            -- pins win at bake); Quick Answer additionally needs the action's
            -- opt-in (accept_quick_answer, gated at bake). The chip's state goes
            -- on as on or off, never as nothing said (B912): the chip stores off
            -- as nil, and handlePredefinedPrompt takes a run with all three
            -- consumables absent for a tap with no window, which it seeds from
            -- Quick Answer On by Default. A chip the reader turned off was
            -- answered quick that way.
            _quick_answer_active = cf._session_quick_answer == true,
            _reasoning_override_active = cf._session_reasoning,
            _model_override_active = cf._session_model,
            -- Session context-mode override (Scope chip, highlight facet); the
            -- pre-extracted selection window already rides
            -- configuration.features._selection_context_window from the entry point
            _highlight_context_active = cf._session_highlight_context,
            -- Attach chip (attach_plan.md §4): a flag only (handlePredefinedPrompt
            -- builds the block from the module staging list), no big string on
            -- the flush-exposed features table
            _attachments_active = require("koassistant.request.attachments").count() > 0 or nil,
            -- What stands on the Scope button goes along with an action on a passage
            -- too (BookPart.ofRun); false = nothing does, whatever the settings say
            _text_along = cf._session_scope or false,
            -- (what the chat keeps for its replies)
            _session_quick_answer = cf._session_quick_answer,
            _session_reasoning = cf._session_reasoning,
            _session_model = cf._session_model,
            _session_web_touched = cf._session_web_touched,
            _session_tools_touched = cf._session_tools_touched,
            -- (the Text button's own On or Off, for the replies: nil = they follow the settings)
            _tools_active = session_book_tools,
            _session_book_info = cf._session_book_info,
            _session_language = cf._session_language,
        } }
        -- The window's Send book info switch and its language end with it, as at
        -- its two closers. Left on the shared table by a popup closed with no
        -- run, or by a run a popup starts on its own copy, they were the next
        -- window's, a saved result's chat's, a word lookup's (B1003)
        local function endWindow()
            cf._session_book_info, cf._session_language = nil, nil
        end
        if run_variant and run_label
                and (action.use_response_caching or ActionServiceModule.picksSource(action)) then
            UIManager:show(require("ui/widget/notification"):new{
                text = T(_("Runs once with %1"), run_label), timeout = 3,
            })
        end

        -- Local-only actions (X-Ray Lookup): run the local handler and stop —
        -- this dispatch used to fall through to the API path, context-extracting
        -- and sending an EMPTY-prompt chat (device log 2026-08-13). Runtime
        -- self-require like attachRerunContext below (executeDirectAction is
        -- defined later in the file; a file-local ref would add an upvalue to
        -- showChatGPTDialog, which sits near the 60-upvalue LuaJIT cap). The
        -- dialog's own book beats whatever the reader has open.
        if action.local_handler then
            -- Generate Image takes what was typed: the note of a passage's
            -- picture (S5, D9), or, with no passage, what to draw (B965).
            -- Its popup opens with it. What is attached goes along too, and
            -- the Spoiler and the Text button count; none stays behind for a
            -- later chat, whatever the handler does with them
            cf._spoiler_free_active = nil
            -- (as the Text button was set: a part of the text that goes along and Quick turn it
            -- off; nil = not set here, ImageOptions.startSearch)
            local searches = session_book_tools
            local along = require("koassistant.ui.book_part").goesAlong(cf)
            -- (what goes along with every request says nothing about a picture)
            if along == "scope" and cf._session_scope.standing then along = nil end
            if along or require("koassistant.ui.dialogs").quickPresetForces("tools", cf._session_quick_answer, cf) then
                searches = false
            end
            require("koassistant.ui.dialogs").executeDirectAction(
                ui_instance, action, highlighted_text or "", configuration, plugin,
                { document_path = document_path, typed = additional_input,
                  attached = require("koassistant.request.attachments").take(),
                  spoiler = from_window.state._spoiler_free_active, search = searches,
                  -- (the text is an X-Ray entry's, or words selected in a window)
                  xray_context = not cf._window_chat and xray_context_prefix or nil })
            endWindow()
            return
        end
        endWindow()

        local function runAction(update_opts)
            UIManager:scheduleIn(0.1, function()
                local function onPromptComplete(history, temp_config_or_error)
                    if history then
                        local temp_config = temp_config_or_error
                        -- Rerun row (switcher/Language/Ctx) for compact/translate views.
                        -- Runtime self-require: a file-local reference here would add an
                        -- upvalue to showChatGPTDialog (60-upvalue LuaJIT cap).
                        require("koassistant.ui.dialogs").attachRerunContext(temp_config, action, ui_instance, plugin, run_variant)
                        local function addMessage(message, is_context, on_complete)
                            history:addUserMessage(message, is_context)
                            local answer_result = BookToolRunner.queryWith(queryChatGPT, history:getMessages(), temp_config, function(success, answer, err, reasoning, web_search_used)
                                if success and answer then
                                    history:addAssistantMessage(answer, ConfigHelper:getModelInfo(temp_config), reasoning, ConfigHelper:buildDebugInfo(temp_config), web_search_used)
                                else
                                    -- Cancelled/failed: roll the unanswered question back out
                                    -- so it can't ride into the next request.
                                    history:removeLastUserMessage()
                                end
                                if on_complete then on_complete(success, answer, err, reasoning, web_search_used) end
                            end, plugin, ui_instance)
                            if not isStreamingInProgress(answer_result) then
                                return answer_result
                            end
                            return nil
                        end
                        closeLoadingDialog()
                        -- B362: an answer that saved nothing (cut off; an X-Ray's
                        -- refusal) shows here, never the older copy on disk
                        local nothing_saved = temp_config and temp_config._not_saved

                        -- For cache-first actions (Recap, X-Ray Simple): open in simple viewer
                        if action.use_response_caching and not nothing_saved and action.id and plugin then
                            local ActionCache = require("koassistant.artifacts.action_cache")
                            -- Where the request wrote it (temp_config._cache_file, B387):
                            -- ui.document is nil for fb-dialog launches and mid-flight book
                            -- closes, and the bare read skipped the just-written artifact,
                            -- dropping it into the chat viewer (device 2026-08-17); a
                            -- closed book's dialog beside an open book reads its own
                            local file = temp_config._cache_file or document_path
                                or (ui_instance and ui_instance.document and ui_instance.document.file)
                            if file then
                                local cached = ActionCache.get(file, action.id)
                                if cached and cached.result then
                                    -- Another book than the open one: the viewer's title,
                                    -- Delete, Regenerate and chat must name it (B387)
                                    local view_opts
                                    if not (ui_instance and ui_instance.document
                                            and ui_instance.document.file == file) then
                                        view_opts = { file = file,
                                            book_title = book_metadata and book_metadata.title,
                                            book_author = book_metadata and book_metadata.author }
                                    end
                                    plugin:viewCachedAction(action, action.id, cached, view_opts)
                                    return
                                end
                            end
                        end

                        -- For document analysis/summary: open in cache viewer
                        if (action.cache_as_analyze or action.cache_as_summary) and not nothing_saved and plugin then
                            local ActionCache = require("koassistant.artifacts.action_cache")
                            -- Where the request wrote it (B387), as above
                            local file = temp_config._cache_file or document_path
                                or (ui_instance and ui_instance.document and ui_instance.document.file)
                            if file then
                                local cached, cache_name, cache_key
                                if action.cache_as_analyze then
                                    cached = ActionCache.getAnalyzeCache(file)
                                    cache_name = _("Analysis")
                                    cache_key = "_analyze_cache"
                                else
                                    cached = ActionCache.getSummaryCache(file)
                                    cache_name = _("Summary")
                                    cache_key = "_summary_cache"
                                end
                                if cached and cached.result then
                                    local info = { name = cache_name, key = cache_key, data = cached }
                                    if not (ui_instance and ui_instance.document
                                            and ui_instance.document.file == file) then
                                        info.file = file
                                        info.book_title = book_metadata and book_metadata.title
                                        info.book_author = book_metadata and book_metadata.author
                                    end
                                    plugin:showCacheViewer(info)
                                    return
                                end
                            end
                        end

                        -- (a chat about text selected in a general or a library
                        -- chat's window is that store's: B829)
                        showResponseDialog(_(action.text), history, highlighted_text, addMessage, temp_config,
                            document_path or (configuration.features._xray_entry_book == false
                                and configuration.document_path or nil),
                            plugin, book_metadata, launch_context, ui_instance)
                    else
                        closeLoadingDialog()
                        local error_msg = temp_config_or_error or "Unknown error"
                        showRequestError(_("Error: ") .. action_id .. " - " .. error_msg, nil, 2)
                    end
                end

                -- Pass X-Ray context prefix to handlePredefinedPrompt via transient flag
                if xray_context_prefix then
                    configuration.features = configuration.features or {}
                    configuration.features._xray_context_prefix = xray_context_prefix
                    -- (text selected in a window: the note, for an action
                    -- that answers about the words; a translation and a
                    -- dictionary-shaped answer take none, as from the menu's
                    -- own rows. How much of the window's text goes with it is
                    -- settled at the dispatch, after its question.)
                    if configuration.features._window_chat then
                        local WC = require("koassistant.ui.window_chat")
                        configuration.features._xray_context_prefix = WC.takesNote(action)
                            and WC.prefix(configuration.features._window_chat, nil, document_path == nil) or nil
                    end
                end

                -- The window's chips and picks, just in time: handlePredefinedPrompt
                -- consumes them from this config right after copying, so they can't
                -- go stale on the shared table (putWindowState)
                configuration.features = configuration.features or {}
                require("koassistant.ui.dialogs").putWindowState(configuration.features, from_window)
                -- Run option (B345): same just-in-time set-or-clear
                configuration.features._run_variant = run_variant
                -- Generate (complete) from the cache popup (Analyze Notes): the
                -- run goes to 100% whatever the position; consumed by the
                -- request, as executeFileBrowserAction's copy carries it
                configuration.features._complete_analysis =
                    (update_opts and update_opts.complete_analysis) or nil

                -- (this completion only shows the answer: a run that saves it
                -- may leave its window, and the list's View stands in, B930)
                handlePredefinedPrompt(action_id, highlighted_text, ui_instance, configuration, nil, plugin, additional_input,
                    require("koassistant.ui.background_tasks").markOnlyShows(onPromptComplete), book_metadata)
            end)
        end

        -- Shared dispatch for the unified popup's on_execute (all three popup call sites
        -- below). A passage's run takes THE one path from a pick to a run
        -- (runWithSource, B974: the source and scope transients, and for the
        -- search the question and then the gather), which every direct door takes
        -- too; a run on the book itself records its source here. Runtime
        -- self-require: a file-local ref would add an upvalue to showChatGPTDialog.
        local function sourceSpec()
            -- (its question, and the search before the answer, come ahead of
            -- runAction: they read the window's switch, and whether something
            -- is attached (B1025), here; the dispatch, or a Cancel, consumes both)
            configuration.features._session_book_info = from_window.state._session_book_info
            configuration.features._attachments_active = from_window.state._attachments_active
            return {
                action = action, action_id = action_id, text = highlighted_text,
                ui = ui_instance, plugin = plugin, config = configuration,
                book = document_path, run_variant = run_variant, from_window = from_window,
                run = runAction,
            }
        end
        local function runActionWithSource(popup_state, is_hl)
            if is_hl then
                require("koassistant.ui.dialogs").runWithSource(sourceSpec(), popup_state)
                return
            end
            configuration.features = configuration.features or {}
            configuration.features._source_mode = popup_state.source
            -- (the popup's Run in background, B930)
            configuration.features._start_in_background = popup_state.in_background
            -- The popup's question allowed these kinds once (B395): on this
            -- dialog's config, consumed at the dispatch; merged with what the
            -- chat allowed: grantOnce replaces only another book's record
            if popup_state.data_once then
                require("koassistant.request.privacy_gates").grantOnce(configuration.features,
                    document_path, popup_state.data_once)
            end
            runAction()
        end
        -- The scope and source popup as this window opens it (its three call
        -- sites below). What it opens with picked is THE default's answer
        -- (sourceForRun, B974), and this window's part of that default is
        -- its chips (Quick and Spoiler) and the model picked in it.
        -- @param kept  what the reader keeps for the action (KeptSource.step)
        local function showSourcePopup(is_hl, kept)
            local default = is_hl and require("koassistant.ui.dialogs").sourceForRun({
                action = action, config = configuration, ui = ui_instance,
                run_variant = run_variant, from_window = from_window,
            }, { session = session_spoiler_free }) or nil
            plugin:_showUnifiedActionPopup(action, action_id, {
                for_highlight = is_hl or nil,
                search_default = default ~= nil and default.search == true,
                kept = kept,
                session_spoiler = session_spoiler_free,
                run_variant = run_variant,
                from_window = from_window,
                on_execute = function(popup_state)
                    runActionWithSource(popup_state, is_hl)
                end,
            })
        end

        -- Pre-flight: cache actions with source_selection use View/Sections/New popup
        if action.use_response_caching and action.source_selection and plugin then
            local ActionCache = require("koassistant.artifacts.action_cache")
            -- The dialog's own book (document_path: the open one, or the closed
            -- book its chat is about), where the run will write (B387)
            local file = document_path
                or (ui_instance and ui_instance.document and ui_instance.document.file)
            local cached = file and ActionCache.get(file, action_id)
            -- Fallback: document-level cache (migration)
            if not cached or not cached.result then
                if action.cache_as_summary then
                    cached = ActionCache.getSummaryCache(file)
                elseif action.cache_as_analyze then
                    cached = ActionCache.getAnalyzeCache(file)
                end
            end
            -- A row that starts a run asks for itself (_doorRefuses let a look through)
            local function refusedRow()
                return plugin:_checkRequirements(action, file, run_variant and run_variant.provider)
            end
            if cached and cached.result then
                local action_name = action.text or action_id
                local view_detail = ""
                if cached.progress_decimal or cached.timestamp then
                    local parts = {}
                    if cached.progress_decimal then
                        table.insert(parts, math.floor(cached.progress_decimal * 100 + 0.5) .. "%")
                    end
                    if cached.timestamp then
                        local now = os.time()
                        local diff = now - cached.timestamp
                        local rel_time
                        if diff < 86400 then rel_time = _("today")
                        elseif diff < 172800 then rel_time = _("yesterday")
                        else rel_time = math.floor(diff / 86400) .. "d" end
                        table.insert(parts, rel_time)
                    end
                    if #parts > 0 then
                        view_detail = " (" .. table.concat(parts, ", ") .. ")"
                    end
                end
                local ButtonDialog = require("ui/widget/buttondialog")
                local dialog
                local popup_buttons = {}
                -- View existing artifact
                table.insert(popup_buttons, {{
                    text = T(_("View %1"), action_name .. view_detail),
                    callback = function()
                        UIManager:close(dialog)
                        plugin:viewCachedAction(action, action_id, cached, { file = file })
                    end,
                }})
                -- Surface in-range section artifacts
                local section_prefix = ActionCache.getSectionPrefix(action_id)
                -- Sections convert pages through the book's own document: none
                -- for a closed book's dialog beside another open book (B387)
                local doc = ui_instance and ui_instance.document
                if doc and doc.file ~= file then doc = nil end
                if section_prefix and file and doc then
                    local in_range = ActionCache.findMatchingSections(file, doc, section_prefix)
                    for _idx2, sec in ipairs(in_range) do
                        local page_info = ActionCache.reconvertPageSummary(sec.data, doc)
                        local sec_parts = {}
                        if page_info and page_info ~= "" then
                            table.insert(sec_parts, page_info)
                        end
                        local sec_rel_time = sec.data.timestamp and os.difftime(os.time(), sec.data.timestamp) or nil
                        local sec_rel = ""
                        if sec_rel_time then
                            local diff = sec_rel_time
                            if diff < 3600 then sec_rel = _("now")
                            elseif diff < 86400 then sec_rel = _("today")
                            else sec_rel = math.floor(diff / 86400) .. "d" end
                        end
                        if sec_rel ~= "" then
                            table.insert(sec_parts, sec_rel)
                        end
                        local sec_detail = #sec_parts > 0 and " (" .. table.concat(sec_parts, ", ") .. ")" or ""
                        local captured_sec = sec
                        table.insert(popup_buttons, {{
                            text = T(_("View \"%1\""), sec.label) .. sec_detail,
                            callback = function()
                                UIManager:close(dialog)
                                plugin:viewCachedAction(action, action_id, captured_sec.data, {
                                    file = file,
                                    section_key = captured_sec.key,
                                    section_label = captured_sec.label,
                                })
                            end,
                        }})
                    end
                end
                -- Update/Redo for position-relevant actions (e.g. Recap): the open
                -- book's position, so only when the open book is this one (B387)
                if action.use_reading_progress and ui_instance and ui_instance.document
                        and ui_instance.document.file == file then
                    local cached_progress = cached.progress_decimal or 0
                    local update_text
                    local ContextExtractor = require("koassistant.request.context_extractor")
                    local extractor = ContextExtractor:new(ui_instance)
                    local progress = extractor:getReadingProgress()
                    if progress.decimal > cached_progress + 0.01 then
                        update_text = T(_("Update %1"), action_name .. " (" .. T(_("to %1"), progress.formatted) .. ")")
                    else
                        update_text = T(_("Redo %1"), action_name)
                    end
                    table.insert(popup_buttons, {{
                        text = update_text,
                        callback = function()
                            UIManager:close(dialog)
                            if refusedRow() then return end
                            -- Use cached source_mode for update/redo (same source)
                            configuration.features = configuration.features or {}
                            configuration.features._source_mode = cached.source_mode
                            runAction()
                        end,
                    }})
                end
                -- Browse remaining section artifacts (all sections in group)
                if section_prefix and file then
                    local sec_count = ActionCache.getSectionCount(file, section_prefix)
                    if sec_count > 0 then
                        table.insert(popup_buttons, {{
                            text = string.format("%s (%d)", ActionCache.getSectionGroupName(action_id) or _("Sections"), sec_count),
                            callback = function()
                                UIManager:close(dialog)
                                plugin:_showSectionList(action, action_id)
                            end,
                        }})
                    end
                end
                -- New generation (opens scope/source popup)
                table.insert(popup_buttons, {{
                    text = T(_("New %1…"), action_name),
                    callback = function()
                        UIManager:close(dialog)
                        if refusedRow() then return end
                        showSourcePopup(action.context == "highlight" or action.context == "both")
                    end,
                }})
                table.insert(popup_buttons, {{
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                }})
                dialog = ButtonDialog:new{
                    title = action_name,
                    buttons = popup_buttons,
                }
                UIManager:show(dialog)
                return
            end
            -- No cache: check for sections before falling through to source_selection
            local section_prefix = ActionCache.getSectionPrefix(action_id)
            local sec_count = section_prefix and file and ActionCache.getSectionCount(file, section_prefix) or 0
            if sec_count > 0 then
                local action_name = action.text or action_id
                local ButtonDialog = require("ui/widget/buttondialog")
                local nc_dialog
                local nc_buttons = {}
                table.insert(nc_buttons, {{
                    text = string.format("%s (%d)", ActionCache.getSectionGroupName(action_id) or _("Sections"), sec_count),
                    callback = function()
                        UIManager:close(nc_dialog)
                        plugin:_showSectionList(action, action_id)
                    end,
                }})
                table.insert(nc_buttons, {{
                    text = T(_("New %1…"), action_name),
                    callback = function()
                        UIManager:close(nc_dialog)
                        if refusedRow() then return end
                        showSourcePopup(action.context == "highlight" or action.context == "both")
                    end,
                }})
                table.insert(nc_buttons, {{
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(nc_dialog)
                    end,
                }})
                nc_dialog = ButtonDialog:new{
                    title = action_name,
                    buttons = nc_buttons,
                }
                UIManager:show(nc_dialog)
                return
            end
            -- No cache, no sections: fall through to source_selection handler below
        end

        -- Pre-flight: show View/Update popup for other cached actions (without source_selection)
        if action.use_response_caching and not action.source_selection
                and plugin and plugin.showCacheActionPopup then
            -- The popup's own rows (the X-Ray form's, Focus on a section…,
            -- Analyze Notes' complete ones) read the run option (B345) and
            -- this window's part of the run from here
            local cache_opts = { run_variant = run_variant, from_window = from_window, popup = popup }
            -- The dialog's own book: a highlight dialog's shared book_metadata
            -- can name an earlier book, and the popup now prefers opts.file (B387)
            if document_path then
                cache_opts.file = document_path
                cache_opts.book_title = book_metadata and book_metadata.title
                cache_opts.book_author = book_metadata and book_metadata.author
            end
            plugin:showCacheActionPopup(action, action_id, runAction, cache_opts)
            return
        end

        -- Unified action popup, where there is something to pick (a chat of its
        -- own and one about the library have no text of a book to choose from)
        local rf = configuration.features or {}
        if plugin and plugin._showUnifiedActionPopup and ActionServiceModule.picksSource(action)
                and not rf.is_general_context and not rf.is_library_context then
            -- A passage's run: ONE function says whether the popup opens
            -- (B974, B202), asked here and by executeDirectAction for every
            -- other door. An action for both, started in a book's window, is a
            -- run on the book
            local passage_run = not rf.is_book_context
                and Constants.contextIncludes(action.context, "highlight")
            local step, how
            if passage_run then
                step, how = require("koassistant.ui.kept_source").step({
                    action = action, config = configuration, ui = ui_instance, plugin = plugin,
                    run_variant = run_variant, from_window = from_window,
                }, session_spoiler_free)
            end
            if step == "run" then
                -- the pick the reader keeps for this action
                require("koassistant.ui.dialogs").runWithSource(sourceSpec(), how)
            elseif step == "default" then
                -- nothing to pick: what the popup would have opened with
                require("koassistant.ui.dialogs").runDefaultSource(sourceSpec(), {
                    session = configuration.features._spoiler_free_active,
                })
            else
                showSourcePopup(passage_run, how)
            end
            return
        end

        runAction()
    end

    -- Helper: merge new books into existing selection (dedup by file path)
    local function mergeBooks(new_books)
        configuration.features = configuration.features or {}
        local existing = configuration.features.books_info or {}
        local seen = {}
        for _idx, b in ipairs(existing) do
            if b.file then seen[b.file] = true end
        end
        local merged = {}
        for _idx, b in ipairs(existing) do
            table.insert(merged, b)
        end
        local added = 0
        for _idx, b in ipairs(new_books) do
            if not b.file or not seen[b.file] then
                table.insert(merged, b)
                if b.file then seen[b.file] = true end
                added = added + 1
            end
        end
        -- Rebuild book_context string
        local books_list = {}
        for i, book in ipairs(merged) do
            if book.authors and book.authors ~= "" then
                table.insert(books_list, string.format('%d. "%s" by %s', i, book.title, book.authors))
            else
                table.insert(books_list, string.format('%d. "%s"', i, book.title))
            end
        end
        configuration.features.books_info = merged
        configuration.features.book_context = string.format(
            "Selected %d books:\n\n%s", #merged, table.concat(books_list, "\n"))
        if #merged > 0 then
            configuration.features.book_metadata = {
                title = merged[1].title,
                author = merged[1].authors or "",
            }
        end
        return added, #merged
    end

    -- Library context: show Add Books menu with presets
    local add_books_dialog  -- forward declaration for closure
    local showSelectedBooksEditor  -- forward declaration for showAddBooksMenu

    -- Helper: get books from ReadHistory filtered by status via DocSettings
    -- status_filter: "reading", "complete", "abandoned", or nil (no filter)
    -- limit: max books to return (nil = no limit)
    local function getBooksFromHistory(status_filter, limit)
        local ok, ReadHistory = pcall(require, "readhistory")
        if not ok or not ReadHistory then return nil end
        ReadHistory:reload()
        local hist = ReadHistory.hist or {}
        if #hist == 0 then return {} end

        local DocSettings = require("docsettings")
        local new_books = {}
        for _idx, entry in ipairs(hist) do
            if not entry.file or entry.dim then goto continue end
            if limit and #new_books >= limit then break end

            -- Get metadata + status from DocSettings
            local title = nil
            local author = ""
            local ds = DocSettings:open(entry.file)
            local doc_props = SafeDocSettings.overlayCustomProps(ds:readSetting("doc_props"), entry.file)
            if doc_props then
                local dt = doc_props.display_title or doc_props.title
                if dt and dt ~= "" then title = dt end
                if doc_props.authors and doc_props.authors ~= "" then
                    author = doc_props.authors:gsub("\n", ", ")
                end
            end

            -- Status filtering via DocSettings sidecar (no scanner needed)
            if status_filter then
                local summary = ds:readSetting("summary")
                local status = summary and summary.status or nil
                if status_filter == "reading" then
                    -- Explicit reading status, or in-progress without explicit status
                    local progress = ds:readSetting("percent_finished")
                    local is_reading = status == "reading"
                        or (not status and progress and progress > 0 and progress < 0.95)
                    if not is_reading then goto continue end
                elseif status ~= status_filter then
                    goto continue
                end
            end

            -- Fallback title from history text or filename
            if not title then
                title = entry.text or entry.file:match("([^/]+)%.[^%.]+$") or entry.file
            end
            table.insert(new_books, {
                title = title,
                authors = author,
                file = entry.file,
            })
            ::continue::
        end
        return new_books
    end

    -- Helper: get effective scan folders for this session
    -- Returns array of folder paths (permanent enabled + ad-hoc)
    local function getEffectiveScanFolders()
        local session_state = configuration.features._session_library or {}
        local disabled_set = session_state.disabled_folders or {}
        local adhoc_folders = session_state.adhoc_folders or {}
        local perm_features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        local perm_folders = perm_features.library_scan_folders or {}
        local result = {}
        for _idx, pf in ipairs(perm_folders) do
            if not disabled_set[pf] then
                table.insert(result, pf)
            end
        end
        for _idx, af in ipairs(adhoc_folders) do
            table.insert(result, af)
        end
        return result
    end

    -- Sync effective scan folders to plugin instance for _checkRequirements()
    local function syncLibraryState()
        if plugin then
            local folders = getEffectiveScanFolders()
            -- every pick is kept, the empty one included: an empty pick means
            -- no list, never the permanent folders (2026-10-20)
            plugin._session_scan_folders = folders
        end
    end

    -- Library folder management popup: enable/disable permanent folders, add/remove ad-hoc
    local library_folder_dialog  -- forward declaration
    local function showLibraryFolderPopup()
        local ButtonDialog = require("ui/widget/buttondialog")
        configuration.features._session_library = configuration.features._session_library or {}
        local session_state = configuration.features._session_library
        session_state.disabled_folders = session_state.disabled_folders or {}
        session_state.adhoc_folders = session_state.adhoc_folders or {}

        local perm_features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        local perm_folders = perm_features.library_scan_folders or {}
        local menu_buttons = {}

        -- Permanent folders with checkmarks
        for _idx, folder_path in ipairs(perm_folders) do
            local display = folder_path:match("([^/]+)$") or folder_path
            local is_enabled = not session_state.disabled_folders[folder_path]
            table.insert(menu_buttons, {{
                text = (is_enabled and "\u{2611} " or "\u{2610} ") .. display,
                callback = function()
                    UIManager:close(library_folder_dialog)
                    if is_enabled then
                        session_state.disabled_folders[folder_path] = true
                    else
                        session_state.disabled_folders[folder_path] = nil
                    end
                    syncLibraryState()
                    refreshInputDialog()
                end,
                hold_callback = function()
                    UIManager:show(InfoMessage:new{
                        text = folder_path,
                        timeout = 5,
                    })
                end,
            }})
        end

        -- Ad-hoc folders with checkmarks (unchecking removes)
        for idx, folder_path in ipairs(session_state.adhoc_folders) do
            local display = folder_path:match("([^/]+)$") or folder_path
            table.insert(menu_buttons, {{
                text = "\u{2611} " .. display .. " ·",
                callback = function()
                    UIManager:close(library_folder_dialog)
                    table.remove(session_state.adhoc_folders, idx)
                    syncLibraryState()
                    refreshInputDialog()
                end,
                hold_callback = function()
                    UIManager:show(InfoMessage:new{
                        text = T(_("%1\n\n(Session folder: uncheck to remove)"), folder_path),
                        timeout = 5,
                    })
                end,
            }})
        end

        -- Folders added on the fly before (here or in a run's folder window),
        -- offered again unticked; a tap adds one for this dialog
        local listed = {}
        for _idx, p in ipairs(perm_folders) do listed[p] = true end
        for _idx, p in ipairs(session_state.adhoc_folders) do listed[p] = true end
        for _idx, folder_path in ipairs(require("koassistant.ui.data_access").recentFolders(plugin)) do
            if not listed[folder_path] then
                table.insert(menu_buttons, {{
                    text = "\u{2610} " .. (folder_path:match("([^/]+)$") or folder_path),
                    callback = function()
                        UIManager:close(library_folder_dialog)
                        table.insert(session_state.adhoc_folders, folder_path)
                        syncLibraryState()
                        refreshInputDialog()
                    end,
                    hold_callback = function()
                        UIManager:show(InfoMessage:new{ text = folder_path, timeout = 5 })
                    end,
                }})
            end
        end

        -- Add Folder button
        table.insert(menu_buttons, {{
            text = _("+ Add Folder…"),
            callback = function()
                UIManager:close(library_folder_dialog)
                local PathChooser = require("ui/widget/pathchooser")
                local Device = require("device")
                local DataStorage = require("datastorage")
                local start_path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
                local path_chooser = PathChooser:new{
                    title = _("Add Library Folder"),
                    path = start_path,
                    select_directory = true,
                    select_file = false,
                    onConfirm = function(selected_path)
                        -- Check if already in permanent or ad-hoc
                        for _idx2, pf in ipairs(perm_folders) do
                            if pf == selected_path then
                                -- Re-enable if disabled
                                session_state.disabled_folders[selected_path] = nil
                                syncLibraryState()
                                refreshInputDialog()
                                return
                            end
                        end
                        for _idx2, af in ipairs(session_state.adhoc_folders) do
                            if af == selected_path then
                                UIManager:show(InfoMessage:new{
                                    text = T(_("Folder already added:\n%1"), selected_path),
                                    timeout = 3,
                                })
                                return
                            end
                        end
                        table.insert(session_state.adhoc_folders, selected_path)
                        require("koassistant.ui.data_access").rememberFolder(plugin, selected_path)
                        syncLibraryState()
                        refreshInputDialog()
                    end,
                }
                UIManager:show(path_chooser)
            end,
        }})

        local effective = getEffectiveScanFolders()
        library_folder_dialog = ButtonDialog:new{
            title = T(_("Scan Folders (%1 active)"), #effective),
            buttons = menu_buttons,
        }
        UIManager:show(library_folder_dialog)
    end

    local function showAddBooksMenu()
        local ButtonDialog = require("ui/widget/buttondialog")
        local books = configuration and configuration.features and configuration.features.books_info
        local book_count = books and #books or 0
        local menu_buttons = {}

        -- View/Edit existing items (when items are selected)
        if book_count > 0 then
            table.insert(menu_buttons, {{
                text = T(_("View/Edit Items (%1)"), book_count),
                callback = function()
                    UIManager:close(add_books_dialog)
                    showSelectedBooksEditor()
                end,
            }})
        end

        -- Status presets: history + DocSettings, always available (no scanner needed)
        local function addStatusPreset(label, status_filter)
            table.insert(menu_buttons, {{
                text = label,
                callback = function()
                    UIManager:close(add_books_dialog)
                    local new_books = getBooksFromHistory(status_filter)
                    if not new_books then
                        UIManager:show(InfoMessage:new{
                            text = _("Reading history unavailable."),
                            timeout = 2,
                        })
                        return
                    end
                    if #new_books == 0 then
                        UIManager:show(InfoMessage:new{
                            text = T(_("No %1 books found in history."), label:lower()),
                            timeout = 2,
                        })
                        return
                    end
                    local added = mergeBooks(new_books)
                    if added == 0 then
                        UIManager:show(InfoMessage:new{
                            text = T(_("All %1 already selected."), #new_books),
                            timeout = 2,
                        })
                        return
                    end
                    refreshInputDialog()
                end,
            }})
        end
        addStatusPreset(_("Currently Reading"), "reading")
        addStatusPreset(_("Recently Finished"), "complete")
        addStatusPreset(_("On Hold"), "abandoned")

        -- Last 5 from History (no status filter, just recency)
        table.insert(menu_buttons, {{
            text = _("Last 5 from History"),
            callback = function()
                UIManager:close(add_books_dialog)
                local new_books = getBooksFromHistory(nil, 5)
                if not new_books then
                    UIManager:show(InfoMessage:new{
                        text = _("Reading history unavailable."),
                        timeout = 2,
                    })
                    return
                end
                if #new_books == 0 then
                    UIManager:show(InfoMessage:new{
                        text = _("No books found in history."),
                        timeout = 2,
                    })
                    return
                end
                local added = mergeBooks(new_books)
                if added == 0 then
                    UIManager:show(InfoMessage:new{
                        text = T(_("All %1 already selected."), #new_books),
                        timeout = 2,
                    })
                    return
                end
                refreshInputDialog()
            end,
        }})

        -- From a group (item 48(f)(i)): a group's members as a selection source
        local all_groups = require("koassistant.books.book_groups").all()
        if #all_groups > 0 then
            table.insert(menu_buttons, {{
                text = _("From a Group…"),
                callback = function()
                    UIManager:close(add_books_dialog)
                    local group_dialog
                    local group_rows = {}
                    for _idx, g in ipairs(all_groups) do
                        local captured = g
                        group_rows[#group_rows + 1] = {{
                            text = T(_("%1 (%2 books)"), captured.name, #captured.books),
                            align = "left",
                            callback = function()
                                UIManager:close(group_dialog)
                                -- (its folder may hold books that came since: B105)
                                require("koassistant.books.group_sync").look(captured.id,
                                    { plugin = plugin, ui = ui_instance })
                                local new_books = require("koassistant.books.book_groups")
                                    .booksInfoFor(require("koassistant.books.book_groups").byId(captured.id)
                                        or captured, ui_instance)
                                if #new_books == 0 then
                                    UIManager:show(InfoMessage:new{
                                        text = _("No books from this group are available on this device."),
                                        timeout = 2,
                                    })
                                    return
                                end
                                local added = mergeBooks(new_books)
                                if added == 0 then
                                    UIManager:show(InfoMessage:new{
                                        text = T(_("All %1 already selected."), #new_books),
                                        timeout = 2,
                                    })
                                    return
                                end
                                refreshInputDialog()
                            end,
                        }}
                    end
                    group_dialog = ButtonDialog:new{
                        title = _("Add books from a group"),
                        buttons = group_rows,
                    }
                    UIManager:show(group_dialog)
                end,
            }})
        end

        -- Browse History (opens BookPicker with full filter/search UI)
        table.insert(menu_buttons, {{
            text = _("Browse History…"),
            callback = function()
                UIManager:close(add_books_dialog)
                -- Close input dialog to prevent event leaks (is_always_active)
                if input_dialog then UIManager:close(input_dialog) end
                local BookPicker = require("koassistant.ui.book_picker")
                BookPicker:show({
                    on_close = function()
                        refreshInputDialog()
                    end,
                    on_confirm = function(selected_files)
                        local DocSettings = require("docsettings")
                        local new_books = {}
                        for file, _v in pairs(selected_files) do
                            local title = nil
                            local author = ""
                            local ds = DocSettings:open(file)
                            local doc_props = SafeDocSettings.overlayCustomProps(ds:readSetting("doc_props"), file)
                            if doc_props then
                                local dt = doc_props.display_title or doc_props.title
                                if dt and dt ~= "" then title = dt end
                                if doc_props.authors and doc_props.authors ~= "" then
                                    author = doc_props.authors:gsub("\n", ", ")
                                end
                            end
                            if not title then
                                title = file:match("([^/]+)%.[^%.]+$") or file
                            end
                            table.insert(new_books, {
                                title = title,
                                authors = author,
                                file = file,
                            })
                        end
                        mergeBooks(new_books)
                        refreshInputDialog()
                    end,
                })
            end,
        }})

        -- Browse Folder: open BookPicker with folder source for cherry-picking
        table.insert(menu_buttons, {{
            text = _("Browse Folder…"),
            callback = function()
                UIManager:close(add_books_dialog)
                -- Close input dialog to prevent event leaks (is_always_active)
                if input_dialog then UIManager:close(input_dialog) end
                local PathChooser = require("ui/widget/pathchooser")
                local Device = require("device")
                local DataStorage = require("datastorage")
                local start_path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
                local folder_confirmed = false
                local path_chooser = PathChooser:new{
                    title = _("Select Folder"),
                    path = start_path,
                    select_directory = true,
                    select_file = false,
                    onConfirm = function(selected_path)
                        folder_confirmed = true
                        local BookPicker = require("koassistant.ui.book_picker")
                        BookPicker:show({
                            initial_source = selected_path,
                            on_close = function()
                                refreshInputDialog()
                            end,
                            on_confirm = function(selected_files)
                                local DocSettings = require("docsettings")
                                local new_books = {}
                                for file, _v in pairs(selected_files) do
                                    local title = nil
                                    local author = ""
                                    local ds = DocSettings:open(file)
                                    local doc_props = SafeDocSettings.overlayCustomProps(ds:readSetting("doc_props"), file)
                                    if doc_props then
                                        local dt = doc_props.display_title or doc_props.title
                                        if dt and dt ~= "" then title = dt end
                                        if doc_props.authors and doc_props.authors ~= "" then
                                            author = doc_props.authors:gsub("\n", ", ")
                                        end
                                    end
                                    if not title then
                                        title = file:match("([^/]+)%.[^%.]+$") or file
                                    end
                                    table.insert(new_books, {
                                        title = title,
                                        authors = author,
                                        file = file,
                                    })
                                end
                                mergeBooks(new_books)
                                refreshInputDialog()
                            end,
                        })
                    end,
                }
                path_chooser.close_callback = function()
                    if not folder_confirmed then
                        refreshInputDialog()
                    end
                end
                UIManager:show(path_chooser)
            end,
        }})

        -- Clear Selection (only if books are selected)
        if book_count > 0 then
            table.insert(menu_buttons, {{
                text = _("Clear Selection"),
                callback = function()
                    UIManager:close(add_books_dialog)
                    configuration.features = configuration.features or {}
                    configuration.features.books_info = nil
                    configuration.features.book_context = nil
                    configuration.features.book_metadata = nil
                    configuration.features._group_launch = nil
                    refreshInputDialog()
                end,
            }})
        end

        add_books_dialog = ButtonDialog:new{
            title = book_count > 0
                and T(book_count == 1 and _("%1 item selected") or _("%1 items selected"), book_count)
                or _("Add Items"),
            buttons = menu_buttons,
        }
        UIManager:show(add_books_dialog)
    end

    -- Library context: view and remove selected books
    -- Rebuilds book_context after removal; reopens itself unless list is emptied
    showSelectedBooksEditor = function()
        local books = configuration and configuration.features and configuration.features.books_info
        if not books or #books == 0 then return end

        local ButtonDialog = require("ui/widget/buttondialog")
        local editor_dialog
        local menu_buttons = {}

        -- Helper: rebuild book_context from current books_info
        local function rebuildBookContext()
            local current = configuration.features.books_info
            if not current or #current == 0 then
                configuration.features.books_info = nil
                configuration.features.book_context = nil
                configuration.features.book_metadata = nil
                return
            end
            local parts = {}
            for i, b in ipairs(current) do
                if b.authors and b.authors ~= "" then
                    table.insert(parts, string.format('%d. "%s" by %s', i, b.title, b.authors))
                else
                    table.insert(parts, string.format('%d. "%s"', i, b.title))
                end
            end
            configuration.features.book_context = string.format(
                "Selected %d books:\n\n%s", #current, table.concat(parts, "\n"))
            configuration.features.book_metadata = {
                title = current[1].title,
                author = current[1].authors or "",
            }
        end

        for idx, book in ipairs(books) do
            local label = book.authors and book.authors ~= ""
                and string.format('"%s" by %s', book.title, book.authors)
                or string.format('"%s"', book.title)
            table.insert(menu_buttons, {{
                text = label,
                callback = function()
                    UIManager:close(editor_dialog)
                    table.remove(books, idx)
                    rebuildBookContext()
                    if books and #books > 0 then
                        -- Reopen editor with updated list
                        showSelectedBooksEditor()
                    else
                        refreshInputDialog()
                    end
                end,
            }})
        end

        table.insert(menu_buttons, {{
            text = _("Clear All"),
            callback = function()
                UIManager:close(editor_dialog)
                configuration.features = configuration.features or {}
                configuration.features.books_info = nil
                configuration.features.book_context = nil
                configuration.features.book_metadata = nil
                refreshInputDialog()
            end,
        }})

        table.insert(menu_buttons, {{
            text = _("Done"),
            callback = function()
                UIManager:close(editor_dialog)
                refreshInputDialog()
            end,
        }})

        editor_dialog = ButtonDialog:new{
            title = T(#books == 1 and _("%1 item selected: tap to remove") or _("%1 items selected: tap to remove"), #books),
            buttons = menu_buttons,
            -- A tap outside is Done: the input dialog shows the new count (B360)
            tap_close_callback = function() refreshInputDialog() end,
        }
        UIManager:show(editor_dialog)
    end

    -- Build all input dialog buttons (called on init and on refresh via reinit)
    -- Library scan state: computed here (outer scope) so both buildInputDialogButtons and hint text can use it
    -- Settings come from plugin.settings (KOReader settings system), not configuration.features
    local settings_features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    -- The library rows are offered unless the book list is Never (B395 slice 2):
    -- on Ask the run asks, and the Send asks before it reads the folders
    local library_toggle_on = require("koassistant.request.privacy_gates").usable("book_list",
        { features = settings_features, provider = configuration and configuration.provider })
    local has_session_scan = plugin and plugin._session_scan_folders and #plugin._session_scan_folders > 0
    local has_permanent_folders = settings_features.library_scan_folders and #settings_features.library_scan_folders > 0
    -- the scan actions need a folder ticked in this dialog's Library Scan ▾
    -- (its pick, else the default scan folders): in the library dialog the
    -- folders are picked before the action (round 2, 2026-10-20)
    local library_scan_available = library_toggle_on
        and #require("koassistant.ui.data_access").scanFolders(plugin, true, {}) > 0

    local has_more_actions = false  -- Set by buildInputDialogButtons, read by gear menu
    local buildInputDialogButtons
    buildInputDialogButtons = function()
        -- The marks' state for this window's buttons (ActionService
        -- .getActionDisplayText): what a tap here runs with, read from the
        -- chips. Web: the SESSION Web chip (which nil-flag actions follow).
        -- The book: a tap on an action that can search it opens the source
        -- popup, which offers the text and the search: the button shows both.
        -- The Text chip has no say, there or here: it is for what is typed.
        local can_search = ConfigHelper:supportsWebSearch(configuration) == true
        local indicator_opts = {
            -- (and only where this provider can search: where the Web chip
            -- reads "N/A" no button says it searches)
            effective_web_search = session_web_search == true and can_search,
            web_supported = can_search,
            -- A9 (b) verify round: hide an ACCEPTING action's follows-default
            -- web mark when the ⚡ preset would strip web from its send — the chip
            -- label describes the freeform posture, the button badge the action
            quick_web_strip = require("koassistant.ui.dialogs").quickPresetForces("web",
                configuration.features._session_quick_answer == true,
                configuration.features),
            -- the same for book tools (R4), and the ⚡ mark on the actions that
            -- take Quick while the chip is on (the maintainer 2026-10-20)
            quick_tools_strip = require("koassistant.ui.dialogs").quickPresetForces("tools",
                configuration.features._session_quick_answer == true,
                configuration.features),
            quick_on = configuration.features._session_quick_answer == true,
            -- Whether a run started here can search the book (defaultSource's
            -- `search`, the place's half): a tool-capable model, the open
            -- book, the book's text not Never (on Ask the run asks first;
            -- B479). The action's half is the marks' own
            -- (ActionService.offersBookSearch).
            book_search = BookToolRunner.smartRetrievalAllowed(configuration, ui_instance, { offer = true }) == true,
            -- the kinds Privacy & Data holds back (Never) for this window's
            -- book and the provider its sends go to (a pending model pick
            -- included, as the Send's own consent check reads it); a library
            -- or a general chat has no book of its own
            usable = ActionServiceModule.usableKinds(configuration.features,
                require("koassistant.ui.dialogs").effectiveDispatchProvider(
                    configuration.features, nil, configuration.provider),
                (not is_general_context and not is_library_context)
                    and { path = document_path, ui = ui_instance } or nil),
        }
        -- Whether this window's book is handled as research, as a run started
        -- here reads it (a general or a library chat is about no book), and whether a tap
        -- here can open the scope and source popup: both can make an action
        -- that never searches follow the Web chip
        if not is_general_context and not is_library_context then
            local cf = configuration.features
            indicator_opts.research = ActionServiceModule.researchOf(doc_settings, cf,
                cf.book_metadata and cf.book_metadata.doi)
            if cf.is_book_context then
                local open_file = ui_instance and ui_instance.document and ui_instance.document.file
                indicator_opts.can_pick_source = SafeDocSettings.samePath(open_file, document_path)
            else
                indicator_opts.can_pick_source = require("koassistant.ui.dialogs").opensSourcePicker(
                    { source_selection = true, use_book_text = true }, cf, ui_instance)
                -- (an action whose source the reader keeps: on the model and
                -- the Quick chip as this window has them)
                indicator_opts.kept_source = function(action)
                    return require("koassistant.ui.kept_source").tapSource({
                        action = action, config = configuration, ui = ui_instance, plugin = plugin,
                        from_window = { state = { _quick_answer_active = indicator_opts.quick_on,
                            _model_override_active = cf._session_model } },
                    }, session_spoiler_free)
                end
                -- (what stands on the Scope button goes along; the page is no text of
                -- the book's in the marks' sense)
                indicator_opts.text_along = function(action)
                    local pick = cf._session_scope
                    return pick and pick.kind ~= "page" and BookSettings.passageOfOpenBook(cf, ui_instance)
                        and not cf._xray_context_prefix and require("koassistant.ui.book_part").takes(action)
                end
            end
        end
        -- Session chips (book_scoped_controls_plan.md §4): [Domain][Web][Tools][Scope]
        -- [Spoiler], the ones the reader shows, in the reader's order (gear menu →
        -- "Toolbar Buttons…"), replacing the old checkbox pile + top-row Web/Domain
        -- buttons. Binary chips toggle their SESSION value on tap and open the
        -- scope-aware defaults picker (For this book / Global) on hold. Chips render
        -- compact (smaller font); Send is a button of the same row.
        local chips_book_or_highlight = not is_general_context and not is_library_context
        -- The buttons this window shows, by their ids (filled below)
        local on_row = {}
        local chip_defs = {
            domain = function()
                -- Just the active domain name (the emoji or the word "Domain" replaces
                -- the old "Domain: X" prefix — maintainer 2026-07-12). 🏛️ matches the
                -- Quick Settings domain chip.
                -- Research indicator v2 (maintainer 2026-08-12): FRONT-positioned —
                -- chips truncate at the END, so the v1 suffix clipped behind any
                -- active domain. Emoji mode SWAPS the leading 🏛️ for 🔬 (zero width,
                -- reads as a mode flip); text mode prefixes "(research)" and lets the
                -- NAME truncate instead — research-on is the exceptional state, and
                -- the full name is one tap away. It follows the text's Type (Paper) or
                -- its DOI, as a Send from here does; the selector this chip opens has
                -- the Type's row, so the marker sits on its own entry point and
                -- refreshes with it.
                local has_domain = (book_domain_id or selected_domain) and book_domain_id ~= "_none"
                local research_on = doc_settings ~= nil and chips_book_or_highlight
                    and require("koassistant.books.book_settings").resolveResearch(doc_settings, configuration.features)
                -- (one the Quick preset leaves out, Skip domain lens, reads as
                -- none, with the asterisk: B1052)
                local QuickPreset = require("koassistant.request.quick_preset")
                local _kept, left_out = QuickPreset.shown("domain", has_domain and true or false,
                    configuration.features._session_quick_answer, configuration.features)
                local label
                if enable_emoji then
                    label = (research_on and "\u{1F52C} " or "\u{1F3DB}\u{FE0F} ")
                        .. (left_out and _("None") or getDomainDisplayName(true))
                else
                    label = has_domain and not left_out and getDomainDisplayName(true) or _("Domain")
                    if research_on then
                        label = _("(research)") .. " " .. label
                    end
                end
                return {
                    text = QuickPreset.signed(label, left_out),
                    opens_menu = true,
                    callback = function()
                        showDomainSelector(QuickPreset.note(left_out))
                    end,
                }
            end,
            web_search = function()
                local web_text, web_by_quick = getWebToggleText()
                return {
                    text = web_text,
                    callback = function()
                        -- Gate: unsupported providers can't search — explain instead of toggling
                        if not ConfigHelper:supportsWebSearch(configuration) then
                            UIManager:show(InfoMessage:new{
                                text = T(_("Web search isn't currently available for %1.\n\nSupported providers: %2."),
                                    configuration.provider or _("this provider"),
                                    ConfigHelper:getWebSearchProvidersLabel()),
                            })
                            return
                        end
                        -- Pin-beats-preset (b): the tap flips the EFFECTIVE state
                        -- (an untouched facet reads OFF while Quick holds it), and
                        -- the touch is the pin — this chat's chip beats the preset.
                        local qf = configuration.features
                        local eff = session_web_search
                        if require("koassistant.ui.dialogs")
                                .quickPresetForces("web", qf._session_quick_answer, qf) then
                            eff = false
                        end
                        -- (with a provider that cannot do both in one answer, this may take
                        -- the search of the text away: the line below says so)
                        local text_before = has_open_book and chips_book_or_highlight and not is_xray_chat
                            and not require("koassistant.ui.book_part").goesAlong(qf)
                            and BookToolRunner.inWindow(configuration, ui_instance, session_book_tools, session_web_search)
                        session_web_search = not eff
                        qf._session_web_touched = true
                        local text_gone = text_before and BookToolRunner.offForWeb(text_before,
                            BookToolRunner.inWindow(configuration, ui_instance, session_book_tools, session_web_search))
                        -- Refresh FIRST so the toast paints above the reopened dialog
                        refreshInputDialog()
                        if text_gone then
                            UIManager:show(require("ui/widget/notification"):new{ text = text_gone, timeout = 4 })
                        elseif qf._session_quick_answer and qf.quick_preset_web_off ~= false
                            and session_web_search then
                            UIManager:show(require("ui/widget/notification"):new{
                                text = _("Web search on (overrides Quick preset)"),
                            })
                        end
                    end,
                    hold_callback = function()
                        -- A general/library chat has no book subject even when a book is
                        -- open in the reader: withhold ui/document_path so the picker offers
                        -- Global only (no bogus "For this book" — and no per-book Search-depth
                        -- row — for an unrelated open book).
                        BookSettings.showChatDefault("web", {
                            plugin = plugin,
                            ui = chips_book_or_highlight and ui_instance or nil,
                            document_path = chips_book_or_highlight and document_path or nil,
                            provider = configuration.provider,
                            note = require("koassistant.request.quick_preset").note(web_by_quick),
                            -- A pick re-seeds the chip: a nil session value skips
                            -- the refresh marshal, so the reopened dialog
                            -- re-derives it from disk (device 2026-08-05:
                            -- hold-picker changes didn't reach the chip until a
                            -- fresh dialog). A look leaves this chat's own tap.
                            on_close = function(change)
                                if change and change.on ~= nil then
                                    session_web_search = nil
                                    -- Back to defaults = the pin dissolves too
                                    configuration.features._session_web_touched = nil
                                end
                                refreshInputDialog()
                            end,
                        })
                    end,
                }
            end,
            book_tools = function()
                -- Book contexts only (needs an open book) — those are STRUCTURAL hides.
                -- Otherwise ALWAYS visible like the Web chip (maintainer 2026-07-12):
                -- "N/A" when the session can't run tools (tap explains why), a locked
                -- OFF when the posture master switch is off (tap points at the picker).
                if not (chips_book_or_highlight and has_open_book) then
                    return nil
                end
                if is_xray_chat then
                    -- POLICY exclusion (tools are off in X-Ray chat by design), not a
                    -- structural one — gray with reason instead of hiding, matching the
                    -- capability/consent N/A pattern (maintainer 2026-07-16). Enabling
                    -- same-book tools here is a deferred controls-parity decision
                    -- (tools_ux_plan.md revisit note).
                    local function explainXray()
                        UIManager:show(InfoMessage:new{ text = BookToolRunner.unavailableText("xray") })
                    end
                    return {
                        text = BookToolRunner.buttonLabel(nil, enable_emoji),
                        callback = explainXray,
                        hold_callback = explainXray,
                    }
                end
                -- What the next message does, where it goes (offered while book text is on Ask)
                local search = BookToolRunner.inWindow(configuration, ui_instance, session_book_tools, session_web_search)
                local eligible, reason = search.eligible, search.reason
                local goes_along = require("koassistant.ui.book_part").goesAlong(configuration.features)
                local function holdPicker()
                    local note
                    if eligible and not goes_along then
                        note = require("koassistant.request.quick_preset").note(search.by_quick)
                            or BookToolRunner.heldNote(search.held)
                    end
                    BookSettings.showChatDefault("text", {
                        plugin = plugin, ui = ui_instance, document_path = document_path,
                        note = note,
                        -- Same re-seed as the Web chip: picker changes reach the chip
                        on_close = function(change)
                            if change and change.on ~= nil then
                                session_book_tools = nil
                                -- Back to defaults = the pin dissolves too
                                configuration.features._session_tools_touched = nil
                            end
                            refreshInputDialog()
                        end,
                    })
                end
                if not eligible then
                    return {
                        text = BookToolRunner.buttonLabel(nil, enable_emoji),
                        callback = function()
                            UIManager:show(InfoMessage:new{
                                text = BookToolRunner.unavailableText(reason, configuration.provider),
                            })
                        end,
                        hold_callback = holdPicker,
                    }
                end
                if goes_along then
                    -- A part of the text goes with the message already: a search is
                    -- redundant for that send (chip wins, flexible_scope_plan.md §4;
                    -- covers the highlight facet's "Also send" pick too since
                    -- 2026-08-17, and an attached one). Gray with reason, like the
                    -- other policy exclusions.
                    return {
                        text = BookToolRunner.buttonLabel(nil, enable_emoji),
                        callback = function()
                            UIManager:show(InfoMessage:new{ text = BookToolRunner.unavailableText(goes_along) })
                        end,
                        hold_callback = holdPicker,
                    }
                end
                -- Effective state under Quick (A9 sitting 2026-08-17, pin (b)):
                -- untouched + preset component on = reads OFF, with the asterisk
                -- (B1052); touched = the pin.
                return {
                    text = require("koassistant.request.quick_preset").signed(
                        BookToolRunner.buttonLabel(search.on, enable_emoji), search.by_quick),
                    callback = function()
                        -- Pin-beats-preset (b): flip the EFFECTIVE state, touch = pin
                        local qf = configuration.features
                        session_book_tools = not search.on
                        qf._session_tools_touched = true
                        -- Refresh FIRST so the toast paints above the reopened dialog
                        refreshInputDialog()
                        if qf._session_quick_answer and qf.quick_preset_tools_off ~= false
                            and session_book_tools then
                            UIManager:show(require("ui/widget/notification"):new{
                                text = _("Text search on (overrides Quick preset)"),
                            })
                        end
                    end,
                    hold_callback = holdPicker,
                }
            end,
            quick = function()
                -- Quick chip (controls_parity_plan.md §2/§9 — #86): tap toggles the
                -- Quick Answer posture for this chat (concise · reasoning off ·
                -- web/tools off); hold opens the book/global DEFAULT picker with a
                -- "Preset settings…" row on top (Web/Tools-chip shape — the
                -- one-shot session reasoning/model menu retired 2026-08-11,
                -- maintainer: crowded, the preset covers it; on-the-fly picks
                -- move to the future per-action hold callbacks). State is
                -- CONFIG-RESIDENT (_session_quick_answer — 60-upvalue cap),
                -- consumed at dispatch via the *_active transients; a fresh
                -- dialog open clears it (scope-chip lifecycle).
                local qf = configuration.features
                local qa_on = qf._session_quick_answer == true
                local label
                if enable_emoji then
                    label = "\u{26A1} " .. (qa_on and _("ON") or _("OFF"))
                else
                    label = qa_on and _("Quick ON") or _("Quick")
                end
                return {
                    text = label,
                    callback = function()
                        -- A9 sitting 2026-08-17: the tap also tells the reader what
                        -- visibly changed (maintainer: short conditional toast).
                        -- Turning ON starts a FRESH preset application — pins form
                        -- from touches made WHILE Quick is on (option (b)), so
                        -- stale touch marks clear first. Chip labels recompute to
                        -- effective state on the refresh; values are not mutated.
                        -- (qf = the chip def's configuration.features local.)
                        local turning_on = not qa_on
                        local supports_web = ConfigHelper:supportsWebSearch(configuration)
                        -- Tools may only be NAMED in the toast when they could
                        -- actually flip: chip present AND session-eligible AND no part
                        -- of the text forcing them off (A9 (b) verify round — the
                        -- consent/provider N/A states made the toast overclaim)
                        local tools_present = chips_book_or_highlight and has_open_book
                            and not is_xray_chat and not require("koassistant.ui.book_part").goesAlong(qf)
                        -- (whether Text is on without Quick, or with it)
                        local text_on = false
                        if tools_present then
                            local was_quick = qf._session_quick_answer
                            qf._session_quick_answer = nil
                            local plain = BookToolRunner.inWindow(configuration, ui_instance,
                                session_book_tools, session_web_search)
                            qf._session_quick_answer = was_quick
                            text_on = plain.eligible and plain.on
                        end
                        local msg
                        if turning_on then
                            qf._session_web_touched = nil
                            qf._session_tools_touched = nil
                            local web_flips = qf.quick_preset_web_off ~= false
                                and session_web_search == true and supports_web
                            local tools_flips = qf.quick_preset_tools_off ~= false and text_on
                            if web_flips and tools_flips then
                                msg = _("Web and text search off*, but not for every action")
                            elseif web_flips then
                                msg = _("Web search off*, but not for every action")
                            elseif tools_flips then
                                msg = _("Text search off*, but not for every action")
                            end
                        else
                            -- Quick just turned OFF: was the preset holding the
                            -- facet? (quick_on=true names that prior state)
                            local QPF = require("koassistant.ui.dialogs").quickPresetForces
                            local web_back = QPF("web", true, qf)
                                and session_web_search == true and supports_web
                            local tools_back = QPF("tools", true, qf) and text_on
                            if web_back and tools_back then
                                msg = _("Quick answer off: web search and text search back on")
                            elseif web_back then
                                msg = _("Quick answer off: web search back on")
                            elseif tools_back then
                                msg = _("Quick answer off: text search back on")
                            end
                        end
                        qf._session_quick_answer = turning_on or nil
                        -- Refresh FIRST so the toast paints above the reopened dialog
                        refreshInputDialog()
                        if msg then
                            UIManager:show(require("ui/widget/notification"):new{ text = msg })
                        end
                    end,
                    hold_callback = function()
                        -- Same book-subject gate as the Web chip: in general/library
                        -- the picker targets Global only, never an unrelated open
                        -- book. A pick re-seeds the chip from the default it
                        -- changed — spoiler/web-chip parity.
                        BookSettings.showChatDefault("quick", {
                            plugin = plugin,
                            ui = chips_book_or_highlight and ui_instance or nil,
                            document_path = chips_book_or_highlight and document_path or nil,
                            preset_settings = function(chain_close)
                                -- Runtime self-require: a direct file-local ref would
                                -- add an upvalue to buildInputDialogButtons, which
                                -- sits AT LuaJIT's 60-upvalue cap.
                                require("koassistant.ui.dialogs").showQuickPresetEditor({
                                    plugin = plugin,
                                    on_close = chain_close,
                                })
                            end,
                            on_close = function(change)
                                if change and change.on ~= nil then
                                    local qa_ds = BookSettings.quickDefaultSettings(
                                        configuration.features, ui_instance)
                                    local was_on = configuration.features._session_quick_answer == true
                                    local now_on = BookSettings.resolveQuickAnswerDefault(qa_ds,
                                        configuration.features) and true or nil
                                    if now_on and not was_on then
                                        -- OFF->ON through the picker = the same fresh
                                        -- preset application as the tap path (A9 (b)
                                        -- verify round): stale pre-Quick touches must
                                        -- not ride in as pins
                                        configuration.features._session_web_touched = nil
                                        configuration.features._session_tools_touched = nil
                                    end
                                    configuration.features._session_quick_answer = now_on
                                end
                                refreshInputDialog()
                            end,
                        })
                    end,
                }
            end,
            spoiler = function()
                if not chips_book_or_highlight then return nil end
                -- Shield + ON/OFF states the PROTECTION directly (maintainer 2026-08-16:
                -- now that the feature is named "Spoiler Protection" with the shield icon,
                -- the chip follows it; the old No-spoilers/Spoilers-OK outcome labels read
                -- inverted against the feature name). Emoji off: the shield of KOReader's
                -- symbols font (B1015: three words made this the row's widest button).
                local spoiler_state = (enable_emoji and "\u{1F6E1}\u{FE0F} " or "\u{F132} ")
                    .. (session_spoiler_free and _("ON") or _("OFF"))
                return {
                    text = spoiler_state,
                    callback = function()
                        session_spoiler_free = not session_spoiler_free
                        refreshInputDialog()
                    end,
                    hold_callback = function()
                        BookSettings.showChatDefault("spoiler", {
                            plugin = plugin, ui = ui_instance, document_path = document_path,
                            -- Same re-seed as the Web chip: picker changes reach the chip
                            on_close = function(change)
                                if change and change.on ~= nil then session_spoiler_free = nil end
                                refreshInputDialog()
                            end,
                        })
                    end,
                }
            end,
            scope = function()
                -- Scope chip (flexible_scope_plan.md phase 3). Session-only (§7): seeds
                -- empty on every fresh open; survives refresh via _session_keep_scope.
                -- State is CONFIG-RESIDENT (_session_scope / _session_highlight_context —
                -- no dialog locals, 60-upvalue cap). Structural inapplicability hides the
                -- chip; consent problems explain at row level (Tools-chip pattern).
                -- A chat about text selected in a window (B824): how much of the
                -- WINDOW's text goes along, whatever book is open or none
                if configuration.features._window_chat then
                    return require("koassistant.ui.window_chat").chip(configuration, {
                        plugin = plugin, ui = ui_instance, path = document_path,
                        emoji = enable_emoji, refresh = refreshInputDialog })
                end
                if not (chips_book_or_highlight and has_open_book) then return nil end
                -- X-Ray chat: pseudo-selection — ambient context and book scope are both
                -- excluded there by design (structural, like the highlight branch's
                -- xray_context_prefix skip).
                if is_xray_chat then return nil end
                local feats = configuration.features
                local pick = feats._session_scope
                -- The list of what can go along (BookPart.show, the one of every
                -- window): this button's in a book's chat, the "Also send book
                -- text…" row's beside a selection, Attach's "Book text…"
                local function pickScope(on_left)
                    require("koassistant.ui.book_part").show({
                        plugin = plugin, ui = ui_instance, features = feats, path = document_path,
                        -- (a model picked for this chat, the Quick preset's: a
                        -- trusted provider has its own values, B970)
                        provider = require("koassistant.ui.dialogs").effectiveDispatchProvider(
                            feats, nil, configuration.provider),
                        protected = session_spoiler_free, current = feats._session_scope,
                        none = feats.is_book_context and _("No book text (metadata only)")
                            or _("No extra book text"),
                        -- (false = none, also where a part would go along by itself)
                        on_pick = function(part)
                            feats._session_scope, feats._session_ctx_label_stale = part or false, nil
                            refreshInputDialog()
                        end,
                        on_left = on_left,
                    })
                end
                local function openScope() pickScope() end
                -- (a picture of a word or a passage has its lines around it, one of
                -- anything else on the page nothing: the book's text alone, B085)
                local on_page = require("koassistant.request.pictures").passage(feats, highlighted_text)
                if feats.is_book_context or on_page and not on_page.around then
                    -- Book facet: pick a text range to attach to the sent message.
                    -- Label is a COUNT like the Attach chip (maintainer 2026-08-17):
                    -- the chip is too small for content names — tap shows the detail.
                    local label
                    if not pick then
                        label = enable_emoji and ("\u{1F3AF} " .. _("OFF")) or _("Scope")
                    else
                        label = enable_emoji and "\u{1F3AF} 1" or _("Scope (1)")
                    end
                    return { text = label, opens_menu = true, callback = openScope, pick_text = openScope,
                        -- Hold = what goes along by itself, for this book or for all; a
                        -- pick there counts in this window too
                        hold_callback = function()
                            BookSettings.showChatDefault("scope", {
                                plugin = plugin, ui = ui_instance, document_path = document_path,
                                on_close = function(change)
                                    if change and change.on ~= nil then feats._session_scope = nil end
                                    refreshInputDialog()
                                end,
                            })
                        end }
                elseif highlighted_text then
                    -- Highlight facet: session override of the ambient surrounding-context
                    -- mode (the deferred surrounding_context_plan.md step-3 control).
                    -- Applies to freeform Send AND dialog-launched nil-flag actions;
                    -- explicit per-action modes still win in effectiveSurroundingContextMode.
                    -- Label is a COUNT (maintainer 2026-08-17): the number reflects
                    -- what actually rides — ambient/default context counts, an
                    -- "Also send" book scope counts — OFF only when nothing does.
                    -- Tap shows the detail (the popup names mode and scope).
                    local mode = feats._session_highlight_context
                        or BookSettings.resolveHighlightContext(doc_settings, feats)
                    -- The text around the selection is a kind of the reader's
                    -- data (the text around what you tap): on Never, for this
                    -- book or for all books, none of it goes whatever the mode
                    -- says, so the chip counts none (B915; the window chat's
                    -- chip has the same rule, WindowChat.chip). On Ask it
                    -- counts: the Send asks. Judged for the provider the
                    -- Send's own gate names (a trusted one has its own value).
                    local function sendProvider()
                        return require("koassistant.ui.dialogs").effectiveDispatchProvider(
                            feats, nil, configuration.provider)
                    end
                    local function nearbyNever()
                        local Gates = require("koassistant.request.privacy_gates")
                        return not Gates.usable("nearby_text", Gates.context(feats,
                            sendProvider(), { path = document_path, ui = ui_instance }))
                    end
                    local count = 0
                    if (mode == "sentence" or mode == "paragraph" or mode == "characters")
                            and not nearbyNever() then
                        count = count + 1
                    end
                    if feats._session_scope then
                        count = count + 1
                    end
                    local label
                    if count == 0 then
                        label = enable_emoji and ("\u{1F3AF} " .. _("OFF")) or _("Ctx off")
                    else
                        label = enable_emoji and ("\u{1F3AF} " .. tostring(count))
                            or T(_("Ctx (%1)"), count)
                    end
                    local function pickMode()
                        local ButtonDialog = require("ui/widget/buttondialog")
                        local dialog
                        -- Re-resolved per (re)show: mode picks and dial taps
                        -- RE-SHOW this popup instead of closing it, so the
                        -- number appears the moment its mode is picked
                        -- (device round 6 — the separate Amount row was
                        -- invisible until the popup was reopened).
                        local cur_mode = feats._session_highlight_context
                            or BookSettings.resolveHighlightContext(doc_settings, feats)
                        local never = nearbyNever()
                        if never then cur_mode = "none" end
                        local function reshow()
                            UIManager:close(dialog)
                            pickMode()
                        end
                        local function setMode(m)
                            local function apply()
                                feats._session_highlight_context = m
                                -- Chip label shows the mode — refresh once at close
                                feats._session_ctx_label_stale = true
                                reshow()
                            end
                            if never and m ~= "none" then
                                -- Never stays Never: the pick says where it is
                                -- set, with the door to that screen (an answer
                                -- given for this run alone is asked again), as
                                -- WindowChat.pickContext does for a window's text
                                UIManager:close(dialog)
                                require("koassistant.ui.data_access").withAccess(plugin, nil, {
                                    features = feats, provider = sendProvider(),
                                    path = document_path, ui = ui_instance,
                                    kinds = { { kind = "nearby_text", required = true } },
                                    action_name = _("Chat/Action"),
                                    amounts = { nearby_text = _("the text around your selection") },
                                }, apply)
                                return
                            end
                            apply()
                        end
                        -- The picked numbered mode carries its count as a
                        -- companion button (maintainer design): tap cycles.
                        local function modeRow(m, row_label)
                            local row = { {
                                text = ((m == cur_mode) and "● " or "○ ") .. row_label,
                                callback = function() setMode(m) end,
                            } }
                            if m == cur_mode and m == "paragraph" then
                                local cur_n = tonumber(feats._session_ctx_paragraphs)
                                    or tonumber(feats.highlight_context_paragraphs) or 1
                                row[#row + 1] = {
                                    text = tostring(cur_n),
                                    callback = function()
                                        feats._session_ctx_paragraphs = cur_n >= 5 and 1 or cur_n + 1
                                        reshow()
                                    end,
                                }
                            elseif m == cur_mode and m == "characters" then
                                local cur_n = tonumber(feats._session_ctx_chars)
                                    or tonumber(feats.highlight_context_chars) or 100
                                row[#row + 1] = {
                                    text = tostring(cur_n),
                                    callback = function()
                                        feats._session_ctx_chars =
                                            ({ [100] = 250, [250] = 500, [500] = 1000, [1000] = 100 })[cur_n] or 100
                                        reshow()
                                    end,
                                }
                            end
                            return row
                        end
                        local rows = {
                            modeRow("none", _("Off")),
                            modeRow("sentence", _("Sentence")),
                            modeRow("paragraph", _("Paragraph")),
                            modeRow("characters", _("Characters")),
                        }
                        local cur_dir = feats._session_ctx_direction
                            or (feats.highlight_context_direction == "before" and "before" or "both")
                        table.insert(rows, {{
                            text = T(_("Direction: %1 (this chat)"),
                                cur_dir == "before" and _("Before only") or _("Both sides")),
                            callback = function()
                                feats._session_ctx_direction =
                                    (cur_dir == "before") and "both" or "before"
                                reshow()
                            end,
                        }})
                        -- Per-request spoiler clamp (round 7, maintainer: "is
                        -- there a principled reason why we cant have the
                        -- spoiler one on the tap?" — there isn't): shown while
                        -- the session is protected, cycles like the hold
                        -- picker's global row but only for this chat.
                        if session_spoiler_free then
                            local cur_lim = feats._session_ctx_spoiler_limit
                                or feats.spoiler_context_limit or "paragraph"
                            table.insert(rows, {{
                                text = T(_("Under spoiler protection: %1 (this chat)"),
                                    BookSettings.spoilerLimitLabel(cur_lim)),
                                callback = function()
                                    feats._session_ctx_spoiler_limit =
                                        ({ selection = "sentence", sentence = "paragraph",
                                           paragraph = "off", off = "selection" })[cur_lim] or "paragraph"
                                    reshow()
                                end,
                            }})
                        end
                        local function closeAndRefresh()
                            if feats._session_ctx_label_stale then
                                feats._session_ctx_label_stale = nil
                                refreshInputDialog()
                            end
                        end
                        -- "Also send" book scope (maintainer 2026-08-17, filing §3
                        -- item 4): highlight chats get the book-facet scope rows one
                        -- link away — the pick attaches a text range BESIDE the
                        -- selection at Send (same _session_scope, consent, spoiler
                        -- and size machinery).
                        do
                            local as_pick = feats._session_scope
                            table.insert(rows, {{
                                text = as_pick and T(_("Also send: %1"), require("koassistant.ui.book_part").nameOf(
                                        as_pick, ui_instance, feats))
                                    or _("Also send book text..."),
                                -- (the window is built again once that list is
                                -- left: before it, the new one and its keyboard
                                -- would stand over the list)
                                callback = function()
                                    UIManager:close(dialog)
                                    pickScope(closeAndRefresh)
                                end,
                            }})
                        end
                        table.insert(rows, {{ text = _("Close"),
                            callback = function()
                                UIManager:close(dialog)
                                closeAndRefresh()
                            end }})
                        dialog = ButtonDialog:new{
                            title = _("Context around the selection (for this chat)"),
                            buttons = rows,
                            tap_close_callback = closeAndRefresh,
                        }
                        UIManager:show(dialog)
                    end
                    return {
                        text = label,
                        opens_menu = true,
                        pick_text = openScope,
                        callback = pickMode,
                        -- Hold = persistent defaults (book/global), tap = session — the
                        -- established chip pattern.
                        hold_callback = function()
                            BookSettings.showHighlightContext({
                                plugin = plugin, ui = ui_instance, document_path = document_path,
                                on_close = function() refreshInputDialog() end,
                            })
                        end,
                    }
                end
                return nil
            end,
            attach = function()
                -- Attach chip (attach_plan.md v1): notebook, saved artifacts/chats,
                -- text files, free notes; its "Book text…" is the Scope button's own
                -- list where this window shows that one. Menu factored into the
                -- file-local showAttachMenu so the
                -- reply dialog reuses the SAME menu (koassistant_chatgptviewer);
                -- staged list is MODULE-RESIDENT in koassistant_attachments.
                -- Inline require, NOT a file-local reference: the enclosing chip
                -- closure sits at LuaJIT's 60-upvalue cap, and a direct reference
                -- to showAttachMenu/attachChipLabel would add two upvalues and
                -- break the whole-plugin load (runtime self-require pattern).
                local D = require("koassistant.ui.dialogs")
                local menu = D.showAttachMenu({
                    configuration = configuration,
                    ui = ui_instance,
                    document_path = document_path,
                    enable_emoji = enable_emoji,
                    chips_book_or_highlight = chips_book_or_highlight,
                    spoiler = session_spoiler_free,
                    scope_list = function()
                        return on_row.scope and on_row.scope.pick_text or on_row.hidden_scope
                    end,
                    on_change = refreshInputDialog,
                    plugin = plugin,
                    about = function()
                        local box = plugin and plugin.current_input_dialog
                        return highlighted_text, box and box:getInputText()
                    end,
                })
                return {
                    -- (counting what goes along by itself where no Scope button shows it)
                    text = D.attachChipLabel(enable_emoji, on_row.hidden_scope and 1),
                    opens_menu = true,
                    callback = menu.open,
                    hold_callback = function()
                        if require("koassistant.request.attachments").count() > 0 then
                            menu.manage()
                        else
                            menu.open()
                        end
                    end,
                }
            end,
        }

        -- Send (freeform chat with context)
        local send_button
        send_button = {
                text = enable_emoji and (_("Send") .. " ➤") or _("Send"),
                -- In library context, disable Send when there's nothing to chat about
                enabled = not (configuration.features.is_library_context
                    and not (library_toggle_on and (has_session_scan or has_permanent_folders))
                    and not (configuration.features.books_info and #configuration.features.books_info > 0)),
            callback = function()
                -- A long part of a PDF is read beside the screen (B956); a tap on
                -- the message leaves this window and what was typed as they are
                if configuration.features._session_scope
                        and require("koassistant.ui.waiting").overPages(ui_instance, send_button.callback) then
                    return
                end
                -- A pick from Send's long-press (B345 step 3), set just before this
                -- call: off the shared features at once, so no exit can leak it
                local send_rv = configuration.features._send_run_variant
                configuration.features._send_run_variant = nil
                -- Block empty sends where there is no selection to talk about: a
                -- book chat carries its book-context string as highlighted_text
                -- (B517), so the context flags decide, as the input context does
                local typed_text = input_dialog:getInputText()
                if (not typed_text or typed_text == "")
                        and (not highlighted_text or configuration.features.is_book_context
                            or configuration.features.is_general_context
                            or configuration.features.is_library_context) then
                    UIManager:show(InfoMessage:new{
                        text = _("Type a message first, or tap an action button."),
                        timeout = 2,
                    })
                    return
                end
                -- What is asked on the way would open beneath KOReader's keyboard,
                -- with its buttons behind it
                input_dialog:onCloseKeyboard()
                -- Session Scope pick (flexible_scope_plan.md phase 3): resolve into an
                -- attachable text block BEFORE closing the dialog, so a Cancel on the
                -- size warning — or an invalid pick — keeps the typed input intact.
                -- Inline requires on purpose (60-upvalue cap).
                local scope_block
                local scope_pick = configuration.features and configuration.features._session_scope
                -- The data question for this Send (B395 slice 2): the Scope chip's
                -- text or current page, the book tools' lookups, what is attached
                -- and the library's book list, asked once before anything
                -- is read; the allowance lives on this dialog's config for the chat
                -- and its replies. Inline requires only (60-upvalue cap).
                if not configuration.features._data_send_asked then
                    local da_kinds, da_amounts = {}, {}
                    if scope_pick and ui_instance and ui_instance.document then
                        local kind, amount = require("koassistant.ui.book_part").asked(
                            scope_pick, ui_instance, configuration.features)
                        -- (what goes along by itself is no condition: Continue without)
                        da_kinds[#da_kinds + 1] = scope_pick.standing and { kind = kind, required = false } or kind
                        da_amounts[kind] = amount
                    end
                    if ui_instance and ui_instance.document
                            and not xray_context_prefix
                            and not require("koassistant.ui.book_part").goesAlong(configuration.features)
                            -- (a search in two steps begins with the message; one that is part
                            -- of the answer asks when the AI first wants to look something up)
                            and require("koassistant.tools.book_tool_runner").inWindow(configuration,
                                ui_instance, session_book_tools, session_web_search).asks_first then
                        local passages = _("the passages it looks up in this book")
                        if da_amounts.book_text then
                            da_amounts.book_text = da_amounts.book_text .. "\n\u{2022} " .. passages
                        else
                            da_kinds[#da_kinds + 1] = "book_text"
                            da_amounts.book_text = passages
                        end
                    end
                    -- A chat about an X-Ray entry sends the entry: what its X-Ray
                    -- was built from is asked for here, where it goes out, never
                    -- to open this window (B839); Cancel keeps what was typed
                    do
                        local xr_kinds, xr_amounts = require("koassistant.ui.data_access").xrayChatKinds(
                            xray_context_prefix and highlighted_text and {
                                _xray_context_prefix = xray_context_prefix,
                                _window_chat = configuration.features._window_chat,
                                _xray_chat_kinds = configuration.features._xray_chat_kinds,
                                _xray_chat_highlights = configuration.features._xray_chat_highlights,
                            } or nil, nil, send_rv and send_rv.provider
                                or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                    configuration.features, nil, configuration.provider))
                        for _k, need in ipairs(xr_kinds or {}) do
                            da_kinds[#da_kinds + 1] = need
                            da_amounts[need.kind] = xr_amounts[need.kind]
                        end
                    end
                    -- The text around the selection (a highlight chat's ambient
                    -- context), optional: the Send goes on without it
                    local amb_w = configuration.features._selection_context_window
                    if highlighted_text and amb_w and amb_w.text == highlighted_text
                            and not xray_context_prefix
                            and (configuration.features._session_highlight_context
                                or require("koassistant.books.book_settings").resolveHighlightContext(
                                    require("koassistant.storage.doc_settings").resolve(document_path, ui_instance),
                                    configuration.features)) ~= "none" then
                        da_kinds[#da_kinds + 1] = { kind = "nearby_text", required = false }
                        da_amounts.nearby_text = _("the text around your selection")
                    end
                    if configuration.features.is_library_context and library_toggle_on then
                        -- asked only when a folder is in effect (the dialog's pick,
                        -- else the default ones), naming them (2026-10-20); optional
                        -- beside picked books (Continue without sends the books
                        -- alone), required without them: the chat's only context
                        local DAl = require("koassistant.ui.data_access")
                        local lib_folders_now = DAl.scanFolders(plugin, true, configuration.features)
                        if #lib_folders_now > 0 then
                            local picked_books = configuration.features.books_info
                            if type(picked_books) == "table" and #picked_books > 0 then
                                da_kinds[#da_kinds + 1] = { kind = "book_list", required = false }
                            else
                                da_kinds[#da_kinds + 1] = { kind = "book_list", required = true }
                            end
                            da_amounts.book_list = DAl.libraryAmounts(lib_folders_now)
                        end
                    end
                    -- The picture of the page this window is about, and the
                    -- attached ones (B085): a model that reads none is told
                    -- of first, then their line joins this question
                    local pictures = require("koassistant.ui.picture_menu").ofMessage(
                        highlighted_text, configuration.features, ui_instance)
                    if pictures and require("koassistant.ui.picture_menu").askForSend(plugin, configuration, send_rv,
                            function(variant)
                                configuration.features._send_run_variant = variant
                                send_button.callback()
                            end) then
                        return
                    end
                    local attached = require("koassistant.request.attachments").getList()
                    if (#da_kinds > 0 or attached or pictures) and require("koassistant.ui.data_access").askForMessage(plugin, {
                            features = configuration.features, ui = ui_instance, path = document_path,
                            kinds = da_kinds, amounts = da_amounts, action_name = _("Send"), attached = attached,
                            provider = send_rv and send_rv.provider
                                or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                    configuration.features, nil, configuration.provider),
                        }, pictures, function()
                            configuration.features._data_send_asked = true
                            configuration.features._send_run_variant = send_rv
                            send_button.callback()
                        end) then
                        return
                    end
                end
                configuration.features._data_send_asked = nil
                -- Book AND highlight context (2026-08-17): the highlight facet's
                -- "Also send" pick rides the same extraction; the chip never
                -- renders elsewhere and fresh opens scrub the pick.
                if scope_pick and ui_instance and ui_instance.document then
                    -- Judged for the provider this Send really goes to (a pending
                    -- pick re-points it at bake time), for the book's own value and
                    -- the question's allowance, by the gates module (the page's own
                    -- text is not judged here). Runtime requires only (60-cap).
                    if scope_pick.kind ~= "page"
                            and not require("koassistant.request.privacy_gates").allows("book_text",
                                require("koassistant.request.privacy_gates").context(configuration.features,
                                    send_rv and send_rv.provider
                                        or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                            configuration.features, nil, configuration.provider),
                                    { path = document_path, ui = ui_instance })) then
                        -- (what goes along by itself stays behind without a word: the
                        -- reader said so, just now or in the settings)
                        if not scope_pick.standing then
                            UIManager:show(InfoMessage:new{
                                text = _("The chosen scope needs book text, which is not allowed for this book. Clear the Scope chip, or allow it in Book Settings → Privacy & Data."),
                                timeout = 5,
                            })
                            return
                        end
                        scope_pick = nil
                    end
                    local why
                    if scope_pick then
                        scope_block, why = require("koassistant.ui.book_part").read(scope_pick, {
                            ui = ui_instance, features = configuration.features,
                            protected = session_spoiler_free == true,
                        })
                    end
                    if scope_pick and not scope_block and not scope_pick.standing then
                        local words = {
                            page = _("Couldn't extract the current page's text. Clear the Scope chip or pick another scope."),
                            beyond_position = _("The chosen section is beyond your current position (spoiler protection is on). Pick another scope."),
                            nothing = _("Nothing to include for the chosen scope yet. Pick another scope."),
                            empty = _("Couldn't extract text for the chosen scope. Clear the Scope chip or pick another scope."),
                        }
                        UIManager:show(InfoMessage:new{ text = words[why], timeout = 4 })
                        return
                    end
                    if scope_pick and scope_pick.spoiler_consented then
                        -- One-shot stand-down for THIS request: the reader
                        -- explicitly included a beyond-position span, so the
                        -- live spoiler nudge steps aside once (consumed in
                        -- BookToolRunner.liveSpoilerLine; strays die in
                        -- _scrubContextFeatures at every entry point)
                        configuration.features._spoiler_scope_consent = true
                    end
                end
                local function performSend()
                    -- NEW ARCHITECTURE (v0.5.2+): Unified request config for all providers
                    -- System prompt and domain are built by buildUnifiedRequestConfig

                    -- Get domain context if a domain is selected (for passing to buildUnifiedRequestConfig)
                    -- Priority: book domain > global selected_domain
                    -- book_domain_id "_none" = explicit override to no domain
                    local domain_id
                    if book_domain_id == "_none" then
                        domain_id = nil
                    else
                        domain_id = book_domain_id or selected_domain
                    end
                    local domain_context = nil
                    if domain_id then
                        local DomainLoader = require("koassistant.prompts.domain_loader")
                        -- Get custom domains from configuration for lookup
                        local custom_domains = configuration and configuration.features and configuration.features.custom_domains or {}
                        local domain = DomainLoader.getDomainById(domain_id, custom_domains)
                        if domain then
                            domain_context = domain.context
                        end
                    end

                    -- Create history WITHOUT system prompt (system is in config.system)
                    -- No prompt_action for Send — title uses user question or highlight directly
                    local history = MessageHistory:new(nil, nil)
                    -- The kinds this Send's context carries, recorded on the chat
                    -- (history.data_kinds, as an action's chat records them): a
                    -- resume checks them (B395 slice 5, for the Send since 2026-10-20)
                    local sent_kinds = {}

                    -- Store source data for title generation
                    if highlighted_text and highlighted_text ~= "" then
                        history.source_highlight = highlighted_text
                    end

                    -- Store domain in history for saving with chat
                    if domain_id then
                        history.domain = domain_id
                    end

                    -- Build consolidated message parts (no system/domain - they're in config.system now)
                    local parts = {}
                    local scope_attached = false  -- set by the book branch's Scope-chip block
                    local passage_picture         -- the picture in place of a selection (its record)
                    -- What goes along by itself is no part of the question: added below
                    local along = configuration.features._session_scope_block
                    if along and along.standing then
                        configuration.features._session_scope_block = nil
                    else
                        along = nil
                    end

                    -- For book-info level "full": gather reading position to append to the book
                    -- line. Respects Basic Stats; silently adds nothing when unavailable.
                    local function appendSendPosition()
                        -- The position is reading-position data: the gates module's
                        -- answer for the provider this Send goes to (runtime requires
                        -- only, 60-cap)
                        if not require("koassistant.request.privacy_gates").allows("position",
                                { features = configuration.features or {},
                                  provider = send_rv and send_rv.provider
                                      or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                          configuration.features or {}, nil, configuration.provider) }) then
                            return
                        end
                        local prog = book_metadata and book_metadata.reading_progress
                        local chapter, page
                        -- The live position belongs to the OPEN book: a chat about a
                        -- book that is not the open one sends that book's saved
                        -- progress, never the open book's chapter and page (B387)
                        local live = ui_instance and ui_instance.document
                            and ui_instance.document.file == document_path
                        if not live and not prog then
                            local bm = configuration.features.book_metadata
                            if bm and bm.file == document_path then prog = bm.reading_progress end
                        end
                        local ok, CE = pcall(require, "koassistant.request.context_extractor")
                        if ok and CE and live then
                            local ex = CE:new(ui_instance, configuration.features or {})
                            local oks, stats = pcall(function() return ex:getReadingStats() end)
                            if oks and stats then chapter = stats.chapter_title; page = stats.page_number end
                            if not prog then
                                local okp, p = pcall(function() return ex:getReadingProgress() end)
                                if okp and p then prog = p.formatted end
                            end
                        end
                        if prog and prog ~= "" and prog ~= "0%" then table.insert(parts, "Reading progress: " .. prog) end
                        if chapter and chapter ~= "" and chapter ~= "(Chapter unavailable)" then table.insert(parts, "Current chapter: " .. chapter) end
                        if page and page ~= "" then table.insert(parts, "Page: " .. page) end
                    end

                    -- What the text is, by the word of its Type (B973), for the
                    -- line that names it
                    local work_word = doc_settings and not is_general_context and not is_library_context
                        and require("koassistant.books.book_settings").typeWord(doc_settings, configuration.features,
                            { doi = configuration.features.book_metadata and configuration.features.book_metadata.doi })
                        or nil

                    -- Add appropriate context
                    if configuration.features.is_library_context then
                        -- For library context, include selected books and/or library scan
                        local lib_context = configuration.features.book_context
                        if lib_context then
                            table.insert(parts, "[Context]")
                            table.insert(parts, lib_context)
                            table.insert(parts, "")
                        end
                        -- Auto-attach library scan data when scanning is enabled
                        -- Global toggle is absolute gate; session folders bypass folder config only.
                        -- Judged here for the provider this Send goes to: a run option or a
                        -- ⚡ pick can re-point it after the dialog opened (B396 c).
                        local lib_features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
                        local scan_folders_to_use
                        if require("koassistant.request.privacy_gates").allows("book_list",
                                { features = lib_features,
                                  provider = send_rv and send_rv.provider
                                      or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                          configuration.features, nil, configuration.provider),
                                  -- the question's allowance rides this dialog's config (B395)
                                  once = require("koassistant.request.privacy_gates").onceFor(configuration.features, nil) }) then
                            scan_folders_to_use = plugin and plugin._session_scan_folders
                            if not scan_folders_to_use then
                                if lib_features.library_scan_folders and #lib_features.library_scan_folders > 0 then
                                    scan_folders_to_use = lib_features.library_scan_folders
                                end
                            end
                        elseif library_toggle_on
                                and (require("koassistant.request.privacy_gates").onceFor(configuration.features, nil) or {}).book_list ~= false then
                            -- The dialog offered the list for its own provider; say why
                            -- this Send goes without it rather than drop it silently
                            -- (not after the question's Continue without: the reader chose)
                            UIManager:show(require("ui/widget/notification"):new{
                                text = _("Your library scan was left out: it is not allowed for this provider."),
                                timeout = 3,
                            })
                        end
                        if scan_folders_to_use and #scan_folders_to_use > 0 then
                            local scan_ok, LibraryScanner = pcall(require, "koassistant.books.library_scanner")
                            if scan_ok and LibraryScanner then
                                local scan_settings = { library_scan_folders = scan_folders_to_use }
                                local scan_result = LibraryScanner.scan(scan_settings)
                                if scan_result and scan_result.books and #scan_result.books > 0 then
                                    local formatted = LibraryScanner.format(scan_result)
                                    if formatted and formatted ~= "" then
                                        sent_kinds.book_list = true
                                        table.insert(parts, "My library:")
                                        table.insert(parts, formatted)
                                        table.insert(parts, "")
                                    end
                                end
                            end
                        end
                    elseif configuration.features.is_book_context then
                        -- For book context (file browser or gesture action), include book metadata
                        -- unless the per-book "Book info" level is None.
                        local book_info_level = require("koassistant.books.book_settings")
                            .resolveBookInfoLevel(doc_settings, configuration.features)
                        if book_info_level ~= "none" then
                            table.insert(parts, "[Context]")
                            if ai_book_metadata then
                                table.insert(parts, require("koassistant.request.message_builder").nameLine(
                                    ai_book_metadata, book_info_level, false, work_word))
                            elseif highlighted_text then
                                -- Fallback to highlighted_text if it contains formatted book info
                                table.insert(parts, highlighted_text)
                            end
                            if book_info_level == "full" then appendSendPosition() end
                            table.insert(parts, "")
                        end
                        -- Session Scope chip block (flexible_scope_plan.md phase 3):
                        -- pre-extracted in the Send callback, consumed here one-shot.
                        local sb = configuration.features._session_scope_block
                        configuration.features._session_scope_block = nil
                        if sb then
                            scope_attached = true
                            sent_kinds[sb.kind or "book_text"] = true
                            table.insert(parts, sb.label)
                            table.insert(parts, sb.text)
                            table.insert(parts, "")
                            require("koassistant.ui.book_part").tellCut(history, sb)
                        end
                    elseif configuration.features.is_general_context then
                        -- For general context, no initial context needed
                        -- User will provide their question/prompt
                    elseif highlighted_text then
                        -- For highlighted text context - include book info unless the per-book
                        -- "Book info" level is None (the selected text is always included).
                        local book_info_level = require("koassistant.books.book_settings")
                            .resolveBookInfoLevel(doc_settings, configuration.features)
                        table.insert(parts, "[Context]")
                        if ai_book_metadata and ai_book_metadata.title and book_info_level ~= "none" then
                            table.insert(parts, require("koassistant.request.message_builder").nameLine(
                                ai_book_metadata, book_info_level, true, work_word))
                            if book_info_level == "full" then appendSendPosition() end
                            table.insert(parts, "")
                        end
                        -- Inject X-Ray context framing before selected text (explains source)
                        if xray_context_prefix then
                            local send_prefix = xray_context_prefix
                            -- Text selected in a window (B824): the note with as
                            -- much of the window's text as the context chip says
                            -- now, where that may go to this Send's provider; the
                            -- kinds that text was made from go on the chat's record
                            if configuration.features._window_chat then
                                local wc_prefix, wc_kinds = require("koassistant.ui.window_chat").requestPrefix(
                                    configuration.features,
                                    send_rv and send_rv.provider
                                        or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                            configuration.features, nil, configuration.provider),
                                    document_path, ui_instance)
                                send_prefix = wc_prefix or send_prefix
                                configuration.features._xray_chat_kinds = wc_kinds
                            end
                            table.insert(parts, send_prefix)
                            table.insert(parts, "")
                        end
                        -- A picture of the page stands for the passage (B085): the
                        -- line that says so in place of the selected text
                        local picture = require("koassistant.request.pictures").passage(
                            configuration.features, highlighted_text)
                        passage_picture = picture and require("koassistant.ui.picture_menu").sent(
                            picture, nil, configuration.features, ui_instance)
                        if picture then sent_kinds.nearby_text = true end
                        table.insert(parts, picture
                            and require("koassistant.request.pictures").passageNote(passage_picture) or "Selected text:")
                        -- An X-Ray chat's "Your highlights" block was judged when its
                        -- entry page was built: judge it again for the provider this
                        -- Send goes to (B396 d). Inline requires (60-upvalue cap).
                        local sel_text = highlighted_text
                        if xray_context_prefix then
                            sel_text = require("koassistant.request.attachments").xrayChatTextFor(
                                highlighted_text, configuration.features,
                                send_rv and send_rv.provider
                                    or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                        configuration.features, nil, configuration.provider), ui_instance)
                        end
                        if not picture then table.insert(parts, '"' .. sel_text .. '"') end
                        table.insert(parts, "")
                        if xray_context_prefix then
                            -- the X-Ray's own kinds, and the highlights block when it
                            -- was kept for this provider: the chat's record
                            for _k, kind in ipairs(configuration.features._xray_chat_kinds or {}) do
                                sent_kinds[kind] = true
                            end
                            local hl = configuration.features._xray_chat_highlights
                            if type(hl) == "table" and type(hl.block) == "string" and hl.block ~= ""
                                    and #sel_text >= #hl.block and sel_text:sub(-#hl.block) == hl.block then
                                sent_kinds.highlights = true
                            end
                        end
                        -- Ambient surrounding context (surrounding_context_plan.md): freeform
                        -- Send follows the per-book > global mode. The window was pre-extracted
                        -- at the entry point (the live selection is long gone) and consumed
                        -- here; the fingerprint check discards a window from a different
                        -- selection, and X-Ray chat (item-name pseudo-selection) is excluded.
                        -- NOTE: inline requires on purpose — a file-local reference here would
                        -- add upvalues to a closure at LuaJIT's 60-upvalue cap.
                        local sc_window = configuration.features._selection_context_window
                        configuration.features._selection_context_window = nil
                        -- The text around what you tap goes only where it may (the
                        -- eighth kind): the Send's question asked on Ask; a Never
                        -- (all books, this book, this chat) leaves it out
                        if sc_window and sc_window.text == highlighted_text
                            and not xray_context_prefix
                            and require("koassistant.request.privacy_gates").allows("nearby_text",
                                require("koassistant.request.privacy_gates").context(configuration.features,
                                    send_rv and send_rv.provider
                                        or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                            configuration.features, nil, configuration.provider),
                                    { path = document_path, ui = ui_instance })) then
                            -- Session override (Scope chip, highlight facet) wins over the
                            -- per-book/global mode; "none" is an explicit session OFF.
                            local sc_mode = configuration.features._session_highlight_context
                                or require("koassistant.books.book_settings")
                                .resolveHighlightContext(doc_settings, configuration.features)
                            if sc_mode ~= "none" then
                                -- P5 after-side limit: global direction pick, or the
                                -- configurable spoiler clamp (session chip first — set
                                -- just-in-time at Send — else book/global). The mapping is
                                -- INLINED (contextAfterLimit's logic): a file-local
                                -- reference here would add an upvalue at the 60 cap.
                                local sc_after
                                if (configuration.features._session_ctx_direction
                                        or configuration.features.highlight_context_direction) == "before" then
                                    sc_after = "none"
                                else
                                    local sess_sp = configuration.features._spoiler_free_active
                                    local sp_on
                                    if sess_sp ~= nil then
                                        sp_on = sess_sp and true or false
                                    else
                                        sp_on = require("koassistant.books.book_settings")
                                            .resolveSpoilerFree(doc_settings, configuration.features)
                                    end
                                    if sp_on then
                                        local lim = configuration.features._session_ctx_spoiler_limit
                                            or configuration.features.spoiler_context_limit or "paragraph"
                                        if lim == "selection" then sc_after = "none"
                                        elseif lim == "sentence" then sc_after = "sentence"
                                        elseif lim ~= "off" then sc_after = "paragraph" end
                                    end
                                end
                                local sc_text = require("koassistant.request.scope_resolver").trimContext(
                                    sc_window.prev, sc_window.next,
                                    highlighted_text, sc_mode, {
                                        char_count = configuration.features._session_ctx_chars
                                            or configuration.features.highlight_context_chars or 100,
                                        paragraphs = configuration.features._session_ctx_paragraphs
                                            or configuration.features.highlight_context_paragraphs or 1,
                                        after_limit = sc_after,
                                    })
                                if sc_text ~= "" then
                                    sent_kinds.nearby_text = true
                                    table.insert(parts, require("koassistant.prompts.templates").SURROUNDING_CONTEXT_LABEL)
                                    table.insert(parts, sc_text)
                                    table.insert(parts, "")
                                end
                            end
                        end
                        -- "Also send" book scope (highlight facet, 2026-08-17): the
                        -- same one-shot block the book arm consumes — the scope
                        -- rides beside the selection and its surrounding context
                        local hsb = configuration.features._session_scope_block
                        configuration.features._session_scope_block = nil
                        if hsb then
                            scope_attached = true
                            sent_kinds[hsb.kind or "book_text"] = true
                            table.insert(parts, hsb.label)
                            table.insert(parts, hsb.text)
                            table.insert(parts, "")
                            require("koassistant.ui.book_part").tellCut(history, hsb)
                        end
                    end

                    -- Get user's typed question
                    local question = input_dialog:getInputText()
                    local has_user_question = question and question ~= ""

                    -- Store user question for title generation
                    if has_user_question then
                        history.source_input = question
                        -- Input safety net: keep the last typed input (session-scoped on
                        -- the plugin instance, never flushed) so a failed/cancelled send
                        -- or wrong-options mistap is recoverable via the gear.
                        if plugin then plugin._last_input = question end
                    end

                    -- Add user question to context message
                    if has_user_question then
                        table.insert(parts, "[User Question]")
                        table.insert(parts, question)
                    end

                    -- Create the consolidated message (sent to AI as context)
                    local consolidated_message = table.concat(parts, "\n")
                    history:addUserMessage(consolidated_message, true, passage_picture and { passage_picture } or nil)

                    -- Attach chip (attach_plan.md §4): staged attachments ride as
                    -- their own is_context message — the gather-bundle wire
                    -- pattern, proven on all providers. AFTER the consolidated
                    -- message, not before: Notebook.saveChat (and friends) treat
                    -- the FIRST user message as THE context message. Context-
                    -- independent (works in general/library sends too). Inline
                    -- require on purpose (60-upvalue cap).
                    do
                        local A = require("koassistant.request.attachments")
                        -- Their consent, again, for the provider this Send
                        -- goes to (a pending ⚡ preset model re-points it at bake);
                        -- what the ones that pass hold goes on the chat's record
                        for _k, kind in ipairs(A.addTo(history, A.forProvider(A.getList(),
                            configuration.features,
                            send_rv and send_rv.provider
                                or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                    configuration.features, nil, configuration.provider),
                            ui_instance), configuration.features, document_path) or {}) do
                            sent_kinds[kind] = true
                        end
                        -- (its text goes with the message: nothing to look up)
                        scope_attached = scope_attached or A.hasType("book_text")
                        if along then
                            sent_kinds[along.kind] = true
                            scope_attached = require("koassistant.ui.book_part").putAlong(history, along)
                                or scope_attached
                        end
                        -- Consume-and-clear (see the action path): single-send
                        -- context, keeps the list empty for the reply Attach chip.
                        A.clear()
                    end

                    -- Quick controls (controls_parity_plan.md §10): with a one-shot
                    -- session override active, rebase THIS chat onto a config COPY.
                    -- The override must ride the chat's config (replies stay sticky on
                    -- viewer.configuration) without ever touching the shared module
                    -- table: updateConfigFromSettings gives top-level provider/model
                    -- no underscore protection, and direct entries must never inherit
                    -- session state. The *_active consumables go on the copy (consumed
                    -- at bake); the chip state is cleared from the SHARED features.
                    -- Rebinding `configuration` here is deliberate — every later use
                    -- in this Send (bake, queries, viewer, replies, model-info) must
                    -- see the same overridden config.
                    do
                        -- ALWAYS rebind `configuration` to a private per-Send copy (shallow
                        -- 2-level, createTempConfig's shape; inline to stay under this closure's
                        -- 60-upvalue cap). Every later use in this Send — bake, queries, viewer,
                        -- replies, model-info — then mutates the copy, never the shared module
                        -- config. (Previously this copy happened only when a session override
                        -- already existed, leaving a plain Send on the shared config.)
                        local shared_features = configuration.features
                        local copy = {}
                        for k, v in pairs(configuration) do
                            if type(v) ~= "table" then
                                copy[k] = v
                            else
                                copy[k] = {}
                                for k2, v2 in pairs(v) do
                                    copy[k][k2] = v2
                                end
                            end
                        end
                        configuration = copy
                        -- The chat's allowance rides the private copy for the
                        -- replies; the shared table drops it so no later request
                        -- inherits it (B395). The dialog's Send book info switch
                        -- likewise: the chat's own actions keep it on the copy,
                        -- the next dialog starts on the setting
                        shared_features._data_once = nil
                        shared_features._session_book_info = nil
                        shared_features._session_language = nil
                        -- The consent to read past the position (written just
                        -- above, before this copy) is this request's alone: it
                        -- rides the copy, which spends it. Left on the shared
                        -- table, the next chat opened by an entry that does not
                        -- scrub (a file-browser or Book Hub chat) sent its first
                        -- protected turn without the spoiler line (the
                        -- shared-state map, 2026-11-12)
                        shared_features._spoiler_scope_consent = nil
                        -- Per-chat conversation id on the private copy (B285 / #107)
                        configuration.conversation_id = history.conversation_id
                        -- Send's long-press pick rides the private copy to the bake
                        if send_rv then configuration.features._run_variant = send_rv end
                        if shared_features._session_quick_answer
                            or shared_features._session_reasoning
                            or shared_features._session_model then
                            local cf = configuration.features
                            cf._quick_answer_active = shared_features._session_quick_answer
                            cf._reasoning_override_active = shared_features._session_reasoning
                            cf._model_override_active = shared_features._session_model
                            -- Keep the _session_* state on the chat's private copy (2026-07-20
                            -- maintainer report: the reply ⚡ chip showed OFF on a quick chat) —
                            -- it is the chat's live control state; only the SHARED table is cleared.
                            shared_features._session_quick_answer = nil
                            shared_features._chat_view_mode = nil
                            shared_features._session_reasoning = nil
                            shared_features._session_model = nil
                        end
                    end

                    -- Set spoiler-free flag for system prompt injection (freeform chat only)
                    -- This is read by buildUnifiedRequestConfig → buildUnifiedSystem, and by the
                    -- tool runner's resolveReadingScope. Use an explicit true/false (not true/nil)
                    -- so an unchecked session box is authoritative for BOTH the nudge (truthy) and
                    -- the tool reading scope, even when global spoiler-free is on.
                    if not is_general_context and not is_library_context then
                        configuration.features = configuration.features or {}
                        configuration.features._spoiler_free_active = session_spoiler_free == true
                        -- The chat's own On or Off for the search, for this message and the
                        -- replies (shouldUse); nil = it follows the settings. A message a
                        -- part of the text goes along with has what it is to read, and
                        -- searches nothing itself (flexible_scope_plan.md §4).
                        configuration.features._tools_active = session_book_tools
                        -- (sent without what goes along by itself, the reader's answer a
                        -- moment ago: the first lookup would ask for the text again)
                        local once = configuration.features._session_scope and require("koassistant.request.privacy_gates")
                            .onceFor(configuration.features, document_path)
                        configuration.features._no_search_yet = scope_attached
                            or once and once.book_text == false or nil
                    else
                        if configuration.features then
                            configuration.features._spoiler_free_active = nil
                            configuration.features._tools_active = nil
                            configuration.features._no_search_yet = nil
                        end
                    end

                    -- Per-chat web-search toggle: applies in EVERY context (general and
                    -- library chats can search too). Explicit true/false, mirroring the
                    -- tools flag; baked into config.enable_web_search — and consumed —
                    -- by buildUnifiedRequestConfig below.
                    configuration.features = configuration.features or {}
                    configuration.features._web_search_active = session_web_search == true

                    -- Whether a typed question is handled as research: the text's
                    -- Type, set or by a sign in its file (BookSettings.resolveResearch).
                    -- Research is about a book: general and library chats get none (B420).
                    local freeform_research = false
                    if not is_general_context and not is_library_context then
                        freeform_research = require("koassistant.books.book_settings").resolveResearch(
                            doc_settings, configuration.features,
                            { doi = configuration.features and configuration.features.book_metadata
                                and configuration.features.book_metadata.doi })
                    end
                    configuration.features = configuration.features or {}
                    configuration.features._research_mode_active = freeform_research or nil
                    -- Persist x-ray flag for the chat session so reply paths can skip book tools
                    -- (BookToolRunner.shouldUse reads features._xray_chat_active).
                    configuration.features._xray_chat_active = is_xray_chat or nil
                    -- Launch tag (device round 2): lets future surfaces group
                    -- X-Ray-launched chats; persisted with the chat, restored on resume
                    -- (a chat about text selected in another window names that window's kind)
                    history.launched_from = is_xray_chat
                        and require("koassistant.ui.window_chat").launchedFrom(configuration.features._window_chat) or nil
                    -- The chat's record: the kinds its context carried and the provider it
                    -- goes to (what a search read joins it with the answer)
                    do
                        local kinds = {}
                        for _idx, kind in ipairs(require("koassistant.request.privacy_gates").KINDS) do
                            if sent_kinds[kind] then kinds[#kinds + 1] = kind end
                        end
                        history.data_kinds = #kinds > 0 and kinds or nil
                        history.provider = send_rv and send_rv.provider
                            or require("koassistant.ui.dialogs").effectiveDispatchProvider(
                                configuration.features, nil, configuration.provider)
                    end

                    -- Build unified request config for ALL providers
                    -- No action specified, uses global behavior setting
                    buildUnifiedRequestConfig(configuration, domain_context, nil, plugin)

                    -- The config of the CURRENT attempt: the web/tools-off retry rebases
                    -- this onto its stripped copy, so a further failure computes its
                    -- drop offer from what was actually sent (device round: the dialog
                    -- re-offered "without web search" after a stripped retry failed)
                    -- and a plain "Try again" keeps the stripped state instead of
                    -- silently re-adding the extras. Success paths keep using
                    -- `configuration` — the chat's own settings are untouched.
                    local send_cfg = configuration
                    -- (a chat about text selected in a general or a library
                    -- chat's window is that store's: B829)
                    local chat_store = document_path or (configuration.features._xray_entry_book == false
                        and configuration.document_path or nil)
                    -- Each attempt goes out through here, with its own offer to
                    -- leave its window (B930)
                    local sendNow

                    -- Callback to handle response (for both streaming and non-streaming)
                    local function onResponseReady(success, answer, err, reasoning, web_search_used)
                        if success and answer then
                            BookToolRunner.recordRead(history, web_search_used)
                            -- If user typed a question, add it as a visible message before the response
                            if has_user_question then
                                history:addUserMessage(question, false)
                            end
                            history:addAssistantMessage(answer, ConfigHelper:getModelInfo(configuration), reasoning, ConfigHelper:buildDebugInfo(configuration), web_search_used)

                            local function addMessage(message, is_context, on_complete)
                                history:addUserMessage(message, is_context)
                                local answer_result = BookToolRunner.queryWith(queryChatGPT, history:getMessages(), configuration, function(msg_success, msg_answer, msg_err, msg_reasoning, msg_web_search_used)
                                    if msg_success and msg_answer then
                                        history:addAssistantMessage(msg_answer, ConfigHelper:getModelInfo(configuration), msg_reasoning, ConfigHelper:buildDebugInfo(configuration), msg_web_search_used)
                                    else
                                        -- Cancelled/failed: roll the unanswered question back out
                                        history:removeLastUserMessage()
                                    end
                                    if on_complete then on_complete(msg_success, msg_answer, msg_err, msg_reasoning, msg_web_search_used) end
                                end, plugin, ui_instance)
                                if not isStreamingInProgress(answer_result) then
                                    return answer_result
                                end
                                return nil
                            end

                            closeLoadingDialog()
                            showResponseDialog(_("Chat"), history, highlighted_text, addMessage, configuration,
                                chat_store, plugin, book_metadata, launch_context, ui_instance)
                        else
                            closeLoadingDialog()
                            if require("koassistant.chat.background_chat").failed(history, err,
                                    has_user_question and question or nil) then
                                return
                            end
                            -- Input safety net S2: on a failure OR a user cancel, point at
                            -- the gear recovery so the typed input is obviously recoverable
                            -- rather than gone (maintainer 2026-07-21: show on cancel too).
                            -- Reuses this message = maximally discoverable (no separate toast).
                            local is_cancel = Constants.isUserCancel(err)
                            local err_text = is_cancel and (err or "")
                                or (_("Error: ") .. (err or "Unknown error"))
                            local recoverable = plugin and plugin._last_input
                                and plugin._last_input ~= ""
                            if recoverable then
                                err_text = err_text .. "\n\n" .. _("Your typed input was saved. Reopen this dialog and tap the gear ⚙, then \"Restore last input\".")
                            end
                            -- Rate-limit retry: nothing was appended to this history on
                            -- failure, so re-issuing is the same call (the query layer
                            -- shows its own loading dialog). drop = the "without …" row:
                            -- re-issue on a config copy with web search and/or book
                            -- tools forced off (Config Copy Pattern; rebased into
                            -- send_cfg so retries stay stripped and a further failure
                            -- offers no second drop; on success the viewer keeps the
                            -- original config, so replies keep the chat's settings).
                            -- (runtime self-require: the 60-upvalue cap)
                            local D = require("koassistant.ui.dialogs")
                            local offer = D.retryOffer(send_cfg, ui_instance)
                            showRequestError(err_text, function(drop)
                                if drop then send_cfg = D.withoutExtras(send_cfg, offer) end
                                sendNow()
                            end, recoverable and 6 or 3, offer)
                        end
                    end

                    -- Get initial response with callback
                    sendNow = function()
                        require("koassistant.chat.background_chat").send({
                            history = history, config = configuration, document_path = chat_store,
                            plugin = plugin, book_metadata = book_metadata, ui = ui_instance,
                        }, send_cfg, function(live_plugin, live_ui)
                            BookToolRunner.queryWith(queryChatGPT, history:getMessages(), send_cfg,
                                onResponseReady, live_plugin, live_ui)
                        end)
                    end
                    sendNow()
                    -- If not streaming, callback was already invoked
                end
                local function dispatchSend()
                    if scope_block then
                        -- Consumed one-shot by performSend's book branch
                        configuration.features._session_scope_block = scope_block
                    end
                    UIManager:close(input_dialog)
                    -- Note: Loading dialog now handled by handleNonStreamingBackground in gpt_query.lua
                    UIManager:scheduleIn(0.1, performSend)
                end
                -- Same cost guard as the action path (checkLargeExtractionAndSend);
                -- here Cancel keeps the dialog open with the typed input intact.
                -- One model id per request (audit B3), and the one it goes to: a
                -- model picked for this chat or for this Send, the Quick preset's.
                -- (inline requires: the 60-upvalue cap)
                local to_provider, to_model
                if scope_block then
                    to_provider, to_model = require("koassistant.ui.picture_menu").target(nil, configuration, send_rv)
                end
                if scope_block and scope_block.standing then
                    if not require("koassistant.ui.book_part").askLong(plugin, scope_block, {
                            ui = ui_instance, features = configuration.features,
                            provider = to_provider, model = to_model, changed = refreshInputDialog,
                        }, dispatchSend, function()
                            scope_block = nil
                            dispatchSend()
                        end) then
                        dispatchSend()
                    end
                    return
                end
                if scope_block and require("koassistant.ui.book_part").askSize(plugin, scope_block, {
                        features = configuration.features, provider = to_provider, model = to_model,
                        smaller = _("You can pick a smaller scope on the Scope chip, or use KOReader's Hidden Flows to exclude irrelevant content."),
                    }, dispatchSend) then
                    return
                end
                dispatchSend()
            end,
        }
        -- Long-press: send another way (B345 step 3), titled by the hint that
        -- explains Send, as an action's description titles its long-press menu.
        -- The hint alone when there is nothing to send yet.
        send_button.hold_callback = function()
            local hint
            local pictures = require("koassistant.ui.picture_menu").ofMessage(highlighted_text, configuration.features, ui_instance)
            if pictures and pictures.passage then
                hint = _("Send your typed message (or the picture) as a freeform chat to the AI, without using any action template.")
            elseif highlighted_text then
                hint = _("Send your typed message (or the selected text) as a freeform chat to the AI, without using any action template.")
            else
                hint = _("Send your typed message as a freeform chat to the AI, without using any action template.")
            end
            local typed = input_dialog:getInputText()
            if not plugin or ((not typed or typed == "") and not highlighted_text) then
                UIManager:show(InfoMessage:new{
                    text = hint,
                    timeout = 4,
                })
                return
            end
            require("koassistant.ui.action_hold").showSend(plugin, {
                title = hint, picture = pictures ~= nil,
                -- (what was picked from a page can have a model of its own)
                base = require("koassistant.request.pictures").modelFor(configuration.features),
                session = { quick = configuration.features._session_quick_answer == true,
                    book_info = configuration.features._session_book_info },
                run = function(variant)
                    configuration.features._send_run_variant = variant
                    send_button.callback()
                end,
            })
        end
        chip_defs[Constants.TOOLBAR_SEND] = function() return send_button end
        -- Chips + Send fill the TOP ROW ONLY, shrinking with count (maintainer
        -- 2026-07-12): all chips + Send share one row, in the reader's order; font size
        -- steps down as the row fills. Current max is 7 chips + Send; if the row
        -- gets too tight on device, revisit membership defaults in the defaults sweep
        -- (noted alternative: a gear-anchored controls menu).
        local top_chip_row = {}
        local toolbar = toolbarButtons(plugin, configuration and configuration.features)
        -- What goes along by itself while the Scope button is off the toolbar: its list
        -- is Attach's "Book text…" then, so that it can be seen and taken off there
        if configuration.features._session_scope then
            local shown = false
            for _idx, id in ipairs(toolbar) do shown = shown or id == "scope" end
            local hidden = not shown and chip_defs.scope()
            on_row.hidden_scope = hidden and hidden.pick_text
        end
        for _idx, id in ipairs(toolbar) do
            local build = chip_defs[id]
            local button = build and build()
            -- (a chip this chat has no use for builds nothing)
            if button then table.insert(top_chip_row, button) end
            on_row[id] = button
        end
        local n_controls = #top_chip_row
        local control_font = (n_controls <= 3 and 18) or (n_controls == 4 and 16) or 14
        for _idx, btn in ipairs(top_chip_row) do
            btn.font_size = control_font
        end
        local chip_rows = { top_chip_row }

        -- Action buttons (collected separately, then arranged in rows of 2)
        local action_buttons = {}
        local prompts, prompt_keys
        -- Use per-context ordering for non-general contexts
        local action_service = plugin and plugin.action_service
        if input_context ~= "general" and action_service then
            -- document_path = the DIALOG's book (open doc or fb book_metadata),
            -- so the requires_xray_cache gate keys on the right book
            local ordered_actions = action_service:getInputActionObjects(input_context, document_path)
            prompts = {}
            prompt_keys = {}
            for _idx, action in ipairs(ordered_actions) do
                local key = action.id or ("prompt_" .. #prompt_keys + 1)
                prompts[key] = action
                table.insert(prompt_keys, key)
            end
            logger.dbg("buildInputDialogButtons: Got " .. #prompt_keys .. " prompts from input context: " .. input_context)
        else
            prompts, prompt_keys = getAllPrompts(configuration, plugin)
            logger.dbg("buildInputDialogButtons: Got " .. #prompt_keys .. " prompts from getAllPrompts")
        end
    -- Pre-compute availability state for button graying (uses outer-scope library_scan_available)
    local selected_book_count = 0
    local avail_features = configuration and configuration.features or {}
    if input_context == "library" then
        local books = avail_features.books_info
        selected_book_count = books and #books or 0
    end

    -- Check if an action's prerequisites are met (for enabled/disabled state)
    -- Only gray out in library context; other contexts rely on _checkRequirements() error messages
    local function isActionAvailable(action)
        if not action then return true end
        if input_context ~= "library" then return true end
        if action.requires_selected_books and selected_book_count < 2 then
            return false
        end
        if action.requires then
            for _idx2, req in ipairs(action.requires) do
                if req == "library" and not library_scan_available then
                    return false
                end
            end
        end
        return true
    end

    -- On a picture of the page (B085): the actions that can run on that one
    local on_picture = require("koassistant.request.pictures").passage(avail_features, highlighted_text)

    for _idx, custom_prompt_type in ipairs(prompt_keys) do
        local prompt = prompts[custom_prompt_type]
        if prompt and prompt.text then
            -- Skip actions with excluded flags (e.g., from X-Ray browser "Chat about this")
            local exclude_flags = exclude_action_flags
            local excluded = on_picture and not ActionServiceModule.takesPicture(prompt, on_picture.record)
            if exclude_flags then
                for _idx2, flag in ipairs(exclude_flags) do
                    if prompt[flag] then excluded = true; break end
                end
            end
            if excluded then
                logger.dbg("Skipping excluded prompt: " .. custom_prompt_type)
            else
                logger.dbg("Adding button for prompt: " .. custom_prompt_type .. " with text: " .. prompt.text)
                local available = isActionAvailable(prompt)
                table.insert(action_buttons, {
                    text = ActionServiceModule.getActionDisplayText(prompt, (configuration or {}).features, indicator_opts),
                    prompt_type = custom_prompt_type,
                    enabled = available,
                    allow_hold_when_disabled = true,
                    callback = function()
                        executeInputAction(prompt, custom_prompt_type)
                    end,
                    hold_callback = function()
                        require("koassistant.ui.action_hold").show(plugin, prompt, {
                            surface = "input", ctx = input_context, picture = on_picture and true or nil,
                            on_change = refreshInputDialog,
                            -- Run once with… (B345), on top of this dialog's chips
                            run = available and function(variant, label, popup)
                                executeInputAction(prompt, custom_prompt_type, variant, label, popup)
                            end or nil,
                            session = {
                                quick = configuration.features._session_quick_answer == true,
                                web = indicator_opts.effective_web_search,
                                web_touched = configuration.features._session_web_touched == true,
                                book_info = configuration.features._session_book_info,
                            },
                        })
                    end,
                })
            end
        else
            logger.warn("Skipping prompt " .. custom_prompt_type .. " - missing or invalid")
        end
    end

    -- "Show More Actions…" — compute remaining actions and optionally show in-grid button
    if action_service then
        -- Compute "more actions": enabled actions eligible for this context but not in the favorites list
        local shown_set = {}
        for _idx2, key in ipairs(prompt_keys) do shown_set[key] = true end
        local more_actions = {}
        if input_context == "general" then
            local all_general = action_service:getAllActions("general", false, has_open_book)
            for _idx2, action in ipairs(all_general) do
                if action.id and not shown_set[action.id] and action.enabled then
                    table.insert(more_actions, action)
                end
            end
        else
            local eligible_ids = action_service:_getEligibleInputActionIds(input_context)
            for _idx2, id in ipairs(eligible_ids) do
                if not shown_set[id] then
                    local action = action_service:getAction(nil, id)
                    if action and action.enabled then
                        -- Apply exclude_action_flags filter
                        local excluded = on_picture and not ActionServiceModule.takesPicture(action, on_picture.record)
                        if exclude_action_flags then
                            for _idx3, flag in ipairs(exclude_action_flags) do
                                if action[flag] then excluded = true; break end
                            end
                        end
                        -- Same X-Ray-cache gate as the favorites list above
                        if not excluded and action.requires_xray_cache and document_path then
                            local ActionCache = require("koassistant.artifacts.action_cache")
                            if not ActionCache.hasAnyXray(document_path) then
                                excluded = true
                            end
                        end
                        if not excluded then
                            table.insert(more_actions, action)
                        end
                    end
                end
            end
        end

        has_more_actions = #more_actions > 0

        if show_all_actions then
            -- Expanded: append all remaining actions after favorites
            for _idx2, action in ipairs(more_actions) do
                local available = isActionAvailable(action)
                table.insert(action_buttons, {
                    text = ActionServiceModule.getActionDisplayText(action, (configuration or {}).features, indicator_opts),
                    prompt_type = action.id,
                    enabled = available,
                    allow_hold_when_disabled = true,
                    callback = function()
                        executeInputAction(action, action.id)
                    end,
                    hold_callback = function()
                        require("koassistant.ui.action_hold").show(plugin, action, {
                            surface = "input", ctx = input_context, picture = on_picture and true or nil,
                            on_change = refreshInputDialog,
                            -- Run once with… (B345), on top of this dialog's chips
                            run = available and function(variant, label, popup)
                                executeInputAction(action, action.id, variant, label, popup)
                            end or nil,
                            session = {
                                quick = configuration.features._session_quick_answer == true,
                                web = indicator_opts.effective_web_search,
                                web_touched = configuration.features._session_web_touched == true,
                                book_info = configuration.features._session_book_info,
                            },
                        })
                    end,
                })
            end
        elseif #more_actions > 0 and input_context ~= "general" then
            -- Collapsed: show in-grid button (non-general only; general uses gear menu toggle)
            table.insert(action_buttons, {
                text = _("Show More Actions…"),
                callback = function()
                    show_all_actions = true
                    refreshInputDialog()
                end,
            })
        end
    end

    -- Build View Artifacts button (shows cached artifacts + pinned)
    -- Always "View Artifacts" text, always shows popup selector with metadata
    -- Toggleable via Menus & Buttons ▸ Input dialogs (A9 round 2 2026-08-17)
    local artifact_button = nil
    if not is_general_context and plugin and not hide_artifacts
        and settings_features.show_artifacts_in_input ~= false then
        local artifact_file = document_path
        if artifact_file then
            local ActionCache = require("koassistant.artifacts.action_cache")
            -- The open document only when it is this dialog's book (B387)
            local open_doc = has_open_book and ui_instance.document or nil
            local caches = ActionCache.getAvailableArtifactsWithPinned(artifact_file, nil, open_doc)

            if #caches > 0 then
                artifact_button = {
                    text = Constants.getEmojiText("\u{1F4E6}", _("View Artifacts"), enable_emoji),
                    opens_menu = true,
                    callback = function()
                        -- Don't close input dialog yet — only close when an artifact is selected
                        local ButtonDialog = require("ui/widget/buttondialog")
                        local btn_rows = {}
                        -- (read again at the tap: a section can be deleted or merged from
                        -- here, and this box stays open under that)
                        for _idx, cache in ipairs(ActionCache.getAvailableArtifactsWithPinned(artifact_file, nil, open_doc)) do
                            table.insert(btn_rows, {{
                                text = require("koassistant.artifacts.artifact_browser").rowLabel(cache),
                                callback = function()
                                    -- The shared opener (B490) with this dialog's
                                    -- book: the bare row took the open book's file
                                    -- and title (B493). The popup and this dialog
                                    -- close when an artifact opens (a group's popup
                                    -- stacks until a pick)
                                    local selector = plugin._cache_selector
                                    require("koassistant.artifacts.artifact_browser").openRow(cache, {
                                        plugin = plugin, file = artifact_file,
                                        title = book_metadata and book_metadata.title,
                                        author = book_metadata and book_metadata.author,
                                        before_open = function(dest)
                                            UIManager:close(selector)
                                            -- (nothing opens: what is typed here stays)
                                            if dest == "list" then return end
                                            UIManager:close(input_dialog)
                                            if plugin then plugin.current_input_dialog = nil end
                                        end,
                                    })
                                end,
                            }})
                        end
                        table.insert(btn_rows, {{
                            text = require("koassistant.books.book_page").entryLabel(),
                            callback = function()
                                UIManager:close(plugin._cache_selector)
                                UIManager:close(input_dialog)
                                plugin.current_input_dialog = nil
                                require("koassistant.books.book_page").show({
                                    file = artifact_file,
                                    plugin = plugin,
                                    ui = ui_instance,
                                    title = book_metadata and book_metadata.title,
                                    author = book_metadata and book_metadata.author,
                                    enable_emoji = enable_emoji,
                                })
                            end,
                        }})
                        table.insert(btn_rows, {{
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(plugin._cache_selector)
                            end,
                        }})
                        plugin._cache_selector = ButtonDialog:new{
                            title = _("View Artifacts"),
                            buttons = btn_rows,
                        }
                        UIManager:show(plugin._cache_selector)
                    end
                }
            end
        end
    end

    -- Group button (round 28): same lazy, dynamic rule as View Artifacts —
    -- built only when this book actually belongs to a group, so it never shows
    -- for readers who don't use groups. Opens the members popup (jump to any
    -- volume's artifacts), the same idiom the artifact viewers' "→ Group" uses.
    local group_button = nil
    if not is_general_context and plugin and document_path
        and settings_features.show_group_in_input ~= false
        and plugin._inBookGroup and plugin:_inBookGroup(document_path) then
        group_button = {
            text = Constants.getEmojiText("\u{1F5C2}\u{FE0F}", _("Group"), enable_emoji),
            callback = function()
                UIManager:close(input_dialog)
                if plugin then plugin.current_input_dialog = nil end
                plugin:_showGroupMembersPopup(document_path, "artifacts")
            end,
        }
    end

        -- Helper: lay out buttons in rows of 2
        local function addButtonRows(button_rows, buttons)
            local current_row = {}
            for _idx, button in ipairs(buttons) do
                table.insert(current_row, button)
                if #current_row == 2 then
                    table.insert(button_rows, current_row)
                    current_row = {}
                end
            end
            if #current_row > 0 then
                table.insert(button_rows, current_row)
            end
        end

        -- Organize into rows: chip/control rows first, then action rows of 2
        local button_rows = {}
        local control_row_set = {}
        for _idx, row in ipairs(chip_rows) do
            table.insert(button_rows, row)
            control_row_set[row] = true
        end

        -- Library context: split actions into scan-based and selection-based zones
        if input_context == "library" then
            -- Classify actions
            local scan_buttons = {}
            local selection_buttons = {}
            for _idx, button in ipairs(action_buttons) do
                local action = button.prompt_type and prompts[button.prompt_type]
                local is_scan = action and action.requires
                    and type(action.requires) == "table"
                local scan_req = false
                if is_scan then
                    for _idx2, req in ipairs(action.requires) do
                        if req == "library" then scan_req = true; break end
                    end
                end
                if scan_req then
                    table.insert(scan_buttons, button)
                else
                    table.insert(selection_buttons, button)
                end
            end

            -- Library scan zone: folder button + scan actions
            -- Previously gated by library_toggle_on; now always visible, hideable via gear menu
            local hide_scan = settings_features.hide_library_scan_actions == true
            if not hide_scan then
                local session_state = configuration.features._session_library or {}
                local perm_folders = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
                local perm_folder_list = perm_folders.library_scan_folders or {}
                local adhoc_folders = session_state.adhoc_folders or {}
                local disabled_set = session_state.disabled_folders or {}
                local active_count = 0
                for _idx2, pf in ipairs(perm_folder_list) do
                    if not disabled_set[pf] then active_count = active_count + 1 end
                end
                active_count = active_count + #adhoc_folders
                local total_count = #perm_folder_list + #adhoc_folders
                local library_label
                if total_count == 0 then
                    library_label = _("Library Scan ▾")
                elseif active_count == total_count then
                    library_label = T(_("Library Scan (%1) ▾"), total_count)
                else
                    library_label = T(_("Library Scan (%1/%2) ▾"), active_count, total_count)
                end
                table.insert(button_rows, {{
                    text = library_label,
                    opens_menu = true,
                    callback = function()
                        if library_toggle_on then
                            showLibraryFolderPopup()
                        else
                            UIManager:show(InfoMessage:new{
                                text = _("The library scan actions are off: Library Scan is set to Never (Settings → Privacy & Data → Library Scan).\n\nIf you don't need these actions, you can hide this section from the gear menu."),
                            })
                        end
                    end,
                }})

                -- Scan-based action rows (grayed out via isActionAvailable when prerequisites not met)
                addButtonRows(button_rows, scan_buttons)
            end

            -- Item selection row (single button, opens popup with view/edit + add presets)
            local books = configuration and configuration.features and configuration.features.books_info
            local book_count = books and #books or 0
            local items_label
            if book_count == 0 then
                items_label = _("Items ▾")
            else
                items_label = T(_("Items (%1) ▾"), book_count)
            end
            table.insert(button_rows, {{
                text = items_label,
                opens_menu = true,
                callback = function()
                    showAddBooksMenu()
                end,
            }})

            -- Selection-based action rows
            addButtonRows(button_rows, selection_buttons)

            -- Artifact button
            if artifact_button then
                table.insert(button_rows, { artifact_button })
            end
        else
            -- Non-library contexts: flat layout
            addButtonRows(button_rows, action_buttons)

            -- Artifact/Group pairing: fill the last odd row, else start one.
            -- Artifacts first (the more common destination), Group beside it —
            -- the two together make one navigation row.
            local nav_buttons = {}
            if artifact_button then nav_buttons[#nav_buttons + 1] = artifact_button end
            if group_button then nav_buttons[#nav_buttons + 1] = group_button end
            for _idx, nav_button in ipairs(nav_buttons) do
                local last_row = button_rows[#button_rows]
                if last_row and #last_row == 1 and not control_row_set[last_row] then
                    table.insert(last_row, nav_button)
                else
                    table.insert(button_rows, { nav_button })
                end
            end
        end

        -- Non-bold buttons for lighter visual feel
        for _ri, btn_row in ipairs(button_rows) do
            for _bi, btn in ipairs(btn_row) do
                btn.font_bold = false
            end
        end

        -- (a menu or a picker any of them opens stands over the keyboard)
        return require("koassistant.ui.window_buttons").overKeyboard(button_rows,
            function() return input_dialog end)
    end

    -- Refresh dialog by close-and-reopen (reinit loses title bar X and causes visual glitches)
    refreshInputDialog = function()
        if not input_dialog then return end
        local current_text = input_dialog:getInputText()
        -- Suppress the leave-stash (input safety net): this is an internal
        -- close-and-reopen, not a user exit — the text is carried straight back
        -- via initial_input, so it must NOT churn plugin._last_input.
        input_dialog._koa_internal_close = true
        UIManager:close(input_dialog)
        if plugin then plugin.current_input_dialog = nil end
        -- What was changed from inside this window counts in it, also where it has a
        -- configuration of its own (B1107)
        if plugin and plugin.refreshRunConfig then plugin:refreshRunConfig(configuration) end
        -- Re-set transient flags for the reopen
        if configuration and configuration.features then
            if is_xray_chat then configuration.features._xray_chat_context = true end
            if hide_artifacts then configuration.features._hide_artifacts = true end
            if exclude_action_flags then configuration.features._exclude_action_flags = exclude_action_flags end
            if xray_context_prefix then configuration.features._xray_context_prefix = xray_context_prefix end
            if show_all_actions then configuration.features._show_all_actions = true end
            -- Preserve false too: an explicit "Spoilers OK" tap must survive the
            -- refresh even when the book/global setting would re-seed it to on
            -- (was true-only — the chip could never be toggled OFF under a
            -- spoiler-on book/global setting; every tap refreshed back to on).
            if session_spoiler_free ~= nil then configuration.features._session_spoiler_free = session_spoiler_free end
            -- Same explicit-false preservation for tools.
            if session_book_tools ~= nil then configuration.features._session_book_tools = session_book_tools end
            -- Web: same explicit-false preservation as tools.
            if session_web_search ~= nil then configuration.features._session_web_search = session_web_search end
            -- Scope-chip state is config-resident; this marker keeps it across the reopen
            -- (a fresh open clears it — see the consume block at the dialog top).
            configuration.features._session_keep_scope = true
            -- (The pre-extracted selection window survives the reopen by itself — it
            -- lives on configuration.features until consumed at dispatch/Send.)
        end
        showChatGPTDialog(ui_instance, highlighted_text, configuration, nil, plugin, book_metadata, current_text)
    end

    -- Show the dialog with the button rows
    local is_multi = config and config.features and config.features.is_library_context
    local multi_count = is_multi and config.features.books_info and #config.features.books_info or 0
    local has_scan = library_toggle_on and (has_session_scan or has_permanent_folders)
    local dialog_title
    local input_hint_text

    -- Rolling context-sensitive hint suggestions
    local function pickHint(hints)
        return hints[(os.time() % #hints) + 1]
    end

    if is_multi then
        if has_scan and multi_count > 0 then
            dialog_title = T(multi_count == 1 and _("Library Chat/Action \xC2\xB7 %1 item") or _("Library Chat/Action \xC2\xB7 %1 items"), multi_count)
            input_hint_text = pickHint({
                _("Chat about your library and selected items..."),
                _("\"Something exciting to read next\""),
                _("\"How do these books connect?\""),
                _("\"A short, light book from my library\""),
            })
        elseif has_scan then
            dialog_title = _("Library Chat/Action")
            input_hint_text = pickHint({
                _("Chat about your library..."),
                _("\"What should I read next?\""),
                _("\"What are my reading blind spots?\""),
                _("\"A book I've been neglecting\""),
            })
        elseif multi_count > 0 then
            dialog_title = T(multi_count == 1 and _("Library Chat/Action \xC2\xB7 %1 item") or _("Library Chat/Action \xC2\xB7 %1 items"), multi_count)
            input_hint_text = pickHint({
                _("Chat about your selected items..."),
                _("\"How do these books connect?\""),
                _("\"Which should I read first?\""),
                _("\"What's unique about each one?\""),
            })
        elseif library_toggle_on then
            -- Toggle on but no folders configured yet
            dialog_title = _("Library Chat/Action")
            input_hint_text = _("Add library scan folders or items to run any action...")
        else
            -- Toggle off
            dialog_title = _("Library Chat/Action")
            input_hint_text = _("Add items to chat about them or run any action...")
        end
    else
        -- Context-specific titles (A9 sitting 2026-08-17). input_context is the
        -- safe discriminator: X-Ray chat is its OWN context value (titled since
        -- the same-day follow-up) and artifact chat never reaches this dialog,
        -- so general/library-side entries keep the generic title deliberately.
        local picture = require("koassistant.request.pictures").passage(configuration.features, highlighted_text)
        if picture then
            -- (B085: what the menu under the picture is called)
            dialog_title = T(_("KOAssistant: %1"), require("koassistant.ui.picture_menu").name(picture.record))
        elseif input_context == "highlight" then
            dialog_title = _("KOAssistant: Highlight")
        elseif input_context == "book" then
            dialog_title = _("KOAssistant: Book")
        elseif input_context == "book_filebrowser" then
            dialog_title = _("KOAssistant: Book (not open)")
        elseif input_context == "xray_chat" then
            dialog_title = configuration.features._window_chat
                and require("koassistant.ui.window_chat").dialogTitle(configuration.features._window_chat)
                or _("KOAssistant: X-Ray Chat")
        else
            dialog_title = _("KOAssistant Actions")
        end
        -- Rolling hints — a fresh pick per dialog open (the hint is the input
        -- field's placeholder; it cannot change while the dialog is up). The
        -- empty-input-Send hint is gated on the HIGHLIGHT input context, not on
        -- highlighted_text (book launches can carry a text payload too —
        -- maintainer 2026-07-19); book/general empty Send stays blocked by the
        -- Send guard, so the hint would be wrong there.
        local hints = {
            _("Type your question or additional instructions for any action..."),
            _("Tip: long-press toolbar buttons for their settings, action buttons for descriptions..."),
            _("Tip: your typed input is kept if you close this. Reopen and use the gear to restore it..."),
        }
        if input_context == "highlight" then
            -- Empty-input Send is first-class on a highlight — "talk about this"
            -- (controls_parity_plan.md §9.3): lead the rotation with it.
            table.insert(hints, 1, picture and _("Just tap Send to discuss the picture, or type a question...")
                or _("Just tap Send to discuss the highlighted text, or type a question..."))
        end
        input_hint_text = pickHint(hints)
    end
    input_dialog = InputDialog:new{
        title = dialog_title,
        input = initial_input or "",
        input_hint = input_hint_text,
        input_type = "text",
        buttons = buildInputDialogButtons(),
        allow_newline = true,
        input_multiline = true,
        -- Three lines and no blank rest of a fourth, scaled by screen size
        -- (like fonts) so the box holds the same number of lines across
        -- e-readers / phones / desktop.
        text_height = Screen:scaleBySize(80),
        -- Settings icon in title bar — opens anchored gear menu
        title_bar_left_icon = "appbar.settings",
        title_bar_left_icon_tap_callback = function()
            input_dialog:onCloseKeyboard()
            local gear_menu
            local gear_buttons = {
                {{ text = _("Choose and Sort Actions…"), callback = function()
                    UIManager:close(gear_menu)
                    if not plugin then return end
                    local PromptsManager = require("koassistant.ui.prompts_manager")
                    PromptsManager:new(plugin):showInputActionsManager(input_context, function()
                        -- Defer refresh to next tick so sorting manager is fully removed first
                        UIManager:nextTick(function()
                            refreshInputDialog()
                        end)
                    end)
                end }},
                {{ text = show_all_actions and _("Show Fewer Actions") or _("Show More Actions…"),
                    enabled = show_all_actions or has_more_actions,
                    callback = function()
                    UIManager:close(gear_menu)
                    show_all_actions = not show_all_actions
                    refreshInputDialog()
                end }},
            }
            -- Your model first (B346): the highlight menu's model button. The
            -- list stacks on this menu; a pick switches your model for good,
            -- then the menu closes and the dialog reopens on it (the chips can
            -- change with the model). Quick Settings after it. The two rows
            -- are every sending window's (ModelSwitch.gearRows, B806)
            if plugin then
                local top = require("koassistant.ui.model_switch").gearRows(plugin, {
                    close = function() UIManager:close(gear_menu) end,
                    after = function() refreshInputDialog() end,
                    picked = configuration.features._picture ~= nil,
                    -- The AI response language of the chat this window starts
                    -- (B893): on the config through the dialog's life, as Send
                    -- book info; the dispatch takes it to the chat's own copy
                    language = {
                        picked = function() return configuration.features._session_language end,
                        follows = function()
                            return (BookSettings.followResponseLanguage(configuration.features,
                                document_path and require("koassistant.storage.doc_settings").resolve(document_path, ui_instance),
                                document_path, ui_instance))
                        end,
                        pick = function(language) configuration.features._session_language = language end,
                    },
                })
                for i = #top, 1, -1 do table.insert(gear_buttons, 1, top[i]) end
            end
            -- Input safety net: recover the last typed input after a failed/cancelled send
            -- or a wrong-options mistap (stashed on plugin._last_input at Send). Only shown
            -- when something is stashed. Appends when the field already has text (never
            -- clobbers), sets it when empty (the common post-failure case).
            if plugin and plugin._last_input and plugin._last_input ~= "" then
                table.insert(gear_buttons, {{ text = _("Restore last input"), callback = function()
                    UIManager:close(gear_menu)
                    local cur = input_dialog:getInputText()
                    if cur and cur ~= "" then
                        input_dialog:addTextToInput(plugin._last_input)
                    else
                        input_dialog:setInputText(plugin._last_input)
                    end
                end }})
            end
            -- Which buttons the toolbar shows, and their order: one list for every
            -- input window (also Settings: Menus & Buttons), so a chip this window
            -- has no use for says so on its line. The conditions are the chips' own
            -- (chip_defs: a builder that answers nil)
            table.insert(gear_buttons, {{ text = _("Toolbar Buttons…"), callback = function()
                UIManager:close(gear_menu)
                if not plugin then return end
                local f = (configuration and configuration.features) or {}
                local book_or_highlight = not f.is_general_context and not f.is_library_context
                -- (THIS window's book is the open one: B387)
                local open_book = book_or_highlight and has_open_book
                require("koassistant.ui.prompts_manager"):new(plugin):showToolbarButtonsManager(function()
                    -- (the next tick: the list is off the screen first)
                    UIManager:nextTick(function() refreshInputDialog() end)
                end, {
                    book_tools = not open_book,
                    scope = not open_book or is_xray_chat,
                    spoiler = not book_or_highlight,
                })
            end }})
            -- Book Settings entry — only when a book is in scope (book/highlight contexts)
            if document_path then
                table.insert(gear_buttons, {{ text = _("Book Settings"), callback = function()
                    UIManager:close(gear_menu)
                    BookSettings.show({
                        plugin = plugin,
                        ui = ui_instance,
                        document_path = document_path,
                        on_close = function() refreshInputDialog() end,
                    })
                end }})
            end
            -- Send book info (2026-10-19): a check mark when the Book info in
            -- effect goes with this chat's messages and actions; a tap switches
            -- it for this chat alone (_session_book_info, which lives on the
            -- config through the dialog's life like _session_quick_answer:
            -- consumed at the dispatch, ended by the dialog's close, scrubbed at
            -- the other entries), a hold opens the setting (For this book /
            -- Global). Not in the closed book's dialog, whose actions answer
            -- from what the AI knows and cannot run without the title (the
            -- maintainer, 2026-10-19). Inline requires (upvalue cap).
            if document_path and input_context ~= "book_filebrowser" then
                local bi_ds = require("koassistant.storage.doc_settings").resolve(document_path, ui_instance)
                local bi_on = BookSettings.resolveBookInfoLevel(bi_ds, configuration.features) ~= "none"
                table.insert(gear_buttons, {{
                    text = (bi_on and "\u{2713} " or "") .. _("Send book info"),
                    callback = function()
                        UIManager:close(gear_menu)
                        configuration.features._session_book_info = not bi_on
                        refreshInputDialog()
                    end,
                    hold_callback = function()
                        UIManager:close(gear_menu)
                        BookSettings.showBookInfoPicker({
                            plugin = plugin, ui = ui_instance, document_path = document_path,
                            on_close = function()
                                configuration.features._session_book_info = nil
                                refreshInputDialog()
                            end,
                        })
                    end,
                }})
            end
            -- Library context: toggle to hide/show library scan actions
            if input_context == "library" then
                local cur_features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
                local is_hidden = cur_features.hide_library_scan_actions == true
                table.insert(gear_buttons, {{ text = is_hidden and _("Show Library Scan Actions") or _("Hide Library Scan Actions"),
                    callback = function()
                    UIManager:close(gear_menu)
                    if plugin and plugin.settings then
                        local f = plugin.settings:readSetting("features") or {}
                        f.hide_library_scan_actions = f.hide_library_scan_actions ~= true
                        plugin.settings:saveSetting("features", f)
                        plugin.settings:flush()
                        refreshInputDialog()
                    end
                end }})
            end
            gear_menu = ButtonDialog:new{
                buttons = gear_buttons,
                shrink_unneeded_width = true,
                anchor = function()
                    return input_dialog.title_bar.left_button.image.dimen, true
                end,
            }
            UIManager:show(gear_menu)
        end,
    }

    -- (The old spoiler-free / book-tools checkboxes were replaced by the session chips
    -- row built in buildInputDialogButtons — book_scoped_controls_plan.md §4.)

    -- Add close X to title bar (InputDialog doesn't natively pass close_callback to TitleBar)
    -- Also use regular weight font for title (default x_smalltfont is NotoSans-Bold)
    local Font = require("ui/font")
    input_dialog.title_bar.close_callback = function()
        UIManager:close(input_dialog)
        if plugin then
            plugin.current_input_dialog = nil
            plugin._session_scan_folders = nil
        end
        if configuration and configuration.features then
            configuration.features._session_library = nil
            -- The dialog's Send book info switch ends with it, its AI response
            -- language pick (B893), and the chat's allowance (B395)
            configuration.features._session_book_info = nil
            configuration.features._session_language = nil
            configuration.features._data_once = nil
        end
    end
    input_dialog.title_bar.title_face = Font:getFace("smallinfofont")
    input_dialog.title_bar:init()

    -- A little air above the window. KOReader centers it in the room its keyboard
    -- leaves (kept free before the keyboard is up, too) and puts one that is
    -- taller than that at the very top edge; most of ours are. Counting the air
    -- as part of the window's own height keeps it, as far as the screen has it
    do
        local room, tall = input_dialog[1].dimen, input_dialog.dialog_frame:getSize().h
        local air = math.min(require("ui/size").padding.large, math.floor((Screen:getHeight() - tall) / 2))
        if air > 0 then room.h = math.max(room.h, tall + 2 * air) end
    end

    -- Lighter input field border (default is COLOR_DARK_GRAY; use mid-gray for subtlety)
    local Blitbuffer = require("ffi/blitbuffer")
    input_dialog._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY

    -- Enable tap-outside-to-close (InputDialog's onCloseDialog looks for id="close" button
    -- which we removed; override to close directly)
    input_dialog.onCloseDialog = function()
        UIManager:close(input_dialog)
        if plugin then
            plugin.current_input_dialog = nil
            plugin._session_scan_folders = nil
        end
        if configuration and configuration.features then
            configuration.features._session_library = nil
            -- The dialog's Send book info switch ends with it, its AI response
            -- language pick (B893), and the chat's allowance (B395)
            configuration.features._session_book_info = nil
            configuration.features._session_language = nil
            configuration.features._data_once = nil
        end
        return true
    end

    -- A change of the screen (a turned Android device, a resized window): the
    -- dialog is rebuilt for the new size with its text. On the next tick,
    -- never inside the event: KOReader BROADCASTS a resize to every window and
    -- starts over whenever a new window appears, so a dialog that replaced
    -- itself inside its handler was told again as the new dialog, and again,
    -- and the app hung (25,000 rebuilds in the first resize run in the real
    -- app). Once per dialog, and not for one that was closed meanwhile
    input_dialog.onScreenResize = function(self, dimen)
        if not self._koa_resize_pending then
            self._koa_resize_pending = true
            UIManager:nextTick(function()
                if not self._koa_closed then refreshInputDialog() end
            end)
        end
        return true
    end
    input_dialog.onSetRotationMode = function(self, rotation)
        return self:onScreenResize(nil)
    end

    -- Input safety net (leave-stash): exiting the input window with text typed saves it
    -- for recovery via gear → Restore last input — so the user can leave to copy more
    -- text or re-read something, then come back. Both user-exit paths (title-bar X ~8080,
    -- tap-outside ~8100) route through UIManager:close → onCloseWidget, so wrapping it
    -- catches them all. Internal close-and-reopen (refreshInputDialog, rotation) sets
    -- _koa_internal_close so it is skipped; Send/action closes already stash via their own
    -- paths (redundant-harmless here). Read the text before teardown; pcall for safety.
    local koaOrigOnCloseWidget = input_dialog.onCloseWidget
    input_dialog.onCloseWidget = function(self_dlg)
        self_dlg._koa_closed = true  -- a rebuild waiting for its tick stands down
        if plugin and not self_dlg._koa_internal_close then
            local ok, txt = pcall(function() return self_dlg:getInputText() end)
            if ok and txt and txt ~= "" then plugin._last_input = txt end
        end
        return koaOrigOnCloseWidget(self_dlg)
    end

    -- If a prompt_type is specified, automatically trigger it after dialog is shown
    if prompt_type then
        UIManager:show(input_dialog)
        UIManager:scheduleIn(0.1, function()
            UIManager:close(input_dialog)

            -- Find and trigger the corresponding button
            for _idx, row in ipairs(input_dialog.buttons or {}) do
                for _idx2, button in ipairs(row) do
                    if button.prompt_type == prompt_type then
                        button.callback()
                        return
                    end
                end
            end

            -- If no matching prompt found, just close
            UIManager:show(InfoMessage:new{
                text = _("Unknown prompt type: ") .. tostring(prompt_type),
                timeout = 2
            })
        end)
    else
        UIManager:show(input_dialog)
        -- Store reference so other entry points can close this dialog if needed
        if plugin then
            plugin.current_input_dialog = input_dialog
        end
    end
end

-- Calculate current reading progress as a decimal (0.0-1.0) directly from the document
-- Lightweight alternative to ContextExtractor:getReadingProgress() for quick checks
local function getProgressDecimal(ui)
    if not ui or not ui.document then return nil end
    local total_pages = ui.document.info and ui.document.info.number_of_pages or 0
    if total_pages == 0 then return nil end
    local current_page = require("koassistant.request.context_extractor").currentPage(ui) or 1
    -- Flow-aware progress when hidden flows active
    if ui.document.hasHiddenFlows and ui.document:hasHiddenFlows() then
        local visible_at_or_before = 0
        local total_visible = 0
        for page = 1, total_pages do
            if ui.document:getPageFlow(page) == 0 then
                total_visible = total_visible + 1
                if page <= current_page then
                    visible_at_or_before = visible_at_or_before + 1
                end
            end
        end
        if total_visible > 0 then
            return visible_at_or_before / total_visible
        end
    end
    return current_page / total_pages
end

-- Open X-Ray browser with cached data and metadata
-- Returns the XrayBrowser module for chaining (e.g., showItemDetail, showSearchResults)
local function openXrayBrowserFromCache(ui, data, cached, config, plugin, book_metadata, best, cleanup_widgets, document_path)
    local XrayBrowser = require("koassistant.xray.xray_browser")
    local ActionCache = require("koassistant.artifacts.action_cache")
    local Notification = require("ui/widget/notification")
    local config_features = (config or {}).features or {}
    -- The lookup's target book — may differ from the open document (chat-
    -- launched lookups); the browser identity AND the delete callback must
    -- key on it, never on whatever the reader happens to have open
    local target_file = document_path or (ui and ui.document and ui.document.file)

    local book_title = (book_metadata and book_metadata.title) or ""
    local source_label = cached.used_book_text == false
        and _("Based on AI training data knowledge")
        or _("Based on extracted document text")
    local formatted_date = cached.timestamp
        and os.date("%Y-%m-%d %H:%M", cached.timestamp)

    local browser_metadata = {
        title = book_title,
        progress = cached.progress_decimal and
            (math.floor(cached.progress_decimal * 100 + 0.5) .. "%"),
        model = cached.model,
        timestamp = cached.timestamp,
        book_file = target_file,
        -- the X-Ray's stamps: what its entries and chats send (B395 slice 5)
        used_book_text = cached.used_book_text,
        used_highlights = cached.used_highlights,
        used_annotations = cached.used_annotations,
        enable_emoji = config_features.enable_emoji_icons == true,
        configuration = config,
        plugin = plugin,
        source_label = source_label,
        formatted_date = formatted_date,
        progress_decimal = cached.progress_decimal,
        full_document = cached.full_document,
        previous_progress = cached.previous_progress_decimal and
            (math.floor(cached.previous_progress_decimal * 100 + 0.5) .. "%"),
        merged_from_books = cached.merged_from_books,
        merged_from = cached.merged_from,
        xray_categories = cached.xray_categories,
        -- (Full View's About this result…, in the words a reopened X-Ray shows)
        info_popup_text = plugin and plugin.cacheInfoText and plugin.cacheInfoText(cached) or nil,
        cache_metadata = {
            cache_type = "xray",
            book_title = book_title,
            progress_decimal = cached.progress_decimal,
            model = cached.model,
            timestamp = cached.timestamp,
            used_annotations = cached.used_annotations,
            used_book_text = cached.used_book_text,
        },
    }

    -- Section X-Ray: set scope metadata and override progress display
    if best and best.is_section then
        -- Its pages in this layout where its book is the open one (identity-
        -- guarded: another open book's pages would be garbage for this one)
        local doc = ui and ui.document
        if doc and target_file and doc.file ~= target_file then doc = nil end
        local scope_start, scope_end = ActionCache.getSectionPageRange(cached, doc)
        browser_metadata.scope = {
            label = best.label or cached.scope_label,
            start_page = scope_start,
            end_page = scope_end,
            page_summary = ActionCache.reconvertPageSummary(cached, doc),
            cache_key = best.key,
        }
        browser_metadata.progress = _("Complete")
        browser_metadata.full_document = true
    end

    -- Pass cleanup widgets so browser can close them when launching book text search
    browser_metadata._cleanup_widgets = cleanup_widgets

    -- The reader's UI only when the open book IS the lookup's book (main.lua's
    -- artifact path does the same): with another book open, an entry page
    -- would list that book's highlights and "Chat about this" would frame and
    -- save the entry's chat as the open book's (B387)
    local browser_ui = ui
    if browser_ui and browser_ui.document and target_file
            and browser_ui.document.file ~= target_file then
        browser_ui = nil
    end

    XrayBrowser:show(data, browser_metadata, browser_ui, function(keep_versions)
        -- Round 28: ONE lineage-delete helper (ActionCache.deleteXray) — doc-level
        -- key, the per-action "xray" entry (a doc-key-only clear leaves an entry
        -- background auto-update resurrects from), wiki entries and the ladder;
        -- the archived versions only when the reader chose so in the confirm.
        -- target_file, NOT ui.document.file: a cross-book lookup deleting the
        -- OPEN book's X-Ray would be silent data loss (2026-08-13)
        ActionCache.deleteXray(target_file, { keep_versions = keep_versions })
        require("koassistant.books.book_settings").clearXrayLineageState(
            SafeDocSettings.resolve(target_file, ui), config and config.features)
        UIManager:show(Notification:new{
            text = keep_versions and _("X-Ray deleted, archived versions kept")
                or T(_("%1 deleted"), "X-Ray"),
            timeout = 2,
        })
    end)
    return XrayBrowser
end

-- S1 (ref #90): the carried tier for lookups — the MAIN artifact's dormant
-- ledger. Parsed lazily: the searched artifact may be a section, which never
-- holds a ledger; when the caller already parsed the main artifact, reuse it.
local function mainLedgerData(document_path, maybe_main_data, best)
    if best and not best.is_section and maybe_main_data then return maybe_main_data end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local XrayParser = require("koassistant.xray.xray_parser")
    local main = ActionCache.getXrayCache(document_path)
    if not (main and main.result and XrayParser.isJSON(main.result)) then return nil end
    local data = XrayParser.parse(main.result)
    if not data or data.error then return nil end
    XrayParser.mergeUserAliases(data, ActionCache.matchOverlay(document_path))
    return data
end

-- Land on one carried stub's page: browser root (main artifact) under the
-- carried list under the stub — its natural group, mirroring the exact
-- landing's stacked-on-home-category rule.
local function openCarriedStubDetail(ui, main_data, config, plugin, book_metadata,
        cleanup_widgets, document_path, stub_idx, stub)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local main = ActionCache.getXrayCache(document_path)
    if not (main and main.result) then return end
    local XrayBrowser = openXrayBrowserFromCache(ui, main_data, main, config, plugin,
        book_metadata, { entry = main }, cleanup_widgets, document_path)
    XrayBrowser:showDormantList({ flat = true })
    local rows = XrayBrowser:_dormantRows()
    local display_i
    for ri, r in ipairs(rows) do
        if r.idx == stub_idx then
            display_i = ri
            break
        end
    end
    XrayBrowser:showDormantDetail(stub_idx, stub,
        display_i and { rows = rows, index = display_i } or nil)
end

-- The carried tier's miss handling, shared by the lookup's no-result seams:
-- an exact stub goes straight to its page (a chooser when several share the
-- handle across families); substring-only stubs land on the main results
-- list, where the carried group renders. Returns true when it presented
-- something (the caller's own no-results UI stands down).
local function carriedLookupHandled(ui, mdata, query, config, plugin,
        book_metadata, cleanup_widgets, document_path)
    local XrayParser = require("koassistant.xray.xray_parser")
    local cw = cleanup_widgets and #cleanup_widgets > 0 and cleanup_widgets or nil
    local ex = XrayParser.searchLedger(mdata, query, { exact = true })
    if #ex == 1 then
        openCarriedStubDetail(ui, mdata, config, plugin, book_metadata, cw,
            document_path, ex[1].stub_idx, ex[1].stub)
        return true
    end
    if #ex > 1 then
        local chooser
        local rows, texts = {}, {}
        for i, s in ipairs(ex) do
            texts[i] = { name = s.stub.name, item = s.stub,
                what = T(_("Carried from %1"), s.source_title or _("earlier books")) }
        end
        texts = require("koassistant.xray.xray_card").choiceTexts(texts)
        for i, s in ipairs(ex) do
            local captured = s
            rows[#rows + 1] = { {
                text = texts[i],
                align = "left",
                callback = function()
                    UIManager:close(chooser)
                    openCarriedStubDetail(ui, mdata, config, plugin, book_metadata, cw,
                        document_path, captured.stub_idx, captured.stub)
                end,
            } }
        end
        rows[#rows + 1] = { { text = _("Close"), callback = function() UIManager:close(chooser) end } }
        chooser = ButtonDialog:new{
            title = T(_("\"%1\" matches %2 carried entries"), query, #ex),
            buttons = rows,
        }
        UIManager:show(chooser)
        return true
    end
    if #XrayParser.searchLedger(mdata, query, { skip_description = true }) > 0 then
        local ActionCache = require("koassistant.artifacts.action_cache")
        local main = ActionCache.getXrayCache(document_path)
        if main and main.result then
            local XrayBrowser = openXrayBrowserFromCache(ui, mdata, main, config, plugin,
                book_metadata, { entry = main }, cw, document_path)
            XrayBrowser:showSearchResults(query, true)
            return true
        end
    end
    return false
end

-- Read-only view of an entry found in an EARLIER book's X-Ray (S2, ref
-- #90): the card's full-detail body (provenance line + item detail +
-- background lines) plus the two actions — open that book's X-Ray at the
-- entry, or carry the entry into THIS book's carried list (the manual
-- single-entity seed: consent-gated like the create-time seed, no model
-- request, wake-pass merges it when an update later brings the entity).
-- Reached from the card tap-through, the lookup's exact hits, the
-- predecessor results list and the earlier-books sweep.
-- @param opts table { ui, config, plugin, book_metadata, cleanup_widgets,
--   document_path (CURRENT book), hit (XrayCard.memberHit's),
--   before_open (fn, G2 round 2: run before "Open in <title>'s X-Ray"
--   switches — the group members popup retires the origin browser there,
--   the browser being a singleton), return_to (Q16 descriptor for that
--   switch: the other X-Ray's up-arrow at root reopens the origin) }
local function showPredecessorEntity(opts)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local XrayCard = require("koassistant.xray.xray_card")
    local XrayParser = require("koassistant.xray.xray_parser")
    local hit = opts.hit
    local pred_entry = hit.pred_file and ActionCache.getXrayCache(hit.pred_file) or nil
    local viewer
    local action_row = {}
    if pred_entry and pred_entry.result and opts.plugin then
        action_row[#action_row + 1] = {
            text = T(_("Open in %1's X-Ray"), hit.pred_title or _("that book")),
            callback = function()
                UIManager:close(viewer)
                if not hit.pred_stub then
                    -- The members-popup jump recipe: land on the entity, one
                    -- fallback level at a time (a stub target skips this and
                    -- opens at the root — stubs live in the carried list)
                    require("koassistant.xray.xray_browser")._pending_navigate_to = {
                        category_key = hit.category_key,
                        item_name = hit.name,
                        item_aliases = type(hit.item) == "table" and XrayParser.otherNames(hit.item) or {},
                        book_file = hit.pred_file,
                        fallback = true,
                    }
                end
                if opts.before_open then opts.before_open() end
                if opts.return_to then
                    local rt = {}
                    for k, v in pairs(opts.return_to) do rt[k] = v end
                    rt.target = hit.pred_file
                    require("koassistant.xray.xray_browser")._pending_return_to = rt
                end
                opts.plugin:showCacheViewer({ name = _("X-Ray"), key = "_xray_cache",
                    data = pred_entry, book_title = hit.pred_title, file = hit.pred_file })
            end,
        }
    end
    local live = ActionCache.getXrayCache(opts.document_path)
    local live_data = live and live.result and XrayParser.isJSON(live.result)
        and XrayParser.parse(live.result) or nil
    if live_data and live_data.error then live_data = nil end
    -- Q14 (device round 4): already here, in either form, is said instead
    -- of offered — the whole-chain list shows an earlier book's entry even
    -- after it was carried. Both by the entry's family: the character "the
    -- Warden" is not this book's term "Warden"
    local state
    if live_data then
        local others = type(hit.item) == "table" and XrayParser.otherNames(hit.item) or {}
        -- Whether it is an entry here is the carry's own rule (B1026), with the
        -- reader's Never pairs (B580). It is asked with everybody of that
        -- book: one of them may be the entry this one shares a name with
        local rows = { { name = hit.name, aliases = others, category = hit.category_key, item = hit.item } }
        if hit.within and not hit.pred_stub then rows = XrayParser.entriesAsRows(hit.within.data) end
        XrayParser.markNever(live_data, ActionCache.getNeverMergePairs(opts.document_path), rows)
        local whose = XrayParser.entriesOfRows(live_data, rows)
        for i, row in ipairs(rows) do
            if row.item == hit.item and whose[i] then state = "live" end
        end
        if not state then
            local names = { hit.name }
            for _idx, a in ipairs(others) do names[#names + 1] = a end
            local row, _at, unsure = XrayParser.findDormantByIdentity(live_data, names, hit.category_key)
            if row and not unsure then state = "carried" end
        end
    end
    if state == "live" then
        action_row[#action_row + 1] = { text = _("Already in this book's X-Ray"), enabled = false }
    elseif state == "carried" then
        action_row[#action_row + 1] = { text = _("Already on this book's carried list"), enabled = false }
    elseif live_data then
        action_row[#action_row + 1] = {
            text = _("Add to this book's carried list"),
            callback = function()
                local XrayMerge = require("koassistant.xray.xray_merge")
                local features = (opts.config and opts.config.features) or {}
                local provider = opts.config and opts.config.provider
                -- A local write: the carry's rule (a Never book contributes
                -- nothing; Ask is fine, nothing is sent here; B395 slice 5)
                if pred_entry and not XrayMerge.carryOk(pred_entry, features,
                        provider, hit.pred_file, opts.ui) then
                    UIManager:show(InfoMessage:new{
                        text = T(_("This entry can't be carried over: the book it comes from, %1, has its text set to Never (Book Settings, Privacy)."),
                            hit.pred_title or _("that book")),
                        timeout = 6,
                    })
                    return
                end
                local WriteBack = require("koassistant.xray.artifact_writeback")
                local ok, err, new_data = WriteBack.editLiveXray(opts.document_path,
                    function(data)
                        return XrayMerge.carryOne(data, hit.item, hit.category_key, {
                            source = hit.source_title or hit.pred_title,
                            file = hit.pred_stub and (hit.item.file or hit.pred_file)
                                or hit.pred_file,
                        })
                    end, { features = features })
                if not ok then
                    UIManager:show(InfoMessage:new{
                        text = err == "no_xray" and _("This book has no X-Ray to add it to.")
                            or _("Could not save the X-Ray."),
                        timeout = 4,
                    })
                    return
                end
                UIManager:close(viewer)
                -- A hand-added entry cancels an earlier removal (S4 tombstones)
                ActionCache.clearRemovedStub(opts.document_path, hit.name)
                local Notification = require("ui/widget/notification")
                UIManager:show(Notification:new{
                    text = T(_("Added to the carried list: %1"), hit.name),
                })
                -- Land on the fresh carried entry when the caller threaded
                -- book_metadata (the lookup paths); the card path just toasts
                if opts.book_metadata and new_data then
                    local s2, i2 = XrayParser.findDormantByIdentity(new_data, { hit.name })
                    if s2 then
                        openCarriedStubDetail(opts.ui, new_data, opts.config, opts.plugin,
                            opts.book_metadata,
                            opts.cleanup_widgets and #opts.cleanup_widgets > 0
                                and opts.cleanup_widgets or nil,
                            opts.document_path, i2, s2)
                    end
                end
            end,
        }
    end
    XrayCard.showFullDetail(hit, {
        ui = opts.ui, plugin = opts.plugin, configuration = opts.config, document_path = opts.document_path,
        buttons = #action_row > 0 and { action_row } or nil,
        on_open = function(window) viewer = window end,
        -- (of a name tapped in its text, over this page; a switch to that
        -- book's X-Ray from there leaves this one too)
        on_full = function(other)
            local o = {}
            for k, v in pairs(opts) do o[k] = v end
            o.hit = other
            o.before_open = function()
                UIManager:close(viewer)
                if opts.before_open then opts.before_open() end
            end
            showPredecessorEntity(o)
        end,
    })
end

-- Grouped results Menu for earlier-book hits (S2/S3): a "From <title>"
-- header per book, rows open the read-only predecessor entry view. groups =
-- { { file, title, entry, rows = { hit, ... } } }, nearest book first.
local showEarlierBooksSweep
-- S5 (ref #90): the reveal for later books in the series — the in-book
-- "next checkpoint behind a confirm" pattern applied across books. Offered
-- on every lookup list whenever this book's spoiler protection is holding
-- later X-Rayed books back, regardless of hits (so the offer itself says
-- nothing about the query); the confirmed sweep walks every group book,
-- later ones labeled. Marks, cards and the selection intercept never show
-- later books under protection — "later books" has no bound.
-- S7 (2026-09-04, maintainer): ONE book per confirm, following the chain.
-- `nextLaterBook(opts)` = the nearest X-Rayed later book the chain does not
-- reach and `opts.reveal` confirms have not yet revealed (nil = nothing held
-- back); the row names it, the confirm names it, and the reveal page carries
-- the row for the book after it. A reveal never sticks: every search starts
-- from the chain again. Each reveal is its OWN page holding only that book's
-- hits, stacked on the page it was confirmed from (maintainer 2026-09-04:
-- one book per confirm = one book per page; back = the previous book).
local function nextLaterBook(opts)
    if not opts.document_path then return nil end
    return require("koassistant.artifacts.action_cache").nextHeldBackLaterXray(opts.document_path, opts.reveal or 0)
end
local function bookLabel(book)
    return book.title or (book.file and book.file:match("([^/]+)$")) or "?"
end
local function laterBookRowText(book)
    return T(_("Search %1 too (may contain spoilers)…"), bookLabel(book))
end
local function confirmLaterBooksSweep(opts)
    local book = nextLaterBook(opts)
    if not book then return end
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = T(_("%1 comes later in the series and can reveal what happens in the books before it. Search it anyway?"), bookLabel(book)),
        ok_text = _("Search this book"),
        ok_callback = function()
            local o = {}
            for k, v in pairs(opts) do o[k] = v end
            o.reveal = (opts.reveal or 0) + 1
            showEarlierBooksSweep(o)
        end,
    })
end
local function predGroupsMenu(opts, groups, title)
    local Menu = require("ui/widget/menu")
    local items = {}
    -- One row for every list of results (the browser's builder): a line of
    -- description under each name, or the names alone (B906)
    local XrayBrowser = require("koassistant.xray.xray_browser")
    local described = XrayBrowser.describedRows(opts.config and opts.config.features)
    for _g, g in ipairs(groups) do
        table.insert(items, XrayBrowser.headingRow(
            g.direction == "later" and T(_("From %1 (later in the series)"), g.title)
                or T(_("From %1"), g.title), described))
        for _r, ghit in ipairs(g.rows) do
            local captured = ghit
            local match_label = captured.category_label or ""
            if captured.match_field == "alias" then
                match_label = match_label .. " (" .. _("alias") .. ")"
            end
            local row = XrayBrowser.resultRow({
                name = captured.name, item = captured.item, category_key = captured.category_key,
                label = match_label, match_field = captured.match_field, indent = true,
            }, described)
            row.callback = function()
                showPredecessorEntity{
                    ui = opts.ui, config = opts.config, plugin = opts.plugin,
                    book_metadata = opts.book_metadata,
                    cleanup_widgets = opts.cleanup_widgets,
                    document_path = opts.document_path,
                    hit = captured,
                }
            end
            table.insert(items, row)
        end
    end
    local next_book = nextLaterBook(opts)
    if next_book then
        table.insert(items, {
            text = laterBookRowText(next_book),
            bold = true,
            separator = true,
            -- The next book's page stacks on this one (S7)
            callback = function() confirmLaterBooksSweep(opts) end,
        })
    end
    local results_menu = Menu:new{
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        onScreenResize = require("koassistant.ui.full_page").onScreenResize,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    require("koassistant.ui.list_rows").fit(results_menu, XrayBrowser.listLook(opts.config and opts.config.features))
    if opts.cleanup_widgets then
        table.insert(opts.cleanup_widgets, results_menu)
    end
    UIManager:show(results_menu)
end

-- Earlier-book result groups (S3, ref #90): every earlier X-Rayed book,
-- nearest first, one group per book with hits. `exact` = exact handle
-- matching (the direct-landing pass); otherwise substring over names and
-- aliases, description skipped (noise for a lookup). Rows carry the
-- provenance the entity view and the chooser render.
local function collectPredGroups(preds, query, exact)
    local XrayParser = require("koassistant.xray.xray_parser")
    local XrayCard = require("koassistant.xray.xray_card")
    local sopts = exact and { exact = true } or { skip_description = true }
    local groups = {}
    for _idx, pred in ipairs(preds) do
        local rows = {}
        for _i, r in ipairs(XrayParser.searchAll(pred.data, query, sopts)) do
            rows[#rows + 1] = XrayCard.memberHit(pred, r)
        end
        for _i, s in ipairs(XrayParser.searchLedger(pred.data, query, sopts)) do
            rows[#rows + 1] = XrayCard.memberHit(pred, s)
        end
        if #rows > 0 then
            groups[#groups + 1] = { file = pred.file, title = pred.title,
                entry = pred.entry, rows = rows, direction = pred.direction }
        end
    end
    -- One entry once in a LIST (B910): a book's carried copy of an entry is
    -- left out when the book it was carried from is in the same walk and
    -- lists the entry itself (from the third book of a series a first-book
    -- name was listed under the first book and again under the second, as
    -- that book's carried copy). "The same entry" is the parser's identity
    -- rule on the source book's own data, never a match of two rows' names,
    -- and the source is the copy's recorded file, never a title (two books of
    -- a series may carry one title). The exact pass keeps every row: there
    -- the nearest book that holds the handle answers.
    if not exact and #groups > 1 then
        local by_file, listed = {}, {}
        for _idx, pred in ipairs(preds) do
            if type(pred.file) == "string" then by_file[pred.file] = pred end
        end
        for _idx, g in ipairs(groups) do
            local own = {}
            for _i, row in ipairs(g.rows) do
                if not row.pred_stub then own[row.item] = true end
            end
            if type(g.file) == "string" then listed[g.file] = own end
        end
        local kept_groups = {}
        for _idx, g in ipairs(groups) do
            local kept = {}
            for _i, row in ipairs(g.rows) do
                local twin = false
                local from = row.pred_stub and type(row.item) == "table" and row.item.file or nil
                if type(from) == "string" and from ~= g.file and by_file[from] and listed[from] then
                    local names = { row.item.name }
                    if type(row.item.aliases) == "table" then
                        for _a, alias in ipairs(row.item.aliases) do
                            if type(alias) == "string" and alias ~= "" then names[#names + 1] = alias end
                        end
                    end
                    local entry = XrayParser.findByIdentity(by_file[from].data, names, row.category_key)
                    twin = entry ~= nil and listed[from][entry] == true
                end
                if not twin then kept[#kept + 1] = row end
            end
            if #kept > 0 then
                g.rows = kept
                kept_groups[#kept_groups + 1] = g
            end
        end
        groups = kept_groups
    end
    return groups
end

-- "Search all earlier books…": the explicit whole-chain LIST, kept on the
-- lists where this book had hits of its own (the browser's search results).
-- The lookup's no-result seams no longer need it — predLookupHandled walks
-- the chain itself (S3).
-- True when the group walk reaches beyond earlier books (a later volume
-- while unprotected, or every member of a project) — the wording follows.
local function walkIsWide(list)
    for _idx, g in ipairs(list) do
        if g.direction ~= "earlier" then return true end
    end
    return false
end

showEarlierBooksSweep = function(opts)
    local ActionCache = require("koassistant.artifacts.action_cache")
    -- opts.reveal = the confirmed later-books reveal (S5; one book per
    -- confirm since S7): ONLY the book THIS confirm revealed — the newest
    -- revealed entry (revealed entries come in series order). Every surface
    -- carrying the confirm row already shows the earlier books' hits and the
    -- later books the chain reaches (the auto-walked lookup lists, the
    -- browser's folded groups since 2026-09-04), and the books earlier
    -- confirms revealed stay on their own pages underneath, so nothing is
    -- listed twice
    local reveal = tonumber(opts.reveal) or 0
    local preds = ActionCache.groupXrays(opts.document_path, { reveal = reveal })
    if reveal > 0 then
        local newest
        for _idx, p in ipairs(preds) do
            if p.revealed then newest = p end
        end
        preds = newest and { newest } or {}
    end
    local wide = walkIsWide(preds)
    local groups = collectPredGroups(preds, opts.query, false)
    if #groups == 0 then
        local text
        if reveal > 0 then
            text = #preds == 1
                and T(_("No results for \"%1\" in %2."), opts.query, bookLabel(preds[1]))
                or T(_("No results for \"%1\" in the later books of the series."), opts.query)
            -- The chain goes on from a no-hit page too (S7): the next book's
            -- row rides a dialog instead of a plain message
            local next_book = nextLaterBook(opts)
            if next_book then
                local dlg
                dlg = ButtonDialog:new{
                    title = text,
                    buttons = {
                        { { text = laterBookRowText(next_book), callback = function()
                            UIManager:close(dlg)
                            confirmLaterBooksSweep(opts)
                        end } },
                        { { text = _("Close"), callback = function() UIManager:close(dlg) end } },
                    },
                }
                UIManager:show(dlg)
                return
            end
        elseif wide then
            text = #preds == 1
                and T(_("No results for \"%1\" in the other book of the group."), opts.query)
                or T(_("No results for \"%1\" in the %2 other books of the group."), opts.query, #preds)
        else
            text = #preds == 1
                and T(_("No results for \"%1\" in the earlier book."), opts.query)
                or T(_("No results for \"%1\" in %2 earlier books."), opts.query, #preds)
        end
        UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
        return
    end
    local title
    if reveal > 0 then
        title = T(_("Results for \"%1\" in %2"), opts.query, bookLabel(preds[1]))
    elseif wide then
        title = T(_("Results for \"%1\" in the other books of the group"), opts.query)
    else
        title = T(_("Results for \"%1\" in earlier books"), opts.query)
    end
    predGroupsMenu(opts, groups, title)
end

-- Predecessor tier of the lookup (S2 + S3, ref #90): after a full local
-- miss, walk EVERY earlier X-Rayed book in the ordered group, nearest first.
-- Exact pass first: the first book holding the handle wins (one hit = the
-- read-only entity view, several = a chooser of that book's hits). Then the
-- substring pass, auto-shown as one grouped list (nearest book first) — the
-- maintainer's call over a tap row, since the nearest book already
-- auto-showed and every book parses once per stamp. Returns true when it
-- showed something.
local function predLookupHandled(ui, query, config, plugin, book_metadata,
        cleanup_widgets, document_path)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local preds = ActionCache.groupXrays(document_path)
    if #preds == 0 then return false end
    local show_opts = { ui = ui, config = config, plugin = plugin,
        book_metadata = book_metadata, cleanup_widgets = cleanup_widgets,
        document_path = document_path, query = query }
    local exact_groups = collectPredGroups(preds, query, true)
    if #exact_groups > 0 then
        local hits, in_title = exact_groups[1].rows, exact_groups[1].title
        if #hits == 1 then
            show_opts.hit = hits[1]
            showPredecessorEntity(show_opts)
            return true
        end
        local chooser
        local rows, texts = {}, {}
        hits = require("koassistant.xray.xray_who").sorted(ui, document_path, hits[1].within.data, hits)
        for i, h in ipairs(hits) do
            texts[i] = { name = h.name, item = h.item, what = h.direction == "later"
                and T(_("From %1 (later in the series)"), h.source_title or in_title)
                or T(_("From %1"), h.source_title or in_title) }
        end
        texts = require("koassistant.xray.xray_card").choiceTexts(texts)
        for i, h in ipairs(hits) do
            local captured = h
            rows[#rows + 1] = { {
                text = texts[i],
                align = "left",
                callback = function()
                    UIManager:close(chooser)
                    show_opts.hit = captured
                    showPredecessorEntity(show_opts)
                end,
            } }
        end
        rows[#rows + 1] = { { text = _("Close"),
            callback = function() UIManager:close(chooser) end } }
        chooser = ButtonDialog:new{
            title = T(_("\"%1\" matches %2 entries in %3"), query, #hits, in_title),
            buttons = rows,
        }
        UIManager:show(chooser)
        return true
    end
    local groups = collectPredGroups(preds, query, false)
    if #groups == 0 then return false end
    local n = 0
    for _idx, g in ipairs(groups) do n = n + #g.rows end
    predGroupsMenu(show_opts, groups, T(_("Results for \"%1\" (%2)"), query, n))
    return true
end

-- Where "Add as alias…" lands at the lookup's own seams (the no-results
-- dialog, the list across X-Rays): the entry in a browser on `data`, stacked
-- on its category, or the carried row's page. Returns the picker's
-- on_stub_committed and on_committed.
local function aliasLandings(ui, data, cached, config, plugin, book_metadata, best, cw, document_path)
    local XrayParser = require("koassistant.xray.xray_parser")
    local function onStub(stub, new_data)
        if not new_data then return end
        local s2, i2 = XrayParser.findDormantByIdentity(new_data, { stub.name })
        if s2 then
            openCarriedStubDetail(ui, new_data, config, plugin,
                book_metadata, cw, document_path, i2, s2)
        end
    end
    local function onEntry(target_item, target_cat_key, target_name)
        local XrayBrowser = openXrayBrowserFromCache(ui, data, cached, config, plugin,
            book_metadata, best, cw, document_path)
        for _c_idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
            if cat.key == target_cat_key then
                XrayBrowser:showCategoryItems(cat)
                break
            end
        end
        -- Q6: direct entry — one X exits the browser
        XrayBrowser._direct_entry_exit = true
        XrayBrowser:showItemDetail(target_item, target_cat_key, target_name)
    end
    return onStub, onEntry
end

-- Show cross-section X-Ray search results as a standalone picker Menu.
-- @param grouped_results table From ActionCache.searchAllXrays()
-- @param query string The search query
-- @param ui table UI context
-- @param config table Configuration
-- @param plugin table Plugin reference
-- @param book_metadata table Book metadata
local function showCrossSectionResults(grouped_results, query, ui, config, plugin, book_metadata, cleanup_widgets, document_path, carried)
    local Menu = require("ui/widget/menu")
    local XrayParser = require("koassistant.xray.xray_parser")

    -- Count total results across all X-Rays
    local total_results = 0
    for _idx, group in ipairs(grouped_results) do
        total_results = total_results + #group.results
    end

    local items = {}
    -- One row for every list of results (the browser's builder): a line of
    -- description under each name, for an entry found by its text the
    -- sentence that holds the match; or the names alone (B906)
    local XrayBrowser = require("koassistant.xray.xray_browser")
    local described = XrayBrowser.describedRows(config and config.features)
    local holds = described and type(query) == "string" and query ~= ""
        and XrayParser.searchMatcher(query) or nil
    -- "Add as alias…" first, as on the browser's results list (ref #63): a
    -- book with section X-Rays lands here instead, and a name worth adding
    -- usually hits the entry it belongs to (a first name inside a full name).
    -- It targets the main X-Ray, as the no-results dialog does; the alias is
    -- the book's, so every X-Ray of it matches the name.
    local q_trim = query and query:match("^%s*(.-)%s*$") or ""
    local main_data = #q_trim > 2 and #q_trim <= 120 and mainLedgerData(document_path, nil, nil)
    if main_data then
        table.insert(items, {
            text = T(_("Add \"%1\" as an alias…"), query),
            bold = true,
            separator = true,
            callback = function()
                local main = require("koassistant.artifacts.action_cache").getXrayCache(document_path)
                if not (main and main.result) then return end
                local on_stub, on_entry = aliasLandings(ui, main_data, main, config, plugin,
                    book_metadata, { entry = main }, cleanup_widgets, document_path)
                -- Defined further down; reached through the module's export
                require("koassistant.ui.dialogs").showAliasTargetPicker{
                    data = main_data,
                    query = query,
                    document_path = document_path,
                    on_stub_committed = on_stub,
                    on_committed = on_entry,
                }
            end,
        })
    end
    for _idx, group in ipairs(grouped_results) do
        -- Section header (non-tappable separator)
        local header_label
        if not group.is_section then
            header_label = _("Main X-Ray")
        else
            header_label = group.label or ""
            if group.scope_summary and group.scope_summary ~= "" then
                header_label = header_label .. " (" .. group.scope_summary .. ")"
            end
        end
        if group.in_range then
            header_label = "▸ " .. header_label
        end
        -- (a row that does nothing: KOReader's list needs a callback)
        table.insert(items, XrayBrowser.headingRow(header_label, described))

        -- Result items under this section
        for _idx2, result in ipairs(group.results) do
            local item_name = XrayParser.getItemName(result.item, result.category_key)
            local match_label = result.category_label
            if result.match_field == "alias" then
                match_label = match_label .. " (" .. _("alias") .. ")"
            elseif result.match_field == "description" then
                match_label = match_label .. " (" .. _("desc.") .. ")"
            end

            local captured_group = group
            local captured_result = result
            local captured_name = item_name
            local row = XrayBrowser.resultRow({
                name = item_name, item = result.item, category_key = result.category_key,
                label = match_label, match_field = result.match_field, holds = holds, indent = true,
            }, described)
            row.callback = function()
                -- Open that section's X-Ray browser at this item
                local best = {
                    entry = captured_group.cache_entry,
                    key = captured_group.key,
                    is_section = captured_group.is_section,
                    label = captured_group.label,
                }
                local data = XrayParser.parse(captured_group.cache_entry.result)
                if not data then return end
                local browser = openXrayBrowserFromCache(
                    ui, data, captured_group.cache_entry, config, plugin, book_metadata, best,
                    cleanup_widgets, document_path)
                browser:showItemDetail(
                    captured_result.item, captured_result.category_key, captured_name)
            end
            table.insert(items, row)
        end
    end

    -- Carried group (S1, ref #90): the main ledger's matches, one section
    -- like the artifact groups; a row opens the stub's carried-detail page
    if carried and carried.hits and #carried.hits > 0 then
        table.insert(items, XrayBrowser.headingRow(XrayBrowser.carriedListTitle(document_path), described))
        -- With a line of description the row's end names the source as the
        -- carried lists do ("Book 2" in a series, the title otherwise)
        local src_label = described
            and require("koassistant.books.book_groups").carriedSourceLabeler(document_path) or nil
        for _idx2, sh in ipairs(carried.hits) do
            local captured_sh = sh
            local row = XrayBrowser.resultRow({
                name = captured_sh.stub.name, item = captured_sh.stub, category_key = captured_sh.category_key,
                label = described and (src_label(captured_sh.stub)) or nil,
                names_label = not described and XrayBrowser.fitSourceTitle(
                    "  " .. captured_sh.stub.name, captured_sh.source_title) or nil,
                match_field = captured_sh.match_field, holds = holds, indent = true,
            }, described)
            row.callback = function()
                openCarriedStubDetail(ui, carried.data, config, plugin, book_metadata,
                    cleanup_widgets, document_path, captured_sh.stub_idx, captured_sh.stub)
            end
            table.insert(items, row)
        end
    end

    local title = T(_("Results for \"%1\" (%2 across %3)"),
        query, total_results, #grouped_results)

    local results_menu = Menu:new{
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        onScreenResize = require("koassistant.ui.full_page").onScreenResize,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        -- No close_callback (Menu calls it after EVERY item tap, not just X button)
        -- No onReturn (hides the return arrow; X button works via Menu's default onClose)
    }
    require("koassistant.ui.list_rows").fit(results_menu, XrayBrowser.listLook(config and config.features))

    -- Add results menu to cleanup list so browser can close it during book text search
    if cleanup_widgets then
        table.insert(cleanup_widgets, results_menu)
    end

    UIManager:show(results_menu)
end

--- Shared "Add as alias of…" target picker (ref #63): word-overlap
--- suggestions first, category → paged entity pick as the fallback; commit
--- through ActionCache.addUserAlias into the user-aliases sidecar (survives
--- installs; marking/lookup/intercept re-key off its stamp) and fold the
--- fresh alias into ctx.data IN PLACE so the caller's open views show it.
--- Callers own the landing via ctx.on_committed — the no-hits dialog builds
--- a browser, the browser's search-results row navigates within itself
--- (which requires this module-level home + export: the browser reaches it
--- by inline require, avoiding a top-level circular require).
--- @param ctx table { data, query, document_path, on_committed(item, cat_key, name) }
local function showAliasTargetPicker(ctx)
    local XrayParser = require("koassistant.xray.xray_parser")
    local ActionCache = require("koassistant.artifacts.action_cache")
    local data, query, document_path = ctx.data, ctx.query, ctx.document_path

    local alias_cats = {}
    for _c_idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        if not XrayParser.TEXT_MATCH_EXCLUDED[cat.key] and #cat.items > 0 then
            table.insert(alias_cats, cat)
        end
    end
    -- Carried stubs (S1, ref #90) are alias targets too — the write goes
    -- onto the STUB in the live artifact's ledger (D6/Q3), never the
    -- user-aliases sidecar (that store attaches by a live entry's primary
    -- name and would dangle for a stub). Stubs always come from the MAIN
    -- artifact, whatever artifact ctx.data is.
    local main_ledger
    do
        local main = ActionCache.getXrayCache(document_path)
        local mdata = main and main.result and XrayParser.isJSON(main.result)
            and XrayParser.parse(main.result) or nil
        if type(mdata) == "table" and not mdata.error
            and type(mdata[XrayParser.DORMANT_KEY]) == "table" then
            main_ledger = mdata[XrayParser.DORMANT_KEY]
        end
    end
    local function commitStubAlias(stub)
        local WriteBack = require("koassistant.xray.artifact_writeback")
        local ok, err, new_data = WriteBack.editLiveXray(document_path, function(d)
            return XrayParser.addStubAlias(d, stub.name, query)
        end, {})
        if not ok then
            UIManager:show(InfoMessage:new{
                text = err == "stale"
                    and _("The carried list changed on disk. Reopen it and try again.")
                    or _("Could not save the alias."),
                timeout = 3,
            })
            return
        end
        UIManager:show(InfoMessage:new{
            text = T(_("Added \"%1\" as alias of %2."), query, stub.name),
            timeout = 3,
        })
        if ctx.on_stub_committed then
            ctx.on_stub_committed(stub, new_data)
        end
    end
    if #alias_cats == 0 and not (main_ledger and #main_ledger > 0) then
        UIManager:show(InfoMessage:new{
            text = _("This X-Ray has no entries an alias could be added to."),
            timeout = 3,
        })
        return
    end

    local function commitAlias(target_item, target_cat_key)
        local target_name = XrayParser.getItemName(target_item, target_cat_key)
        if not target_name then return end
        if not ActionCache.addUserAlias(document_path, target_name, query, target_item) then
            UIManager:show(InfoMessage:new{ text = _("Could not save the alias."), timeout = 3 })
            return
        end
        -- Fold into the caller's parsed data so open views show it now
        XrayParser.mergeUserAliases(data, ActionCache.matchOverlay(document_path))
        UIManager:show(InfoMessage:new{
            text = T(_("Added \"%1\" as alias of %2."), query, target_name),
            timeout = 3,
        })
        if ctx.on_committed then
            ctx.on_committed(target_item, target_cat_key, target_name)
        end
    end

    local show_target_picker, show_category_pick, show_entity_page, show_stub_page

    -- Word-overlap suggestions first (a reintroduced character usually
    -- keeps part of the name), manual category pick as the fallback
    show_target_picker = function()
        local pd
        local rows = {}
        for _s_idx, r in ipairs(XrayParser.suggestAliasTargets(data, query, 6)) do
            local s_item, s_cat = r.item, r.category_key
            local nm = XrayParser.getItemName(s_item, s_cat)
            if nm then
                rows[#rows + 1] = { {
                    text = nm .. "  ·  " .. tostring(r.category_label or s_cat),
                    callback = function()
                        UIManager:close(pd)
                        commitAlias(s_item, s_cat)
                    end,
                } }
            end
        end
        -- Carried stubs sharing a word with the query rank alongside
        if main_ledger then
            local q_words = {}
            for w in query:lower():gmatch("%S+") do
                if #w > 2 then q_words[#q_words + 1] = w end
            end
            local added = 0
            for _s_i, stub in ipairs(main_ledger) do
                if added >= 4 then break end
                if type(stub) == "table" and type(stub.name) == "string" and #q_words > 0 then
                    local hay = stub.name:lower()
                    if type(stub.aliases) == "table" then
                        for _a_idx, a in ipairs(stub.aliases) do
                            if type(a) == "string" then hay = hay .. "\n" .. a:lower() end
                        end
                    end
                    local hit = false
                    for _w_idx, w in ipairs(q_words) do
                        if hay:find(w, 1, true) then
                            hit = true
                            break
                        end
                    end
                    if hit then
                        local captured = stub
                        rows[#rows + 1] = { {
                            text = captured.name .. "  ·  " .. T(_("Carried from %1"),
                                captured.source or _("earlier books")),
                            callback = function()
                                UIManager:close(pd)
                                commitStubAlias(captured)
                            end,
                        } }
                        added = added + 1
                    end
                end
            end
        end
        if #rows == 0 then
            -- No word overlap to rank by — straight to the category pick
            show_category_pick()
            return
        end
        rows[#rows + 1] = { { text = _("Pick from all entries…"), callback = function()
            UIManager:close(pd)
            show_category_pick()
        end } }
        rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(pd) end } }
        pd = ButtonDialog:new{
            title = T(_("Add \"%1\" as an alias of which entry?"), query),
            buttons = rows,
        }
        UIManager:show(pd)
    end

    show_category_pick = function()
        local pd
        local rows = {}
        for _c_idx, cat in ipairs(alias_cats) do
            local c = cat
            rows[#rows + 1] = { {
                text = tostring(c.label or c.key) .. " (" .. tostring(#c.items) .. ")",
                callback = function()
                    UIManager:close(pd)
                    show_entity_page(c, 1)
                end,
            } }
        end
        if main_ledger and #main_ledger > 0 then
            rows[#rows + 1] = { {
                text = require("koassistant.xray.xray_browser").carriedListTitle(document_path, #main_ledger),
                callback = function()
                    UIManager:close(pd)
                    show_stub_page(1)
                end,
            } }
        end
        rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(pd) end } }
        pd = ButtonDialog:new{
            title = T(_("Add \"%1\" as an alias of which entry?"), query),
            buttons = rows,
        }
        UIManager:show(pd)
    end

    show_stub_page = function(page)
        local pd
        local per_page = 8
        local stubs = main_ledger or {}
        local total_pages = math.max(1, math.ceil(#stubs / per_page))
        page = math.max(1, math.min(page, total_pages))
        local rows = {}
        for i = (page - 1) * per_page + 1, math.min(page * per_page, #stubs) do
            local stub = stubs[i]
            if type(stub) == "table" and type(stub.name) == "string" then
                local captured = stub
                rows[#rows + 1] = { {
                    text = captured.name .. "  ·  " .. T(_("Carried from %1"),
                        captured.source or _("earlier books")),
                    callback = function()
                        UIManager:close(pd)
                        commitStubAlias(captured)
                    end,
                } }
            end
        end
        local nav = {}
        if total_pages > 1 then
            table.insert(nav, { text = "◀", enabled = page > 1, callback = function()
                UIManager:close(pd)
                show_stub_page(page - 1)
            end })
        end
        table.insert(nav, { text = _("Back"), callback = function()
            UIManager:close(pd)
            show_category_pick()
        end })
        if total_pages > 1 then
            table.insert(nav, { text = "▶", enabled = page < total_pages, callback = function()
                UIManager:close(pd)
                show_stub_page(page + 1)
            end })
        end
        rows[#rows + 1] = nav
        pd = ButtonDialog:new{
            title = T(_("Add \"%1\" as an alias of which entry?"), query)
                .. (total_pages > 1 and ("  (" .. page .. "/" .. total_pages .. ")") or ""),
            buttons = rows,
            -- A tap outside is Back (B360)
            tap_close_callback = function() show_category_pick() end,
        }
        UIManager:show(pd)
    end

    show_entity_page = function(cat, page)
        local pd
        local per_page = 8
        local total_pages = math.max(1, math.ceil(#cat.items / per_page))
        page = math.max(1, math.min(page, total_pages))
        local rows = {}
        for i = (page - 1) * per_page + 1, math.min(page * per_page, #cat.items) do
            local it = cat.items[i]
            local nm = XrayParser.getItemName(it, cat.key)
            if nm then
                rows[#rows + 1] = { {
                    text = nm,
                    callback = function()
                        UIManager:close(pd)
                        commitAlias(it, cat.key)
                    end,
                } }
            end
        end
        local nav = {}
        if total_pages > 1 then
            table.insert(nav, { text = "◀", enabled = page > 1, callback = function()
                UIManager:close(pd)
                show_entity_page(cat, page - 1)
            end })
        end
        table.insert(nav, { text = _("Back"), callback = function()
            UIManager:close(pd)
            show_category_pick()
        end })
        if total_pages > 1 then
            table.insert(nav, { text = "▶", enabled = page < total_pages, callback = function()
                UIManager:close(pd)
                show_entity_page(cat, page + 1)
            end })
        end
        rows[#rows + 1] = nav
        pd = ButtonDialog:new{
            title = T(_("Add \"%1\" as an alias of which entry?"), query)
                .. (total_pages > 1 and ("  (" .. page .. "/" .. total_pages .. ")") or ""),
            buttons = rows,
            tap_close_callback = function() show_category_pick() end,
        }
        UIManager:show(pd)
    end

    show_target_picker()
end

-- The lookup's no-results dialog: message + "Add as alias of an entry…"
-- (ref #63) — shared by the single-artifact seam AND the cross-section
-- zero-hit (2026-09-01 device round: that seam was a bare InfoMessage, and
-- on a book with section X-Rays it is the ONLY no-results surface the book
-- ever shows, so the alias offer was unreachable there). data/cached/best
-- describe the artifact the alias picker targets (the MAIN X-Ray at the
-- cross-section seam); without them, or for a non-handle-shaped query, the
-- message shows plain. The model can miss an identity the reader KNOWS —
-- the live case was a reintroduction under a changed name that two of three
-- runs failed to bridge; the shared picker (showAliasTargetPicker above,
-- also reachable from the browser's search-results row) does the ranking
-- and the write.
local function showLookupNoResults(opts)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local query, msg = opts.query, opts.msg
    -- S3 (ref #90): by the time any seam lands here the lookup has walked
    -- every earlier X-Rayed book too (predLookupHandled), so say so in one
    -- short sentence; opts.note (the "updating may find it" hint) follows
    local walked = ActionCache.groupXrays(opts.document_path)
    local n_earlier = #walked
    if walkIsWide(walked) then
        if n_earlier == 1 then
            msg = msg .. " " .. _("The other book in the group has nothing either.")
        elseif n_earlier > 1 then
            msg = msg .. " " .. T(_("The %1 other books in the group have nothing either."), n_earlier)
        end
    elseif n_earlier == 1 then
        msg = msg .. " " .. _("The earlier book in the group has nothing either.")
    elseif n_earlier > 1 then
        msg = msg .. " " .. T(_("The %1 earlier books in the group have nothing either."), n_earlier)
    end
    if opts.note then msg = msg .. "\n\n" .. opts.note end
    local XrayParser = require("koassistant.xray.xray_parser")
    local ui, config, plugin = opts.ui, opts.config, opts.plugin
    local book_metadata, document_path = opts.book_metadata, opts.document_path
    local data, cached, best = opts.data, opts.cached, opts.best
    local cw = opts.cleanup_widgets and #opts.cleanup_widgets > 0 and opts.cleanup_widgets or nil
    local nores
    local nores_buttons = {}
    local alias_ok = opts.data and opts.cached and opts.document_path
            and #query > 2 and #query <= 120
            and ActionCache.getUserAliasesPath(opts.document_path)
    if alias_ok then
        nores_buttons[#nores_buttons + 1] =
            { { text = _("Add as alias of an entry…"), callback = function()
                UIManager:close(nores)
                local on_stub, on_entry = aliasLandings(ui, data, cached, config, plugin,
                    book_metadata, best, cw, document_path)
                showAliasTargetPicker{
                    data = data,
                    query = query,
                    document_path = document_path,
                    on_stub_committed = on_stub,
                    on_committed = on_entry,
                }
            end } }
    end
    -- S5 (ref #90): the later-books reveal, offered whenever the chain holds
    -- an X-Rayed later book back (one book per confirm since S7)
    local next_later = nextLaterBook{ document_path = document_path }
    if next_later then
        nores_buttons[#nores_buttons + 1] =
            { { text = laterBookRowText(next_later), callback = function()
                UIManager:close(nores)
                confirmLaterBooksSweep{ ui = ui, config = config, plugin = plugin,
                    book_metadata = book_metadata, cleanup_widgets = cw,
                    document_path = document_path, query = query }
            end } }
    end
    if #nores_buttons == 0 then
        UIManager:show(InfoMessage:new{
            text = msg,
            timeout = 5,
        })
        return
    end
    nores_buttons[#nores_buttons + 1] =
        { { text = _("Close"), callback = function() UIManager:close(nores) end } }
    nores = ButtonDialog:new{
        title = msg,
        buttons = nores_buttons,
    }
    UIManager:show(nores)
end

-- Handle local X-Ray lookup: search cached X-Ray data for the query
-- @param override_best table|nil Pre-selected X-Ray result (from selection popup callback)
local function handleLocalXrayLookup(ui, query, document_path, book_metadata, config, plugin, override_best)
    local logger = require("koassistant.core.logger")
    -- The same edge trim the selection intercept applies: a CJK selection
    -- brings its stop along ("name。"), and the stop found nothing (#90)
    if type(query) == "string" then
        local trimmed = require("koassistant.xray.xray_parser").trimEdgePunctuation(query)
        if trimmed ~= "" then query = trimmed end
    end
    logger.dbg("KOAssistant: Local X-Ray lookup for", #tostring(query), "bytes")

    if not document_path then
        UIManager:show(InfoMessage:new{
            text = _("No book open. X-Ray lookup requires an open book."),
            timeout = 3,
        })
        return
    end

    local ActionCache = require("koassistant.artifacts.action_cache")
    local doc = ui and ui.document
    -- Identity guard (artifact_browser precedent): the live doc informs page
    -- context only when it IS the target book — chat-launched lookups can
    -- target a book other than the one the reader has open (2026-08-13)
    if doc and doc.file ~= document_path then doc = nil end

    -- An imported story guide (B840) answers as its reader's place and
    -- settings are now: brought there before anything is looked up in it
    if doc and plugin then
        require("koassistant.xray.story_guide_import").settle(plugin, document_path)
    end

    -- Card target (round 19): the entity card already resolved ONE entity —
    -- its "full entry" tap must open exactly that one, never a re-search
    -- (device: two entries sharing a handle landed the tap on an unranked
    -- search list instead of the entity the card had just shown). Consume-
    -- once transient (XrayCard.targetOf). It is looked for in the X-Ray the
    -- card is from: the main one, or the section's of `section`. A target of
    -- { choose = true } names nobody: the card said that several entries hold
    -- the name (B012), and the lookup asks which, among that X-Ray's.
    local card_target = config and config.features and config.features._xray_lookup_target
    if config and config.features then config.features._xray_lookup_target = nil end
    local card_best
    if card_target and card_target.section then
        for _idx, sec in ipairs(ActionCache.getSectionXrays(document_path)) do
            if sec.key == card_target.section then
                card_best = { entry = sec.data, key = sec.key, is_section = true, label = sec.label }
            end
        end
    elseif card_target then
        local main = ActionCache.getXrayCache(document_path)
        if main and main.result then card_best = { entry = main } end
    end
    -- (its X-Ray vanished since the card resolved: the normal search)
    if not card_best then card_target = nil end

    -- Build cleanup list: widgets to close when browser launches book text search.
    -- Prevents dictionary popup and cross-section results from blocking search highlights.
    local cleanup_widgets = {}
    local source_widget = config and config.features and config.features._source_widget
    if source_widget then
        table.insert(cleanup_widgets, source_widget)
    end

    -- Cross-section search: when multiple X-Rays exist and no override, search all
    -- (a card target skips this: its X-Ray is known)
    if not override_best and not card_target then
        local sections = ActionCache.getSectionXrays(document_path)
        local main = ActionCache.getXrayCache(document_path)
        local total_xrays = #sections + (main and main.result and 1 or 0)

        if total_xrays == 0 then
            -- S2 (ref #90): a book with no X-Ray of its own still answers
            -- from its group's earlier books — the reporter's "never
            -- X-Rayed this volume" case. On a miss the shared no-results
            -- surface offers the whole-chain sweep (no alias target here).
            if predLookupHandled(ui, query, config, plugin, book_metadata,
                    cleanup_widgets, document_path) then
                return
            end
            showLookupNoResults{
                ui = ui, config = config, plugin = plugin,
                book_metadata = book_metadata, cleanup_widgets = cleanup_widgets,
                document_path = document_path, query = query,
                msg = _("No X-Ray found for this book. Generate one first via the X-Ray action."),
            }
            return
        end

        if total_xrays > 1 then
            -- Multiple X-Rays: search across all (name + alias only for lookup)
            local grouped = ActionCache.searchAllXrays(document_path, query, doc, { skip_description = true })
            if #grouped == 0 then
                -- Carried tier (S1, ref #90): the main ledger answers before
                -- "no results anywhere"
                local mdata = mainLedgerData(document_path, nil, nil)
                if mdata and carriedLookupHandled(ui, mdata, query, config, plugin,
                        book_metadata, cleanup_widgets, document_path) then
                    return
                end
                -- Predecessor tier (S2, ref #90): the nearest earlier
                -- X-Rayed book answers before "no results anywhere"
                if predLookupHandled(ui, query, config, plugin, book_metadata,
                        cleanup_widgets, document_path) then
                    return
                end
                -- No results anywhere: the shared dialog, so the alias
                -- offer exists on multi-X-Ray books too. It targets the
                -- MAIN artifact; without one the message shows plain.
                showLookupNoResults{
                    ui = ui, config = config, plugin = plugin,
                    book_metadata = book_metadata, cleanup_widgets = cleanup_widgets,
                    document_path = document_path, query = query,
                    msg = T(_("No results for \"%1\" in this book's X-Rays."), query),
                    data = mdata,
                    cached = (main and main.result) and main or nil,
                    best = (main and main.result) and { entry = main } or nil,
                }
                return
            elseif #grouped == 1 then
                -- Results in only 1 X-Ray: use standard single-X-Ray flow
                override_best = {
                    entry = grouped[1].cache_entry,
                    key = grouped[1].key,
                    is_section = grouped[1].is_section,
                    label = grouped[1].label,
                }
                -- Fall through to existing single-X-Ray handling below
            else
                -- Results in multiple X-Rays: show cross-section results
                -- (the carried group rides along — S1, ref #90)
                local mdata = mainLedgerData(document_path, nil, nil)
                local carried_hits = mdata
                    and require("koassistant.xray.xray_parser")
                        .searchLedger(mdata, query, { skip_description = true }) or {}
                showCrossSectionResults(grouped, query, ui, config, plugin, book_metadata,
                    cleanup_widgets, document_path,
                    #carried_hits > 0 and { data = mdata, hits = carried_hits } or nil)
                return
            end
        end
    end

    -- Find best X-Ray: the one a card target is in, else prefer the section
    -- covering the current page, fall back to main
    local best = card_best or override_best or ActionCache.findBestXray(document_path, doc)

    if not best then
        UIManager:show(InfoMessage:new{
            text = _("No X-Ray found for this book. Generate one first via the X-Ray action."),
            timeout = 4,
        })
        return
    end

    -- Multiple sections available: let user pick which one to search
    if best.needs_selection then
        local ButtonDialog = require("ui/widget/buttondialog")
        local sec_selector
        local btn_rows = {}
        for _idx, sec in ipairs(best.sections) do
            local page_info = ActionCache.reconvertPageSummary(sec.data, doc)
            local label = sec.label
            if page_info ~= "" then
                label = label .. " (" .. page_info .. ")"
            end
            local captured_sec = sec
            table.insert(btn_rows, {{
                text = label,
                callback = function()
                    UIManager:close(sec_selector)
                    handleLocalXrayLookup(ui, query, document_path, book_metadata, config, plugin,
                        { entry = captured_sec.data, key = captured_sec.key, is_section = true, label = captured_sec.label })
                end,
            }})
        end
        sec_selector = ButtonDialog:new{
            title = T(_("Look up \"%1\" in which X-Ray?"), query),
            buttons = btn_rows,
        }
        UIManager:show(sec_selector)
        return
    end

    local cached = best.entry

    -- Parse the cached JSON
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.parse(cached.result)

    if not data then
        UIManager:show(InfoMessage:new{
            text = _("Could not parse X-Ray data. Try regenerating the X-Ray."),
            timeout = 3,
        })
        return
    end

    -- User search terms must match in lookup too, not only in the browser
    -- (F1, xray_marking_plan.md, ref #63)
    XrayParser.mergeUserAliases(data, ActionCache.matchOverlay(document_path))

    -- Carried card target (S1, ref #90): the card resolved a LEDGER stub —
    -- open its carried-detail page directly (a stale target falls through)
    if card_target and card_target.carried and card_target.name then
        local ledger = data[XrayParser.DORMANT_KEY]
        if type(ledger) == "table" then
            for s_i, s in ipairs(ledger) do
                if type(s) == "table" and s.name == card_target.name
                        and (not card_target.stub_idx or s_i == card_target.stub_idx) then
                    openCarriedStubDetail(ui, data, config, plugin, book_metadata,
                        #cleanup_widgets > 0 and cleanup_widgets or nil, document_path, s_i, s)
                    return
                end
            end
        end
    end

    local function openBrowser()
        return openXrayBrowserFromCache(ui, data, cached, config, plugin, book_metadata, best,
            #cleanup_widgets > 0 and cleanup_widgets or nil, document_path)
    end
    -- One entry's page, stacked on its home category so the back arrow lands
    -- in the entry's natural group (not the search carousel — maintainer
    -- 2026-08-13)
    local function openEntry(item, category_key)
        local XrayBrowser = openBrowser()
        for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
            if cat.key == category_key then
                XrayBrowser:showCategoryItems(cat)
                break
            end
        end
        -- Q6 (consolidation round): a directly-entered entity page exits
        -- the whole browser in one X — the category stack underneath is
        -- chrome the reader never opened; ← still reveals it for browsing
        XrayBrowser._direct_entry_exit = true
        XrayBrowser:showItemDetail(item, category_key, XrayParser.getItemName(item, category_key))
    end

    -- Card target (round 19): open the card's own entity, stacked on its
    -- category — no search at all. A stale target (entity renamed/removed
    -- since the card resolved) falls through to the normal flow.
    if card_target and card_target.name and card_target.category_key then
        local titems, found = data[card_target.category_key], nil
        for t_i, titem in ipairs(type(titems) == "table" and titems or {}) do
            if XrayParser.getItemName(titem, card_target.category_key) == card_target.name
                    and (not card_target.item_id
                        or require("koassistant.xray.xray_entry").idOf(titem) == card_target.item_id)
                    -- (two of one name with no numbers: the one at its place)
                    and (not found or t_i == card_target.item_idx) then
                found = titem
            end
        end
        if found then
            openEntry(found, card_target.category_key)
            return
        end
    end

    -- Search name + alias only (description matches are noise for dictionary lookup)
    local results = XrayParser.searchAll(data, query, { skip_description = true })

    -- Calculate progress gap (only for main X-Ray; sections cover fixed ranges;
    -- doc-guarded — the live position means nothing for another book's X-Ray)
    local current_progress = doc and getProgressDecimal(ui) or nil
    local cache_progress = cached.progress_decimal
    local progress_gap = nil
    if not best.is_section and current_progress and cache_progress then
        progress_gap = current_progress - cache_progress
    end

    if #results == 0 then
        -- Carried tier (S1, ref #90): stubs answer before the no-results
        -- dialog (exact -> the stub's page; substring -> the results list,
        -- which renders the carried group)
        local carried_mdata = mainLedgerData(document_path, data, best)
        if carried_mdata and carriedLookupHandled(ui, carried_mdata, query, config, plugin,
                book_metadata, cleanup_widgets, document_path) then
            return
        end
        -- Predecessor tier (S2, ref #90): the nearest earlier X-Rayed book
        -- answers before the no-results dialog
        if predLookupHandled(ui, query, config, plugin, book_metadata,
                cleanup_widgets, document_path) then
            return
        end
        -- No results
        local msg = T(_("No results for \"%1\" in this book's X-Ray."), query)
        if best.is_section and best.label then
            msg = T(_("No results for \"%1\" in Section X-Ray: %2."), query, best.label)
        end
        local note
        if progress_gap and progress_gap > 0.08 then
            local cache_pct = math.floor(cache_progress * 100 + 0.5)
            local current_pct = math.floor(current_progress * 100 + 0.5)
            note = T(_("X-Ray covers to %1% (you're at %2%). Updating may find this entry."), cache_pct, current_pct)
        end
        -- Shared no-results dialog (ref #63): message + the alias offer —
        -- extracted to showLookupNoResults so the cross-section zero-hit
        -- shows the same surface.
        showLookupNoResults{
            ui = ui, config = config, plugin = plugin, book_metadata = book_metadata,
            cleanup_widgets = cleanup_widgets, document_path = document_path,
            query = query, msg = msg, note = note, data = data, cached = cached, best = best,
        }
    else
        -- Exact-identity fast path (device round 2026-08-13, ref #63): a query
        -- that IS an entity's name or alias goes straight to that entity —
        -- searchAll matches by substring, so a full name also hits every
        -- entry whose name/alias CONTAINS it and the lookup landed on a results
        -- list instead of the obvious entry. Exactness outranks fuzzy hits;
        -- the results list remains for fuzzy-only matches and for
        -- disambiguation when several entities share the exact name. The
        -- exact rule is the marks' and the exact search's (B601: a main name
        -- set to not matched, a capitals-only name in the other case).
        local exact = XrayParser.exactLookupHits(results, query)

        -- Carried tier (S1, ref #90): exact stub handles join the exact set.
        -- A same-handle stub in the SAME family cannot coexist with a live
        -- entity (the wake-pass would have woken it); a different family can
        -- (lexicon "Warden" vs a carried character) and the chooser shows both.
        local carried_mdata = mainLedgerData(document_path, data, best)
        local stub_exact = carried_mdata
            and XrayParser.searchLedger(carried_mdata, query, { exact = true }) or {}
        local carried_cw = #cleanup_widgets > 0 and cleanup_widgets or nil
        if #exact == 0 and #stub_exact == 1 then
            openCarriedStubDetail(ui, carried_mdata, config, plugin, book_metadata,
                carried_cw, document_path, stub_exact[1].stub_idx, stub_exact[1].stub)
            return
        end

        -- Exact only (device 2026-08-17): a LONE fuzzy hit used to auto-open
        -- too ("or #results == 1"), which read as landing on an unrelated
        -- entry — substring hits inside names are results-list material
        if #exact == 1 and #stub_exact == 0 then
            -- One clear target: the entity page
            openEntry(exact[1].item, exact[1].category_key)
        elseif #exact + #stub_exact > 1 then
            -- Several entities share the exact handle (round 19, device: a
            -- place and a lexicon term under one name): a compact
            -- DISAMBIGUATION of just the exact matches, with the full search
            -- one row away — the old path dumped straight into the browser's
            -- full search, where the exact entries were not even on top. The
            -- browser opens at the pick: a tap outside leaves the reader where
            -- they were, a card's tap comes here too (B012).
            local ButtonDialog = require("ui/widget/buttondialog")
            local chooser
            local texts, opens, holders = {}, {}, {}
            for _idx, r in ipairs(exact) do holders[#holders + 1] = r end
            for _idx, s in ipairs(stub_exact) do holders[#holders + 1] = s end
            -- (the one the page likelier means first, as on the card)
            for _idx, r in ipairs(require("koassistant.xray.xray_who").sorted(ui, document_path, data, holders)) do
                if r.stub then
                    texts[#texts + 1] = { name = r.stub.name, item = r.stub,
                        what = T(_("Carried from %1"), r.source_title or _("earlier books")) }
                    opens[#opens + 1] = function()
                        openCarriedStubDetail(ui, carried_mdata, config, plugin, book_metadata,
                            carried_cw, document_path, r.stub_idx, r.stub)
                    end
                else
                    texts[#texts + 1] = { name = XrayParser.getItemName(r.item, r.category_key), item = r.item,
                        what = tostring(r.category_label or r.category_key) }
                    opens[#opens + 1] = function() openEntry(r.item, r.category_key) end
                end
            end
            local rows = {}
            for i, text in ipairs(require("koassistant.xray.xray_card").choiceTexts(texts)) do
                rows[i] = {{ text = text, align = "left", callback = function()
                    UIManager:close(chooser)
                    opens[i]()
                end }}
            end
            rows[#rows + 1] = {{
                text = _("Full search results…"),
                callback = function()
                    UIManager:close(chooser)
                    openBrowser():showSearchResults(query, true)
                end,
            }}
            chooser = ButtonDialog:new{
                title = T(_("\"%1\" matches %2 entries"), query, #exact + #stub_exact),
                buttons = rows,
            }
            UIManager:show(chooser)
        else
            -- Fuzzy-only matches: show search results in browser
            -- Skip "Search other X-Rays" button — cross-section search already ran
            openBrowser():showSearchResults(query, true)
        end

    end
end

-- What the two kinds of Generate Image share: a passage's (image_gen) and one
-- from the reader's own words (image_words, B965). The book the picture
-- belongs to (nil: nobody's), what of that book the run may read and how it
-- is framed, the run itself, and the X-Ray its entries are picked from.
-- opts = handleLocalAction's.
-- @return table { book = { file, title }|nil, gen = the generator's options,
--   run = function(text), xray = function(writer_on) -> data|nil,
--   popup = function(state, spec): the picture popup, with what the two kinds
--   have in common; spec.generate(state) puts the rest on gen and runs }
local function pictureRun(ui, document_path, book_metadata, config, plugin, opts)
    opts = opts or {}
    -- same network gate + settings refresh as the old hardcoded button;
    -- book association follows document_path, so viewer/file-browser launches
    -- credit the right book in the images index instead of silently dropping
    -- it. A request that belongs to no book borrows nothing of the open one.
    local book_info
    if opts.no_book then
        book_metadata = nil
    elseif ui and ui.document and ui.document.file
        and (not document_path or ui.document.file == document_path) then
        book_info = {
            file = ui.document.file,
            title = ui.doc_props and (ui.doc_props.display_title or ui.doc_props.title),
        }
    elseif document_path then
        book_info = {
            file = document_path,
            title = book_metadata and book_metadata.title,
        }
    end
    -- The frame follows chat's rules: the text after the selection is cut by
    -- Context Direction and the spoiler clamp (B461), the title and author
    -- by the Book info level (data_access_picture.md P7), and the book's own
    -- privacy values reach the generator's gate for the text around it. The
    -- prompt writer (S5) also reads the book's Background, the spoiler
    -- posture and the reader's note
    local features = (config and config.features) or {}
    local book_ds = book_info and require("koassistant.storage.doc_settings").resolve(book_info.file, ui) or nil
    -- (the chat window's own Spoiler button first, where it was started there)
    local spoiler = BookSettings.resolveSpoilerPosture(book_ds, features, { session = opts.spoiler }).protected
    local gen = {
        book_metadata = book_metadata,
        after_limit = contextAfterLimit(features, spoiler),
        book_info_level = BookSettings.resolveBookInfoLevel(book_ds, features),
        book_privacy = require("koassistant.request.privacy_gates").overridesOf(book_ds),
        spoiler = spoiler,
        background = BookSettings.getBackground(book_ds),
        ui = ui,
        plugin = plugin,
        on_viewer_close = opts.on_viewer_close,
    }
    local ImageGenerator = require("koassistant.images.image_generator")
    local ImageOptions = require("koassistant.images.image_options")
    -- The popup, and the same again with all it had: after a Cancel of the
    -- question that comes with Generate, and to change the words of a refused
    -- picture
    local function popup(state, spec)
        spec.title, spec.writer, spec.state = _("Generate Image"), true, state
        spec.book, spec.ui, spec.spoiler = book_info and book_info.file, ui, spoiler
        -- What was attached in the window is this picture's now
        spec.attach = function(providers, on_change)
            showAttachMenu({
                configuration = config, plugin = plugin, ui = ui, document_path = spec.book,
                enable_emoji = features.enable_emoji_icons == true, chips_book_or_highlight = spec.book ~= nil,
                list = state.attached, providers = providers, on_change = on_change,
            }).open()
        end
        spec.actions = { { text = _("Generate"), background_text = _("Generate in background"),
                needs_words = spec.words, callback = function(in_background)
            gen.start_away = in_background
            gen.attached = ImageOptions.attachedOf(state)
            gen.written = ImageOptions.writes(state, plugin.settings:readSetting("features"), spec.words)
            gen.back = function() popup(state, spec) end
            spec.generate(state)
        end } }
        ImageOptions.show(plugin, spec)
    end
    return {
        book = book_info,
        gen = gen,
        popup = popup,
        run = function(text)
            require("ui/network/manager"):runWhenConnected(function()
                if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
                ImageGenerator.generate(text, config, plugin and plugin.settings, book_info, gen)
            end)
        end,
        -- B535: the entries of the book's X-Ray, carried ones among them,
        -- none from a book whose text is Never for the providers set now (the
        -- run judges again with the providers it goes to)
        xray = function(writer_on)
            if not (book_info and book_info.file) then return nil end
            local f = plugin.settings:readSetting("features") or {}
            local main = require("koassistant.core.config_helper").mainProvider(f)
            local providers = {}
            local drawing = ImageGenerator.effectiveProvider(f, main, plugin.settings)
            if drawing then providers[#providers + 1] = drawing end
            if writer_on then
                providers[#providers + 1] = require("koassistant.images.prompt_writer").target(f, main)
            end
            return (ImageGenerator.pictureXray(book_info.file, f, providers, ui))
        end,
    }
end

-- Dispatch a local (non-AI) action handler. opts (optional): typed (the text
-- typed in the input dialog: the note of a passage's picture, or what to draw
-- where there is no passage), attached (what was staged there: attachments.lua's
-- entries, for a picture alone), spoiler (the dialog's Spoiler button, true or
-- false; nil = no dialog), search (its Text button, the same way: whether a
-- picture in the reader's own words starts with Search the text on), no_book (the request belongs to no book,
-- whatever book is open: the general chat window, a general gesture),
-- on_viewer_close (runs when a new picture's viewer closes: the gallery)
local function handleLocalAction(handler_name, ui, highlighted_text, document_path, book_metadata, config, plugin, opts)
    local logger = require("koassistant.core.logger")
    local typed = opts and type(opts.typed) == "string" and opts.typed:match("%S") and opts.typed or nil
    local attached = opts and type(opts.attached) == "table" and #opts.attached > 0 and opts.attached or nil
    if attached and handler_name ~= "image_gen" and handler_name ~= "image_words" then
        -- as after an action that takes none (B525)
        UIManager:show(require("ui/widget/notification"):new{
            text = _("This action takes no attachments: they were not sent."), timeout = 3,
        })
    end

    if handler_name == "xray_lookup" then
        handleLocalXrayLookup(ui, highlighted_text, document_path, book_metadata, config, plugin)
    elseif handler_name == "image_gen" then
        -- The old hardcoded highlight button as a local action (2026-08-13).
        -- Consume-once framing context: the pre-extracted selection window
        -- rides _selection_context_window only for this handler (the entry
        -- points nil it for other local handlers)
        local window = config and config.features and config.features._selection_context_window
        if config and config.features then config.features._selection_context_window = nil end
        local picture = pictureRun(ui, document_path, book_metadata, config, plugin, opts)
        local gen_opts = picture.gen
        gen_opts.window = window
        -- where the passage begins: the picture's place in the book (B881). A
        -- text from a window has none, and the picture is the reader's page's
        local selection = config and config.features and config.features.selection_data
        gen_opts.passage_at = type(selection) == "table" and selection.pos0 or nil
        -- (an X-Ray entry's text, from the window of its chat: no passage)
        gen_opts.xray_context = opts and opts.xray_context
        -- the reader's note: the input dialog's text, or the one typed in the popup
        gen_opts.note = typed
        if not (plugin and plugin.settings) then
            picture.run(highlighted_text)
        else
            -- B537: a tap opens the picture popup (the scope popup's shape):
            -- a note and X-Ray entries for this picture, then the settings it
            -- is drawn with (a pick is the setting), then Generate, from the
            -- selection taken at the start. The provider question first,
            -- when nobody can draw as the settings stand
            require("koassistant.images.image_generator").providerFirst(plugin, function()
                -- B535: the entries the prompt writer reads start as the
                -- ones the passage and the note name and can be changed by hand
                local PromptWriter = require("koassistant.images.prompt_writer")
                local ImageOptions = require("koassistant.images.image_options")
                local state = { note = typed, attached = attached }
                local xray_data = picture.xray(ImageOptions.writes(state, plugin.settings:readSetting("features")))
                if xray_data then
                    state.picked = {}
                    -- (X-Ray entries attached in the window come first: B546)
                    ImageOptions.takeEntries(state, xray_data, picture.book.file)
                    local there = {}
                    for _idx, name in ipairs(state.picked) do there[name:lower()] = true end
                    for _idx, e in ipairs(PromptWriter.entriesFor(highlighted_text, xray_data)) do
                        if #state.picked < PromptWriter.ENTRIES_MAX and not there[e.name:lower()] then
                            state.picked[#state.picked + 1] = e.name
                        end
                    end
                    -- the input dialog's note: its entries first, as a note's are
                    if typed then ImageOptions.addNoteEntries(state, xray_data, typed, highlighted_text) end
                end
                picture.popup(state, { passage = highlighted_text, note = true, xray = xray_data,
                    generate = function()
                        gen_opts.note = state.note
                        gen_opts.picked = state.picked
                        picture.run(highlighted_text)
                    end })
            end)
        end
    elseif handler_name == "image_words" then
        -- Generate Image from the reader's own words (B965): what was typed
        -- in the chat window is what to draw; with nothing typed the box
        -- asks first. Then the same popup, its first row the words
        if not (plugin and plugin.settings) then return end
        local picture = pictureRun(ui, document_path, book_metadata, config, plugin, opts)
        picture.gen.words = true
        local ImageOptions = require("koassistant.images.image_options")
        local function popup(words)
            local state = { attached = attached }
            local book_file = picture.book and picture.book.file
            local f = plugin.settings:readSetting("features")
            ImageOptions.startSearch(state, book_file, ui, f, opts and opts.search)
            local xray_data = picture.xray(ImageOptions.writes(state, f, true))
            ImageOptions.takeEntries(state, xray_data, book_file)
            ImageOptions.setWords(state, xray_data, words)
            picture.popup(state, { words = true, xray = xray_data, generate = function()
                -- a refused picture does not take the words: the chat
                -- window's Restore last input has them, as after a Send
                plugin._last_input = state.words
                picture.gen.picked = state.picked
                picture.gen.style_over = state.style_over
                -- the book is searched first, and who is found there joins
                -- the entries, unless their list was changed by hand
                picture.gen.search = ImageOptions.searches(state)
                picture.gen.picked_by_hand = state.by_hand
                picture.run(state.words)
            end })
        end
        require("koassistant.images.image_generator").providerFirst(plugin, function()
            if typed then
                popup(typed)
            else
                ImageOptions.askWords(nil, function(words)
                    if words then popup(words) end
                end)
            end
        end)
    else
        logger.warn("KOAssistant: Unknown local handler: " .. tostring(handler_name))
        UIManager:show(InfoMessage:new{
            text = _("Unknown local action handler"),
            timeout = 2,
        })
    end
end

-- Forward declaration (assigned below executeDirectAction; used by wiki artifact intercept)
local executeActionForResult

-- Execute an action directly without showing the intermediate dialog
-- Used for quick actions from highlight menu
-- @param ui table: The UI instance
-- @param action table: The action object (already resolved)
-- @param highlighted_text string: The highlighted text
-- @param configuration table: The configuration table
-- @param plugin table: The plugin instance
-- Store rerun info for the compact/translate viewer's re-run row (action switcher,
-- Language, Ctx toggle). Shared by executeDirectAction's onComplete and the input
-- dialog's onPromptComplete so the two launch paths can't drift (the input-dialog
-- path historically skipped this, leaving the row dead with a "?" switcher).
-- NOTE: Only store complex objects at config top level, not in features (deepCopy
-- would overflow on them); the viewer's re-run callbacks exclude ^_rerun_ keys.
local function attachRerunContext(temp_config, action, ui, plugin, run_variant)
    if temp_config and temp_config.features and (temp_config.features.minimal_buttons or temp_config.features.translate_view) then
        temp_config._rerun_action = action
        temp_config._rerun_ui = ui
        temp_config._rerun_plugin = plugin
        -- A run option (B345) stays with its answer window: the Language and Ctx
        -- re-runs repeat the same action with it (the action switcher does not)
        temp_config._rerun_run_variant = run_variant
        -- Preserve original context across re-runs (don't overwrite if already set)
        if not temp_config.features._original_context then
            temp_config.features._original_context = temp_config.features.dictionary_context or ""
            temp_config.features._original_context_mode = temp_config.features.dictionary_context_mode or "sentence"
        end
    end
end

local function executeDirectAction(ui, action, highlighted_text, configuration, plugin, opts)
    local logger = require("koassistant.core.logger")

    if not action then
        logger.err("KOAssistant: executeDirectAction called without action")
        UIManager:show(InfoMessage:new{
            text = _("Error: No action specified"),
            timeout = 2
        })
        return
    end

    logger.dbg("KOAssistant: Executing quick action - " .. (action.text or action.id))
    logger.dbg("KOAssistant: executeDirectAction - configuration.features.book_metadata=",
               configuration and configuration.features and configuration.features.book_metadata and "present" or "nil")

    -- Get document info if available
    local document_path = nil
    local book_metadata = nil
    -- Originating-surface book override (opts.document_path — set by the
    -- chat-viewer/selection-popup X-Ray lookup chain): the chat may be about a
    -- different book than the open one, so its identity beats the live
    -- document (device 2026-08-13: wrong-book lookups)
    local forced_path = opts and opts.document_path
    -- A run whose configuration names its own book (B829: text selected in a
    -- window is that window's book's, whatever book is open; a re-run from the
    -- answer's window copies the configuration and so stays that book's). And
    -- one that belongs to NO book (text selected in a general or a library
    -- chat's window): the open book is not its book, and its chat goes to
    -- that store.
    local named_book = configuration and configuration.features and configuration.features._xray_entry_book
    local no_book_store = nil
    if named_book == false then
        no_book_store = configuration.document_path == "__LIBRARY_CHATS__" and "__LIBRARY_CHATS__"
            or "__GENERAL_CHATS__"
        forced_path = nil
    elseif not forced_path and type(named_book) == "string" and named_book ~= "" then
        forced_path = named_book
    end
    -- A book-level request about another book than the open one (a Regenerate
    -- or an action from a Book Hub or group hub beside an open book) is that
    -- book's: book-level entries set book_metadata for their target (B387)
    if not forced_path and not no_book_store and ui and ui.document and configuration and configuration.features
            and configuration.features.is_book_context then
        local target = configuration.features.book_metadata and configuration.features.book_metadata.file
        if target and target ~= ui.document.file then forced_path = target end
    end

    if not no_book_store and ui and ui.document and (not forced_path or ui.document.file == forced_path) then
        local props = ui.doc_props or {}
        document_path = ui.document.file

        -- Extract filename as fallback for missing title metadata
        -- This gives AI something meaningful instead of "Unknown Title"
        local filename_fallback = nil
        if document_path then
            filename_fallback = document_path:match("([^/\\]+)$")  -- Get filename (Unix or Windows path)
            if filename_fallback then
                filename_fallback = filename_fallback:gsub("%.[^%.]+$", "")  -- Remove extension
                filename_fallback = filename_fallback:gsub("[_-]", " ")  -- Convert separators to spaces
            end
        end

        -- Use KOReader's merged metadata (includes user edits), filename as fallback
        local title = props.display_title or props.title
        local author = props.authors
        -- Normalize multi-author strings (KOReader stores as newline-separated)
        if author and author:find("\n") then
            author = author:gsub("\n", ", ")
        end
        book_metadata = {
            title = (title and title ~= "") and title or filename_fallback or "Unknown",
            author = (author and author ~= "") and author or "",  -- Empty, not "Unknown" - less confusing for AI
            title_from_filename = not (props.title and props.title ~= "") or nil,
        }
    end

    if forced_path then
        document_path = forced_path
    end

    -- Fallback for file browser actions: no open document but book metadata has file path
    local cfg_metadata = not no_book_store and configuration and configuration.features
        and configuration.features.book_metadata or nil
    if not document_path and cfg_metadata and cfg_metadata.file then
        document_path = cfg_metadata.file
    end
    if not book_metadata and cfg_metadata
        and (not forced_path or cfg_metadata.file == forced_path) then
        book_metadata = {
            title = cfg_metadata.title or "Unknown",
            author = cfg_metadata.author or "",
            title_from_filename = cfg_metadata.title_from_filename,
        }
    end
    -- Forced path with no matching metadata source: read the book's own
    -- sidecar props (the stale global book_metadata may name a THIRD book).
    -- A book that was never opened has none in its sidecar: KOReader's own
    -- chain fills in (effectiveProps), as it does for the input window of a
    -- chat about such a book. Without it the run's book was "a book with no
    -- title in its metadata", which a request now says wherever an action on
    -- words of that book's window names its book (B861).
    if forced_path and not book_metadata then
        local ds = SafeDocSettings.resolve(forced_path, ui)
        local props = SafeDocSettings.effectiveProps(ds and ds:readSetting("doc_props"), forced_path, ui) or {}
        local author = props.authors
        if author and author:find("\n") then
            author = author:gsub("\n", ", ")
        end
        local fname = forced_path:match("([^/\\]+)$")
        if fname then
            fname = fname:gsub("%.[^%.]+$", ""):gsub("[_-]", " ")
        end
        book_metadata = {
            title = (props.title and props.title ~= "") and props.title or fname or "Unknown",
            author = (author and author ~= "") and author or "",
            title_from_filename = not (props.title and props.title ~= "") or nil,
        }
    end

    -- Apply per-book AI title/author override to what the AI sees (never library metadata)
    if book_metadata then
        local override_ds
        if document_path then
            override_ds = SafeDocSettings.resolve(document_path, ui)
        end
        book_metadata = require("koassistant.books.book_settings").applyMetadataOverride(book_metadata, override_ds)
    end

    -- Text selected in a window, not in the book (B819), read here before the
    -- dispatch consumes it: a run that ends with no answer, or that is no
    -- request at all, takes that window's mark off
    local window_selection = configuration and configuration.features
        and configuration.features._window_selection

    -- Handle local-only actions (no AI call)
    if action.local_handler then
        if window_selection then
            configuration.features._window_selection = nil
            if type(window_selection.clear) == "function" then window_selection.clear() end
        end
        -- (the general chat window's and a general gesture's request belongs to
        -- no book, whatever book is open; so does one that says so itself)
        handleLocalAction(action.local_handler, ui, highlighted_text, document_path, book_metadata, configuration, plugin,
            { typed = opts and opts.typed, on_viewer_close = opts and opts.on_viewer_close,
              attached = opts and opts.attached, spoiler = opts and opts.spoiler, search = opts and opts.search,
              xray_context = opts and opts.xray_context,
              no_book = no_book_store ~= nil
                  or (not forced_path and getPromptContext(configuration) == "general") })
        return
    end

    -- Rate-limit retry (see showRequestError): re-runs this action from the same inputs.
    -- Forward-declared because onComplete below closes over it, and assigned only after
    -- the early-return paths (local handlers, cached artifacts) are out of the way.
    -- retry_web_was_on: whether web search resolved ON for this request (drives the
    -- "Try again without web search" offer); assigned beside retryDirect below.
    local retryDirect
    local retry_web_was_on = false
    -- Whether this run is a machine translation (B785; assigned at the dispatch
    -- below): one that fails offers the AI model beside trying again
    local machine_direct = false
    -- A chat that is not the open book's records what is on screen when it is
    -- started: another book, or the file browser. Read here, at the start: an
    -- answer that waits in the background comes when the reader may be in
    -- another book by then (B930)
    local launched_from = require("koassistant.ui.window_chat").launchContext(document_path)

    -- Callback for when response is ready
    local function onComplete(history, temp_config_or_error)
        if history then
            local temp_config = temp_config_or_error
            attachRerunContext(temp_config, action, ui, plugin, opts and opts.run_variant)
            -- B353/B361/B362: an answer that saved nothing (cut off, for any
            -- action; an X-Ray's error answer or missing entries).
            -- The branches below open what is on disk (an older copy; after a
            -- section create, the book's main X-Ray) and would hide the answer,
            -- so it goes to the chat viewer
            local nothing_saved = type(temp_config) == "table" and temp_config._not_saved
            -- For Section X-Ray: open browser directly from section cache
            if not nothing_saved and configuration and configuration.features and configuration.features._section_xray and ui and ui.document and ui.document.file then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local scope = configuration.features._section_xray
                local section_cache = ActionCache.get(ui.document.file, scope.cache_key)
                if section_cache and section_cache.result then
                    local XrayParser = require("koassistant.xray.xray_parser")
                    local parsed = XrayParser.parse(section_cache.result)
                    if parsed then
                        local XrayBrowser = require("koassistant.xray.xray_browser")
                        local book_title = (book_metadata and book_metadata.title) or ""
                        local Notification = require("ui/widget/notification")
                        local config_features = (configuration or CONFIGURATION or {}).features or {}
                        local source_label = section_cache.used_book_text == false
                            and _("Based on AI training data knowledge")
                            or _("Based on extracted document text")
                        local formatted_date = section_cache.timestamp
                            and (os.date("%Y-%m-%d %H:%M", section_cache.timestamp) .. " (" .. _("today") .. ")")
                        XrayBrowser:show(parsed, {
                            title = book_title,
                            progress = "Complete",
                            model = section_cache.model,
                            timestamp = section_cache.timestamp,
                            used_book_text = section_cache.used_book_text,
                            used_highlights = section_cache.used_highlights,
                            used_annotations = section_cache.used_annotations,
                            book_file = ui.document.file,
                            enable_emoji = config_features.enable_emoji_icons == true,
                            configuration = configuration,
                            plugin = plugin,
                            source_label = source_label,
                            formatted_date = formatted_date,
                            progress_decimal = 1.0,
                            full_document = true,
                            used_reasoning = section_cache.used_reasoning,
                            web_search_used = section_cache.web_search_used,
                            -- (Full View's About this result…, in the words a reopened X-Ray shows)
                            info_popup_text = plugin and plugin.cacheInfoText
                                and plugin.cacheInfoText(section_cache) or nil,
                            scope = {  -- (pages alone: what the browser shows of it)
                                label = scope.label,
                                start_page = scope.start_page,
                                end_page = scope.end_page,
                                page_summary = scope.page_summary,
                                cache_key = scope.cache_key,
                            },
                            cache_metadata = {
                                cache_type = "xray",
                                book_title = book_title,
                                progress_decimal = 1.0,
                                model = section_cache.model,
                                timestamp = section_cache.timestamp,
                                used_book_text = section_cache.used_book_text,
                            },
                        }, ui, function()
                            ActionCache.clear(ui.document.file, scope.cache_key)
                            UIManager:show(Notification:new{
                                text = T(_("Section X-Ray '%1' deleted"), scope.label),
                                timeout = 2,
                            })
                        end)
                        return
                    end
                end
            end
            -- For generic section actions: open in simple viewer from section cache
            -- (skip interactive_quiz — has its own routing below that handles section cache keys)
            if not action.interactive_quiz and not nothing_saved and configuration and configuration.features and configuration.features._section_scope and plugin then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local scope = configuration.features._section_scope
                local file = temp_config._cache_file or document_path or (ui and ui.document and ui.document.file)  -- where the request wrote it (B387)
                if scope.cache_key and file then
                    local section_cache = ActionCache.get(file, scope.cache_key)
                    if section_cache and section_cache.result then
                        plugin:viewCachedAction(action, action.id, section_cache, {
                            file = file,
                            section_key = scope.cache_key,
                            section_label = scope.label,
                            book_title = book_metadata and book_metadata.title,
                            book_author = book_metadata and book_metadata.author,
                        })
                        return
                    end
                end
            end
            -- For X-Ray: open browser directly instead of chat viewer
            -- The result is already saved to the X-Ray cache; the chat viewer is unnecessary
            if action.cache_as_xray and not nothing_saved and ui and ui.document and ui.document.file then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local xray_cache = ActionCache.getXrayCache(ui.document.file)
                if xray_cache and xray_cache.result then
                    local XrayParser = require("koassistant.xray.xray_parser")
                    local parsed = XrayParser.parse(xray_cache.result)
                    if parsed then
                        local XrayBrowser = require("koassistant.xray.xray_browser")
                        local book_title = (book_metadata and book_metadata.title) or ""
                        local Notification = require("ui/widget/notification")
                        local config_features = (configuration or CONFIGURATION or {}).features or {}
                        local source_label = xray_cache.used_book_text == false
                            and _("Based on AI training data knowledge")
                            or _("Based on extracted document text")
                        local formatted_date = xray_cache.timestamp
                            and (os.date("%Y-%m-%d %H:%M", xray_cache.timestamp) .. " (" .. _("today") .. ")")
                        XrayBrowser:show(parsed, {
                            title = book_title,
                            progress = xray_cache.progress_decimal and
                                (math.floor(xray_cache.progress_decimal * 100 + 0.5) .. "%"),
                            model = xray_cache.model,
                            timestamp = xray_cache.timestamp,
                            used_book_text = xray_cache.used_book_text,
                            used_highlights = xray_cache.used_highlights,
                            used_annotations = xray_cache.used_annotations,
                            book_file = ui.document.file,
                            enable_emoji = config_features.enable_emoji_icons == true,
                            configuration = configuration,
                            plugin = plugin,
                            source_label = source_label,
                            formatted_date = formatted_date,
                            progress_decimal = xray_cache.progress_decimal,
                            full_document = xray_cache.full_document,
                            previous_progress = xray_cache.previous_progress_decimal and
                                (math.floor(xray_cache.previous_progress_decimal * 100 + 0.5) .. "%"),
                            merged_from_books = xray_cache.merged_from_books,
                            merged_from = xray_cache.merged_from,
                            xray_categories = xray_cache.xray_categories,
                            -- (Full View's About this result…, in the words a reopened X-Ray shows)
                            info_popup_text = plugin and plugin.cacheInfoText
                                and plugin.cacheInfoText(xray_cache) or nil,
                            cache_metadata = {
                                cache_type = "xray",
                                book_title = book_title,
                                progress_decimal = xray_cache.progress_decimal,
                                model = xray_cache.model,
                                timestamp = xray_cache.timestamp,
                                used_annotations = xray_cache.used_annotations,
                                used_book_text = xray_cache.used_book_text,
                            },
                        }, ui, function(keep_versions)
                            -- Same shared lineage delete as the other
                            -- XrayBrowser:show callback above (round 28)
                            ActionCache.deleteXray(ui.document.file, { keep_versions = keep_versions })
                            require("koassistant.books.book_settings").clearXrayLineageState(
                                SafeDocSettings.resolve(ui.document.file, ui),
                                configuration and configuration.features)
                            UIManager:show(Notification:new{
                                text = keep_versions and _("X-Ray deleted, archived versions kept")
                                    or T(_("%1 deleted"), "X-Ray"),
                                timeout = 2,
                            })
                        end)
                        return
                    end
                end
            end

            -- For interactive quiz: parse JSON and open quiz viewer
            if action.interactive_quiz then
                local messages = history:getMessages()
                local last_msg = messages[#messages]
                local result_text = last_msg and last_msg.content or ""
                local QuizParser = require("koassistant.quiz.quiz_parser")
                local parsed = QuizParser.parse(result_text)
                -- Requested-vs-delivered honesty (consume-once transient from the
                -- quiz-instruction build). Surfaced as a toast, never a retry —
                -- the shortfall costs nothing but candor.
                local requested_count = configuration and configuration.features
                    and configuration.features._quiz_requested_count
                if requested_count then
                    configuration.features._quiz_requested_count = nil
                end
                if parsed and parsed.questions and #parsed.questions > 0 then
                    local QuizViewer = require("koassistant.quiz.quiz_viewer")
                    local quiz_title = book_metadata and book_metadata.title or ""
                    local chapter_title = configuration and configuration.features
                        and configuration.features._chapter_quiz_title
                    local quiz_file = temp_config._cache_file or (ui and ui.document and ui.document.file)  -- where the request wrote it (B387)
                    -- Determine cache key: section-scoped quizzes use the section cache key
                    local section_scope = configuration and configuration.features
                        and configuration.features._section_scope
                    local quiz_cache_key = (section_scope and section_scope.cache_key)
                        or action.id or "quiz"
                    -- What the book keeps of this quiz: nothing when its answer was
                    -- cut off or stopped. The window then has no Delete, and its
                    -- answers are not written to the older quiz under that name
                    local quiz_saved = quiz_file and temp_config._result_saved and not nothing_saved
                        and require("koassistant.artifacts.action_cache").get(quiz_file, quiz_cache_key) or nil
                    local quiz_info = quiz_saved and plugin and plugin.cacheInfoText(quiz_saved) or nil
                    local quiz_delete = quiz_saved and plugin and plugin:_resultDeleter(quiz_file, quiz_cache_key,
                        action.text or _("Quiz"), section_scope and section_scope.label) or nil
                    UIManager:show(QuizViewer:new{
                        quiz_data = parsed,
                        opts = {
                            title = quiz_title,
                            chapter = chapter_title,
                            book_author = book_metadata and book_metadata.author,
                            ui = ui,
                            plugin = plugin,
                            document_path = quiz_file,
                            on_save_state = quiz_saved and function(state)
                                local ActionCache = require("koassistant.artifacts.action_cache")
                                ActionCache.updateField(quiz_file, quiz_cache_key, "quiz_state", state)
                            end,
                            on_delete = quiz_delete,
                            info_text = quiz_info,
                        },
                    })
                    if requested_count and #parsed.questions ~= requested_count then
                        local Notification = require("ui/widget/notification")
                        UIManager:show(Notification:new{
                            text = T(_("The model generated %1 of %2 requested questions."),
                                #parsed.questions, requested_count),
                            timeout = 3,
                        })
                    end
                    return
                end
                -- Fallback: if JSON parsing failed, show raw text in normal viewer
                logger.warn("KOAssistant: Quiz JSON parsing failed, falling back to text viewer")
            end

            -- For cache-first actions (Recap, X-Ray Simple): open in simple viewer
            -- The result is already saved to ActionCache; the full chat viewer is unnecessary
            if action.use_response_caching and not nothing_saved and action.id and plugin then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local file = temp_config._cache_file or document_path or (ui and ui.document and ui.document.file)  -- where the request wrote it (B387)
                if file then
                    local cached = ActionCache.get(file, action.id)
                    if cached and cached.result then
                        plugin:viewCachedAction(action, action.id, cached, {
                            file = file,
                            book_title = book_metadata and book_metadata.title,
                            book_author = book_metadata and book_metadata.author,
                        })
                        return
                    end
                end
            end

            -- For document analysis/summary: open in cache viewer
            -- (cache_as_xray already handled above with XrayBrowser)
            if (action.cache_as_analyze or action.cache_as_summary) and not nothing_saved and plugin then
                local ActionCache = require("koassistant.artifacts.action_cache")
                local file = temp_config._cache_file or document_path or (ui and ui.document and ui.document.file)  -- where the request wrote it (B387)
                if file then
                    local cached, cache_name, cache_key
                    if action.cache_as_analyze then
                        cached = ActionCache.getAnalyzeCache(file)
                        cache_name = _("Analysis")
                        cache_key = "_analyze_cache"
                    else
                        cached = ActionCache.getSummaryCache(file)
                        cache_name = _("Summary")
                        cache_key = "_summary_cache"
                    end
                    if cached and cached.result then
                        local info = { name = cache_name, key = cache_key, data = cached }
                        if not (ui and ui.document and ui.document.file == file) then
                            info.file = file
                            info.book_title = book_metadata and book_metadata.title
                            info.book_author = book_metadata and book_metadata.author
                        end
                        plugin:showCacheViewer(info)
                        return
                    end
                end
            end

            local function addMessage(message, is_context, on_complete_msg)
                history:addUserMessage(message, is_context)
                local answer_result = BookToolRunner.queryWith(queryChatGPT, history:getMessages(), temp_config, function(success, answer, err, reasoning, web_search_used)
                    if success and answer then
                        history:addAssistantMessage(answer, ConfigHelper:getModelInfo(temp_config), reasoning, ConfigHelper:buildDebugInfo(temp_config), web_search_used)
                    else
                        -- Cancelled/failed: roll the unanswered question back out
                        history:removeLastUserMessage()
                    end
                    if on_complete_msg then on_complete_msg(success, answer, err, reasoning, web_search_used) end
                end, plugin, ui)
                if not isStreamingInProgress(answer_result) then
                    return answer_result
                end
                return nil
            end
            -- (a run of no book's: the window and the saved chat are that store's)
            showResponseDialog(action.text, history, highlighted_text, addMessage, temp_config,
                document_path or no_book_store, plugin, book_metadata, launched_from, ui)
        else
            -- no answer: the selection's mark has nothing left to stand for
            -- (the page's, or the one in the window the text was selected in)
            if window_selection and type(window_selection.clear) == "function" then
                window_selection.clear()
            else
                require("koassistant.ui.selection_mark").clear()
            end
            local error_msg = temp_config_or_error or "Unknown error"
            local cancelled = Constants.isUserCancel(error_msg)
            if machine_direct and not cancelled then
                -- Google could not be reached, refused, or has no such
                -- language: the way on is the AI model, one tap away
                local failed
                failed = ButtonDialog:new{
                    title = error_msg,
                    title_align = "left",
                    buttons = {
                        {
                            { text = _("Close"), callback = function() UIManager:close(failed) end },
                            { text = _("Try again"), callback = function()
                                UIManager:close(failed)
                                retryDirect()
                            end },
                        },
                        {
                            { text = _("Translate with AI"), callback = function()
                                UIManager:close(failed)
                                local again, variant = {}, {}
                                for k, v in pairs(opts or {}) do again[k] = v end
                                for k, v in pairs((opts and opts.run_variant) or {}) do variant[k] = v end
                                variant.engine = "ai"
                                again.run_variant = variant
                                local function run() retryDirect(nil, again) end
                                -- a page's text is asked for again: it goes to another recipient
                                local cf = configuration and configuration.features
                                if cf and cf.is_full_page_translate and plugin and plugin._withPageAccess then
                                    cf._run_variant = variant
                                    plugin:_withPageAccess(action, cf, configuration.provider, run)
                                else
                                    run()
                                end
                            end },
                        },
                    },
                }
                UIManager:show(failed)
                return
            end
            showRequestError(_("Error: ") .. error_msg, retryDirect, nil,
                retry_web_was_on and { web = true } or nil)
        end
    end
    -- This completion only shows the answer: a run that saves it may leave
    -- its window, and the list's View stands in for it (B930)
    require("koassistant.ui.background_tasks").markOnlyShows(onComplete)

    -- Wiki artifact: intercept wiki action to cache as artifact (like X-Ray browser does)
    -- (kept under the words it is about: a word picked as a picture has none yet, and
    -- its answer opens as any other)
    if action.id == "wiki" and highlighted_text and highlighted_text ~= "" and document_path
            and not require("koassistant.request.pictures").passage(
                configuration and configuration.features, highlighted_text) then
        local ActionCache = require("koassistant.artifacts.action_cache")
        local wiki_category = "highlight"
        -- Normalize: trim whitespace, truncate long selections for cache key
        local normalized = highlighted_text:match("^%s*(.-)%s*$") or highlighted_text
        if #normalized > 200 then
            normalized = normalized:sub(1, 200)
        end
        local wiki_key = ActionCache.WIKI_PREFIX .. wiki_category .. ":" .. normalized

        -- Helper: show wiki in simple_view with regenerate/delete
        -- The text around the selection (the wiki's surrounding-context section)
        -- is the nearby_text kind: a headless run never asks at dispatch
        -- (executeActionForResult sets _data_no_question), so the question is
        -- asked here, once, as the X-Ray browser's AI Wiki asks; nothing to ask
        -- without a selection window. A Cancel drops what this entry set on the
        -- config (the run option, the window), as a dispatch would have consumed it,
        -- and leads back to where the run was started (`on_cancel`)
        local function askWikiAccess(run, on_cancel)
            local f = configuration and configuration.features
            if not (f and f._selection_context_window) then
                run()
                return
            end
            require("koassistant.ui.data_access").withAccess(plugin, action, {
                features = f, path = document_path, ui = ui,
                provider = runTarget(action, configuration, { ui = ui }).provider,
                kinds = { { kind = "nearby_text", required = false } },
                action_name = _("AI Wiki"),
                on_cancel = function()
                    dropDispatchTransients(f)
                    if on_cancel then on_cancel() end
                end,
                on_refused = function() dropDispatchTransients(f) end,
            }, run)
        end

        local keepAndShow, showWikiArtifact
        -- @param unsaved table|nil an entry the book does not keep (keepAndShow):
        --   its title says so, and there is nothing to delete
        showWikiArtifact = function(wiki_text, unsaved)
            local Notification = require("ui/widget/notification")
            local entry = unsaved or ActionCache.getWikiEntry(document_path, wiki_category, normalized)
            local wiki_title = T(_("AI Wiki: %1"), normalized)
            local wiki_viewer = ChatGPTViewer:new{
                title = unsaved and (wiki_title .. " · " .. _("not saved")) or wiki_title,
                text = wiki_text,
                simple_view = true,
                cache_type_name = _("AI Wiki"),
                configuration = configuration,
                cache_metadata = ChatGPTViewer.wikiExport(normalized, book_metadata and book_metadata.title,
                    book_metadata and book_metadata.author, entry),
                _info_text = ChatGPTViewer.wikiInfo(plugin, entry),
                on_regenerate = function()
                    -- (this window closed at the tap: it comes back when nothing came)
                    local function back() showWikiArtifact(wiki_text, unsaved) end
                    askWikiAccess(function()
                    executeActionForResult(action, highlighted_text, ui, configuration, plugin, book_metadata,
                        function(result, meta)
                            if result then
                                keepAndShow(result, meta)
                            else
                                back()
                                showRequestError(_("Error: ") .. (meta or "Unknown error"))
                            end
                        end)
                    end, back)
                end,
                regenerate_label = _("Regenerate"),
                on_delete = not unsaved and function()
                    ActionCache.clearWikiEntry(document_path, wiki_category, normalized)
                    UIManager:show(Notification:new{
                        text = _("AI Wiki deleted"),
                        timeout = 2,
                    })
                end or nil,
                _plugin = plugin,
                _artifact_file = document_path,
                _artifact_key = wiki_key,
                _artifact_book_title = book_metadata and book_metadata.title,
                _artifact_book_author = book_metadata and book_metadata.author,
                on_launch_chat = plugin and plugin._buildLaunchChatCallback
                    and plugin:_buildLaunchChatCallback(document_path, book_metadata and book_metadata.title, book_metadata and book_metadata.author, wiki_text, _("AI Wiki"), { stamps = entry or {} }) or nil,
            }
            UIManager:show(wiki_viewer)
        end

        -- What a run brought: kept with the book and shown. One that was cut off
        -- is shown alone, and the one kept from before stays (B1029)
        keepAndShow = function(result, meta)
            if not meta.cut then
                ActionCache.setWikiEntry(document_path, wiki_category, normalized, result, meta)
                showWikiArtifact(result)
                return
            end
            local unsaved = { result = result, timestamp = os.time() }
            for k, v in pairs(meta) do unsaved[k] = v end
            showWikiArtifact(result, unsaved)
            UIManager:show(require("ui/widget/notification"):new{
                text = T(_("Nothing was saved: %1."), meta.cut), timeout = 4 })
        end

        -- A run option (B345) asks for a new entry on its model: past the cached
        -- one, which the new entry replaces only once it succeeds
        local wiki_variant = opts and opts.run_variant
        local cached_wiki = ActionCache.getWikiEntry(document_path, wiki_category, normalized)
        if cached_wiki and cached_wiki.result and not wiki_variant then
            showWikiArtifact(cached_wiki.result)
            return
        end

        -- No cached wiki: run headless, store as artifact, show in simple_view
        if wiki_variant and configuration and configuration.features then
            -- just-in-time, consumed by handlePredefinedPrompt
            configuration.features._run_variant = wiki_variant
        end
        askWikiAccess(function()
        executeActionForResult(action, highlighted_text, ui, configuration, plugin, book_metadata,
            function(result, metadata)
                if result then
                    keepAndShow(result, metadata)
                else
                    showRequestError(_("Error: ") .. (metadata or "Unknown error"))
                end
            end)
        end)
        return
    end

    -- Rate-limit retry: re-run the whole action so both dispatch paths below (smart
    -- retrieval and the plain call) are covered. What says what the passage is
    -- (PASSAGE_STATE) is consumed by the dispatch, and the selection itself died with
    -- the popup, so stash it and put it back: a retried highlight action would
    -- silently lose the text around its words, and the text of an X-Ray entry's
    -- chat, taken for a passage, went out whole with nothing asked (B1060). A run its
    -- chat window's popup started (a part of the book) consumes that window's chips
    -- and picks too, put back the same way, and carries the words typed there (B1003).
    local passage_state = {}
    for _idx, k in ipairs(PASSAGE_STATE) do
        passage_state[k] = configuration and configuration.features and configuration.features[k]
    end
    local from_window = opts and opts.from_window
    local typed_words = from_window and from_window.typed or nil
    -- A stripped retry re-enters this function recursively with the web-off session
    -- transient still set (it is consumed later, inside handlePredefinedPrompt) —
    -- stash it so the stripped state STICKS across further retries and this
    -- invocation's failure dialog offers no second drop row (device round: the
    -- dialog re-offered "without web search" after a stripped retry failed).
    local web_off = configuration and configuration.features
        and configuration.features._web_search_active == false
    -- Web-off retry offer: only when web resolved ON for this request from the
    -- book/global layer. An action's own enable_web_search pin wins over the session
    -- layer (governance matrix), so a pinned action (fact_check) is never offered a
    -- web-off retry it could not honor.
    -- A run option's web pick (B345) is this request's web layer when it applies.
    local run_web = opts and opts.run_variant and opts.run_variant.web
    if run_web ~= nil and require("koassistant.request.run_options").isModelOnly(action) then
        run_web = nil
    end
    if action.enable_web_search == nil and not web_off then
        local ws = bookWebSearchOverride(configuration and configuration.features, ui)
        if run_web ~= nil then
            retry_web_was_on = run_web == true
        elseif from_window and from_window.state._web_search_active ~= nil then
            retry_web_was_on = from_window.state._web_search_active == true
        elseif ws ~= nil then
            retry_web_was_on = ws == true
        else
            retry_web_was_on = (configuration and configuration.features
                and configuration.features.enable_web_search == true) or false
        end
    end
    -- (again = the options of the next try, where they are not this one's)
    retryDirect = function(drop, again)
        if configuration and configuration.features then
            putWindowState(configuration.features, from_window)
            for _idx, k in ipairs(PASSAGE_STATE) do configuration.features[k] = passage_state[k] end
            -- Web-off retry rides the session-layer transient: createTempConfig copies
            -- it into the request config and buildUnifiedRequestConfig bakes-and-
            -- consumes it, so the whole rebuild runs web-off exactly once per attempt;
            -- web_off re-arms it so plain retries after a strip stay stripped. (Tools
            -- are never in the direct-action offer: predefined actions get explicit
            -- _tools_active = false at bake, so tools were off on the failed request.)
            if drop or web_off then
                configuration.features._web_search_active = false
            end
        end
        -- Same run option (B345) on the retry: "Try again" repeats the same run,
        -- minus its web pick when the retry strips web (the run option's web
        -- would otherwise beat the stripped session layer at bake)
        local retry_opts = again or opts
        if (drop or web_off) and run_web ~= nil then
            local first = retry_opts
            retry_opts = {}
            for k, v in pairs(first) do retry_opts[k] = v end
            local rv = {}
            for k, v in pairs(first.run_variant) do rv[k] = v end
            rv.web = nil
            retry_opts.run_variant = rv
        end
        executeDirectAction(ui, action, highlighted_text, configuration, plugin, retry_opts)
    end

    -- One action, the same at every door (B974; the maintainer, 2026-12-22,
    -- reversing "no extra tap" of 2026-07-11): a passage's action that has the
    -- scope and source popup opens it HERE, for every door that runs through
    -- this function, or runs with the pick the reader keeps for it, by the
    -- function the input window asks (KeptSource.step); and a run with nothing
    -- to pick takes the default the popup opens with (runDefaultSource), never
    -- a rule of this door's own.
    -- A pick re-enters with opts.source_pick, so that Try again repeats it
    -- without the popup.
    -- (Quick on a direct tap, R4: a run option's pick, else the Quick default
    -- for this book; the preset's "Text Search off" then leaves the search out:
    -- runTarget says so)
    local rv = opts and opts.run_variant
    local source_pick = opts and opts.source_pick
    local run_features = configuration and configuration.features
    if run_features and action.source_selection == true and not run_features.is_book_context
            and not run_features.is_general_context and not run_features.is_library_context then
        local source_spec = {
            action = action, action_id = action.id or (action.text or "action"),
            text = highlighted_text, ui = ui, plugin = plugin, config = configuration,
            book = ui and ui.document and ui.document.file, run_variant = rv,
            run = function()
                -- Run option (B345), set just-in-time: the gather can be
                -- cancelled, and a value parked on a shared config would
                -- reach a later request
                if rv then run_features._run_variant = rv end
                handlePredefinedPrompt(action, highlighted_text, ui, configuration, nil,
                    plugin, nil, onComplete, book_metadata)
            end,
        }
        if type(source_pick) == "table" then
            -- (its Allow once was this run's first try's: a retry asks again)
            local pick = {}
            for k, v in pairs(source_pick) do pick[k] = v end
            source_pick.data_once = nil
            runWithSource(source_spec, pick)
            return
        end
        local step, how = "default", nil
        if source_pick == nil then
            step, how = require("koassistant.ui.kept_source").step(source_spec, run_features._spoiler_free_active)
        end
        if step == "run" then
            runWithSource(source_spec, how)
            return
        elseif step == "ask" then
            local default = sourceForRun(source_spec, { session = run_features._spoiler_free_active })
            local function withPick(pick)
                local again = {}
                for k, v in pairs(opts or {}) do again[k] = v end
                again.source_pick = pick
                executeDirectAction(ui, action, highlighted_text, configuration, plugin, again)
            end
            plugin:_showUnifiedActionPopup(action, source_spec.action_id, {
                for_highlight = true,
                search_default = default ~= nil and default.search == true,
                kept = how,
                session_spoiler = run_features._spoiler_free_active,
                run_variant = rv,
                on_execute = withPick,
                -- Closed with no run (its X, a tap outside, Back, a cancelled
                -- question): what the door put on the configuration for this
                -- run goes, as when the funnel's question is cancelled
                on_cancel = function() dropDispatchTransients(run_features) end,
            })
            return
        end
        -- There is nothing to pick
        runDefaultSource(source_spec, { session = run_features._spoiler_free_active })
        return
    end

    -- Any other run of an action flagged smart_retrieval (one of
    -- custom_actions.lua about the whole book or the library, or a passage's
    -- with no popup) has no row to pick the search in: it gathers first,
    -- silently, when the session allows it (a standing Allow; posture "off"
    -- or an ineligible session falls through to the action's normal flags), on
    -- the model the answer comes from (runTarget). A source the reader
    -- picked for this run stands (a book action's own popup: until B974 the
    -- gather replaced whatever was picked there, "AI knowledge only" included).
    local gathers = action.smart_retrieval == true and run_features ~= nil and not run_features._source_mode
    local target, pictures
    if gathers then
        -- (on a picture the model picked for it, B085, searches too)
        local model_asked, variant
        model_asked, variant, pictures = pictureModelFirst({ action = action, text = highlighted_text, ui = ui,
            plugin = plugin, config = configuration, run_variant = rv }, function()
                executeDirectAction(ui, action, highlighted_text, configuration, plugin, opts)
            end)
        if model_asked then return end
        target = runTarget(action, configuration, { run_variant = variant, ui = ui })
    end
    if gathers and BookToolRunner.smartRetrievalAllowed(target.config, ui)
            and not quickToolsOff(action, target.features, target.quick) then
        local function gather()
            runSmartRetrieval(action, action.id or (action.text or "action"), highlighted_text,
                ui, target, plugin, function()
                    -- Run option (B345), set just-in-time: the gather can be cancelled,
                    -- and a value parked on a shared config would reach a later request
                    if rv and configuration and configuration.features then
                        configuration.features._run_variant = rv
                    end
                    handlePredefinedPrompt(action, highlighted_text, ui, configuration, nil,
                        plugin, typed_words, onComplete, book_metadata)
                end)
        end
        -- (the search is shown the picture: what is asked about it comes first,
        -- as in runWithSource, and the dispatch finds it answered)
        if not (pictures and require("koassistant.ui.data_access").askForDispatch(plugin, action,
                run_features, ui, target.config, gather, pictures, target.provider)) then
            gather()
        end
        return
    end

    -- Call handlePredefinedPrompt with the action object directly
    -- (avoids re-lookup which fails for special actions not in ActionService cache)
    logger.dbg("KOAssistant: executeDirectAction calling handlePredefinedPrompt with highlighted_text:", highlighted_text and #highlighted_text or "nil/empty")
    -- Run option (B345): just-in-time, consumed from this config by handlePredefinedPrompt
    if opts and opts.run_variant and configuration and configuration.features then
        configuration.features._run_variant = opts.run_variant
    end
    -- Who translates this run (B785), by the dispatch's own resolver and book
    if action.id == "translate" and configuration and configuration.features then
        local mfile
        if configuration.features._xray_entry_book ~= nil then
            mfile = require("koassistant.books.book_settings").highlightRunBook(configuration.features, ui)
        else
            mfile = (ui and ui.document and ui.document.file)
                or (configuration.features.book_metadata and configuration.features.book_metadata.file)
        end
        machine_direct = require("koassistant.books.book_settings").resolveTranslateEngine(
            mfile and SafeDocSettings.resolve(mfile, ui) or nil, configuration.features) == "machine"
            and not require("koassistant.request.pictures").passage(configuration.features, highlighted_text)
    end
    handlePredefinedPrompt(action, highlighted_text, ui, configuration, nil, plugin, typed_words, onComplete, book_metadata)
end

--- What a headless run hands its caller, from handlePredefinedPrompt's
--- completion (history, temp_config) or (nil, err): the reply text and a meta
--- table, or nil and the error. meta.config is the config the request ran on,
--- so every mark its response handler leaves for the caller arrives (B353's
--- front-matter mark was lost while meta was a hand-picked copy).
--- meta.cut = why the answer is not whole, in words (nil: it is): a caller that
--- saves what it is handed asks it first. An action with `whole_answer` has no
--- use for half an answer: the reason comes back as its error (B1029).
local function headlessResult(history, temp_config_or_error, action)
    if not history then
        return nil, temp_config_or_error or "Unknown error"
    end
    local messages = history:getMessages()
    local last = messages[#messages]
    if not (last and last.content) then
        return nil, "No response received"
    end
    local cut = require("koassistant.api.response_parser").cutReason(last.content)
    if cut and action and action.whole_answer then return nil, cut end
    return last.content, {
        -- (the history keeps the model that answered; a message names none)
        model = history.getModel and history:getModel() or "",
        used_reasoning = last.reasoning ~= nil,
        web_search_used = last.web_search_used or false,
        provider = type(temp_config_or_error) == "table" and temp_config_or_error.provider or nil,
        config = type(temp_config_or_error) == "table" and temp_config_or_error or nil,
        cut = cut,
    }
end

--- Execute an action and return just the result text + metadata via callback.
--- Thin wrapper around handlePredefinedPrompt for programmatic use (no viewer shown).
--- @param action table Action definition from koassistant/prompts/actions.lua
--- @param highlighted_text string The text to act on
--- @param ui table KOReader UI instance
--- @param configuration table Plugin configuration
--- @param plugin table Plugin instance
--- @param book_metadata table Book title/author metadata
--- @param on_result function Callback: on_result(result_text, metadata) or on_result(nil, error_string);
---   metadata.config = the config the request ran on, metadata.cut = why the
---   text is not a whole answer, which nobody saves (see headlessResult)
--- @param asks boolean|nil the reader's own tap starts it: the dispatch asks its questions
executeActionForResult = function(action, highlighted_text, ui, configuration, plugin, book_metadata, on_result, asks)
    -- Headless one-shot execution has no session chip: clear any spoiler session
    -- residue a prior chat's Send left on this (possibly shared) config, so the §3
    -- resolution falls through to research/book/global. The X-Ray browser's wiki
    -- call rides the shared configuration, where an X-Ray chat's explicit
    -- true/false would otherwise pose as this request's session layer.
    if configuration and configuration.features then
        configuration.features._spoiler_free_active = nil
        -- A headless run has no moment for the data question (B395): its
        -- start asked, or checked a standing value (XrayMerge.consentOk)
        configuration.features._data_no_question = not asks or nil
    end
    handlePredefinedPrompt(action, highlighted_text, ui, configuration, nil, plugin, nil, function(history, temp_config_or_error)
        on_result(headlessResult(history, temp_config_or_error, action))
    end, book_metadata)
end

--- Generate document summary cache, then call on_done(true) on success.
--- Used by unified action popup when user selects "Generate summary" source.
--- Chains handlePredefinedPrompt for summarize_full_document with a completion callback.
--- For section scope: clones the action, scopes text extraction, saves to section cache.
--- @param ui table: The UI instance
--- @param configuration table: The configuration table
--- @param plugin table: The plugin instance
--- @param book_metadata table: Book metadata {title, author}
--- @param on_done function(success): Called when summary generation completes
--- @param section_scope table|nil: Section scope for section summary generation
--- @param then_background boolean|nil: the action after it was started in the
---   background (B930): the reader waits for the summary alone, and is told so
local function generateSummaryCache(ui, configuration, plugin, book_metadata, on_done, section_scope, then_background)
    local Actions = require("koassistant.prompts.actions")
    local summary_action = require("koassistant.prompts.action_service").asChanged(plugin, "summarize_full_document")

    if not summary_action then
        logger.warn("KOAssistant: summarize_full_document action not found for cache generation")
        UIManager:show(InfoMessage:new{
            text = _("Could not find summary action. Please try again."),
        })
        if on_done then on_done(false) end
        return
    end

    -- Half a summary is of no use to the run that waits for it: Stop in the
    -- streaming window ends both (B1030)
    local whole = { whole_answer = true }
    for k, v in pairs(summary_action) do whole[k] = v end
    summary_action = whole

    -- For section scope: clone and modify the action
    if section_scope then
        local section_action = {}
        for k, v in pairs(summary_action) do section_action[k] = v end
        section_action.cache_as_summary = false  -- Don't save to main summary cache
        section_action.update_prompt = nil
        section_action.use_reading_progress = false
        section_action.use_response_caching = false
        section_action._section_scope = section_scope  -- Scopes text extraction to section pages
        -- The prompt a run on one section sends (the one writer, B741)
        section_action.prompt = Actions.scopedPrompt(section_action,
            { kind = "section", label = section_scope.label, pages = section_scope.page_summary })
        summary_action = section_action
    end

    -- Show progress notification
    local Notification = require("ui/widget/notification")
    UIManager:show(Notification:new{
        text = then_background and _("Summary first, then it goes on in the background.")
            or section_scope and _("Generating section summary...") or _("Generating document summary..."),
        timeout = then_background and 4 or 2,
    })

    -- Execute summarize action (saves to _summary_cache or section cache via _section_scope)
    handlePredefinedPrompt(
        summary_action, nil, ui, configuration,
        nil, plugin, nil,
        function(history, config_or_err)
            if history and config_or_err._result_saved and not config_or_err._not_saved then
                -- Cache is now populated, continue with original action
                UIManager:scheduleIn(0.3, function()
                    if on_done then on_done(true) end
                end)
                return
            end
            -- One that was not saved (cut off, for whatever reason) is none: the
            -- run that waits for it would go out with no summary (B193)
            if not isUserCancel(config_or_err) then
                local why = history and notSavedReason(config_or_err, history)
                    or config_or_err or _("Unknown error")
                UIManager:show(InfoMessage:new{
                    text = T(section_scope and _("Section summary generation failed.\n\n%1")
                        or _("Summary generation failed.\n\n%1"), why),
                })
            end
            if on_done then on_done(false) end
        end,
        book_metadata
    )
end

--- Who makes a summary on the way to a run (generateSummaryCache, whose
--- request has nothing of that run's own model): the provider the text goes to
--- for it, for the question that comes before both.
local function summaryProvider(configuration, ui, plugin)
    return runTarget(require("koassistant.prompts.action_service").asChanged(plugin, "summarize_full_document"), configuration,
        { run_variant = false, from_window = { state = {} }, ui = ui }).provider
end

--- Launch a chat about an artifact. Follows the Send button flow:
--- builds consolidated message with artifact as context, queries AI, opens chat viewer.
--- @param user_question string The user's typed question
--- @param artifact_content string The full artifact text
--- @param artifact_type_name string Display name of the artifact (e.g. "Key Arguments")
--- @param ui table KOReader UI instance
--- @param configuration table Plugin configuration
--- @param plugin table Plugin instance
--- @param book_metadata table {title, author, file}
local function launchArtifactChat(user_question, artifact_content, artifact_type_name, ui, configuration, plugin, book_metadata, opts)
    local document_path = book_metadata and book_metadata.file
    local title = (artifact_type_name or _("Artifact")) .. ": " .. _("Chat")

    -- Whether an artifact chat is handled as research (no action override). The same DocSettings
    -- also carries the per-book AI title/author override, applied to the AI-facing copy of
    -- the identity below (callers pass raw doc_props/cache metadata); book_metadata itself
    -- stays raw for local bookkeeping (chat save metadata).
    local artifact_research = false
    local ai_book_metadata = book_metadata
    local artifact_ds = document_path and SafeDocSettings.resolve(document_path, ui) or nil
    if document_path then
        -- The callers hand over the name their window shows, which is the
        -- file's where the metadata has no title: the request says so
        local props = artifact_ds and SafeDocSettings.overlayCustomProps(artifact_ds:readSetting("doc_props"), document_path)
        if props and not (props.title and props.title ~= "") then
            ai_book_metadata = {}
            for k, v in pairs(book_metadata) do ai_book_metadata[k] = v end
            ai_book_metadata.title_from_filename = true
        end
        ai_book_metadata = require("koassistant.books.book_settings").applyMetadataOverride(ai_book_metadata, artifact_ds)
        artifact_research = require("koassistant.books.book_settings").resolveResearch(
            artifact_ds, configuration.features,
            { doi = book_metadata and book_metadata.doi })
    end
    configuration.features = configuration.features or {}
    configuration.features._research_mode_active = artifact_research or nil
    -- Artifact chat is spoiler-excluded (chatting ABOUT an artifact that may span the
    -- whole book — a position nudge would contradict the context itself): clear any
    -- leaked chip value AND raise the one-shot _spoiler_exclude marker so the hub's
    -- C4-revised block below marks this chat ineligible for the live turn-level
    -- nudge (_spoiler_live stays nil for the chat's whole life, replies included).
    -- Same for the per-chat tools checkbox: artifact chat follows the global flag only.
    -- And the per-chat web toggle: artifact chat follows the per-book/global defaults.
    configuration.features._spoiler_free_active = nil
    configuration.features._spoiler_exclude = true
    configuration.features._tools_active = nil
    configuration.features._no_search_yet = nil
    configuration.features._web_search_active = nil
    -- Stale X-Ray-chat marker from a prior freeform send would mislabel this
    -- chat's reply Tools toggle "N/A (X-Ray)" AND suppress tools in shouldUse —
    -- artifact chats are never X-Ray chats.
    configuration.features._xray_chat_active = nil
    -- Artifact chats start at the global view mode — never another chat's tap
    configuration.features._chat_view_mode = nil
    -- Quick controls: artifact chat follows the global settings too — clear the
    -- dispatch consumables and any lingering chip state (matrix §10).
    configuration.features._quick_answer_active = nil
    configuration.features._reasoning_override_active = nil
    configuration.features._model_override_active = nil
    configuration.features._session_quick_answer = nil
    configuration.features._session_reasoning = nil
    configuration.features._session_model = nil
    configuration.features._session_language = nil

    -- Domain layer (injection_gating_audit): artifact chat used to pass a literal
    -- nil domain_context — the only chat surface with no domain at all, silently
    -- dropping the book's (or global) domain for every reply in the chat. Same
    -- priority as freeform Send (no action layer): the ARTIFACT's book domain >
    -- global selected_domain; "_none" sentinel blocks the global fallthrough.
    local domain_context = nil
    local artifact_domain_id = nil
    do
        artifact_domain_id = require("koassistant.books.book_settings").resolveDomain(
            artifact_ds, configuration.features)
        if artifact_domain_id then
            local DomainLoader = require("koassistant.prompts.domain_loader")
            local custom_domains = configuration.features
                and configuration.features.custom_domains or {}
            local domain = DomainLoader.getDomainById(artifact_domain_id, custom_domains)
            if domain then
                domain_context = domain.context
            end
        end
    end

    -- The run option (B345) the bake consumes: a question below re-enters this
    -- function after the bake, so the pick is put back for that second bake
    local run_variant = configuration.features._run_variant

    -- Build system prompt (standard book chat)
    buildUnifiedRequestConfig(configuration, domain_context, nil, plugin)

    -- A notebook is the reader's own writing: the notebook kind for the provider
    -- this chat goes to, known only after the bake (a run option can re-point
    -- it); the book's Never beats a trusted provider (B396 a). On Ask the
    -- question is asked here, once, and the chat runs again with its
    -- allowance on this config (B395 slice 2); its replies re-judge it.
    if opts and opts.notebook and not opts.notebook_asked then
        local Gates = require("koassistant.request.privacy_gates")
        local A = require("koassistant.request.attachments")
        local nb_provider = configuration.provider or configuration.default_provider
        -- the book's own value through the attachments' seam (the one every
        -- notebook check uses)
        local nb_book = { notebook = A.notebookOverrideFor(document_path, ui) }
        local nb_state = Gates.resolve("notebook", Gates.context(configuration.features, nb_provider,
            { path = document_path, book = nb_book }))
        if nb_state ~= "allow" then
            opts.notebook_asked = true
            require("koassistant.ui.data_access").withAccess(plugin, nil, {
                features = configuration.features, provider = nb_provider, path = document_path, ui = ui,
                book = nb_book, kinds = { "notebook" }, action_name = _("Chat about this notebook"),
                amounts = { notebook = _("your notebook for this book") },
                on_cancel = opts.on_cancel,
            }, function()
                configuration.features._run_variant = run_variant
                launchArtifactChat(user_question, artifact_content, artifact_type_name, ui,
                    configuration, plugin, book_metadata, opts)
            end)
            return
        end
    end

    -- Stored material follows its stamps (B395 slice 5): the kinds this
    -- artifact was built from, for the provider the chat goes to; a Never
    -- refuses with the door, Ask asks once (the allowance on this chat's own
    -- config), Allow passes. The notebook took its own question above.
    if opts and opts.stamps and not opts.notebook and not opts.stamps_asked then
        local Gates = require("koassistant.request.privacy_gates")
        local st_provider = configuration.provider or configuration.default_provider
        local st_kinds = Gates.stampedList(opts.stamps)
        local st_ctx = Gates.context(configuration.features, st_provider, { path = document_path, ui = ui })
        local pending = false
        for _idx, kind in ipairs(st_kinds) do
            if Gates.resolve(kind, st_ctx) ~= "allow" then pending = true end
        end
        if pending then
            opts.stamps_asked = true
            local what = artifact_type_name or _("artifact")
            require("koassistant.ui.data_access").withAccess(plugin, nil, {
                features = configuration.features, provider = st_provider, path = document_path, ui = ui,
                kinds = st_kinds, action_name = T(_("Chat about this %1"), what),
                amounts = {
                    book_text = T(_("this %1, built from the book's text"), what),
                    highlights = T(_("this %1, built with your highlights"), what),
                    annotations = T(_("this %1, built with your notes"), what),
                    notebook = T(_("this %1, built with your notebook"), what),
                },
                on_cancel = opts.on_cancel,
            }, function()
                configuration.features._run_variant = run_variant
                launchArtifactChat(user_question, artifact_content, artifact_type_name, ui,
                    configuration, plugin, book_metadata, opts)
            end)
            return
        end
    end

    -- Every question is answered: what the caller kept open for a Cancel (the
    -- box the question was typed in, the result's window) closes now, and the
    -- request starts once that is off the screen (B839)
    if opts and opts.before_send then
        local close = opts.before_send
        opts.before_send = nil
        close()
        UIManager:scheduleIn(0.1, function()
            configuration.features._run_variant = run_variant
            launchArtifactChat(user_question, artifact_content, artifact_type_name, ui,
                configuration, plugin, book_metadata, opts)
        end)
        return
    end

    -- Create history with artifact type as prompt_action for title generation
    local history = MessageHistory:new(nil, nil)
    configuration.conversation_id = history.conversation_id  -- B285 / #107
    history.prompt_action = artifact_type_name
    -- Store domain for chat-save parity with freeform Send
    history.domain = artifact_domain_id
    -- Launch tag (device round 2): prompt_action holds the display name; this is
    -- the stable "came from an artifact viewer" marker for future grouping surfaces
    history.launched_from = "artifact"
    history.source_input = user_question
    -- The kinds this chat's context carries (the artifact's stamps, or the
    -- notebook) and its provider: a resume checks them (B395 slice 5; the
    -- artifact chat since 2026-10-20)
    do
        local kinds
        if opts and opts.notebook then
            kinds = { "notebook" }
        elseif opts and opts.stamps then
            kinds = require("koassistant.request.privacy_gates").stampedList(opts.stamps)
        end
        history.data_kinds = (kinds and #kinds > 0) and kinds or nil
        history.provider = configuration.provider or configuration.default_provider
    end

    -- Build consolidated message: book context + artifact framing + artifact content + user question
    local parts = {}

    table.insert(parts, "[Context]")
    -- The book line follows Book info (B500: None names nothing, Title only
    -- leaves the author out)
    local art_info_level = require("koassistant.books.book_settings").resolveBookInfoLevel(
        artifact_ds, configuration.features)
    if ai_book_metadata and ai_book_metadata.title and art_info_level ~= "none" then
        table.insert(parts, MessageBuilder.nameLine(ai_book_metadata, art_info_level, true,
            require("koassistant.books.book_settings").typeWord(artifact_ds, configuration.features,
                { doi = book_metadata and book_metadata.doi })))
        table.insert(parts, "")
    end

    -- Framing prefix (like _xray_context_prefix): explains this is a generated artifact, not
    -- book text. The notebook is the reader's own writing, never an earlier answer of the
    -- model's (B403; the Attach chip's wording).
    local framing, content_label
    if opts and opts.notebook then
        framing = "(Note: The following is the reader's own notebook for this work: their notes and the excerpts they saved. It is not the work's own text.)"
        content_label = "Notebook content:"
    else
        framing = "(Note: The following is a previously generated " .. (artifact_type_name or "artifact") .. " artifact for this work, not the work's own text.)"
        content_label = "Artifact content:"
    end
    table.insert(parts, framing)
    table.insert(parts, "")

    -- (an X-Ray: what other books of the group gave to it goes by their own
    -- Never, B1027)
    artifact_content = require("koassistant.request.privacy_gates").sendable(artifact_content, opts and opts.made,
        configuration.features, history.provider, { path = document_path, ui = ui })
    table.insert(parts, content_label)
    table.insert(parts, '"' .. artifact_content .. '"')
    table.insert(parts, "")

    table.insert(parts, "[User Question]")
    table.insert(parts, user_question)

    local consolidated_message = table.concat(parts, "\n")
    history:addUserMessage(consolidated_message, true)

    -- Query AI with the consolidated message.
    -- send_cfg = the config of the CURRENT attempt (see the freeform site): the
    -- web/tools-off retry rebases it onto its stripped copy so retries stay
    -- stripped and a further failure offers no second drop row.
    local send_cfg = configuration
    -- Each attempt goes out through here, with its own offer to leave its
    -- window (B930)
    local sendNow
    local function onResponseReady(success, answer, err, reasoning, web_search_used)
        if success and answer then
            BookToolRunner.recordRead(history, web_search_used)
            -- Add user's visible question and AI response
            history:addUserMessage(user_question, false)
            history:addAssistantMessage(answer, ConfigHelper:getModelInfo(configuration), reasoning, ConfigHelper:buildDebugInfo(configuration), web_search_used)

            local function addMessage(message, is_context, on_complete)
                history:addUserMessage(message, is_context)
                local answer_result = BookToolRunner.queryWith(queryChatGPT, history:getMessages(), configuration, function(msg_success, msg_answer, msg_err, msg_reasoning, msg_web_search_used)
                    if msg_success and msg_answer then
                        history:addAssistantMessage(msg_answer, ConfigHelper:getModelInfo(configuration), msg_reasoning, ConfigHelper:buildDebugInfo(configuration), msg_web_search_used)
                    else
                        -- Cancelled/failed: roll the unanswered question back out
                        history:removeLastUserMessage()
                    end
                    if on_complete then on_complete(msg_success, msg_answer, msg_err, msg_reasoning, msg_web_search_used) end
                end, plugin, ui)
                if not isStreamingInProgress(answer_result) then
                    return answer_result
                end
                return nil
            end

            showResponseDialog(title, history, nil, addMessage, configuration, document_path, plugin, book_metadata, nil, ui)
        elseif not require("koassistant.chat.background_chat").failed(history, err, user_question) then
            -- Rate-limit retry: the history/config are already built, so re-issuing is
            -- literally the same call. Nothing was appended to the history on failure.
            -- The "without …" row re-issues on a copy with web search and/or book tools
            -- forced off, rebased into send_cfg (sticky across retries, no second drop
            -- offer; the chat's own settings are untouched).
            local offer = retryOffer(send_cfg, ui)
            showRequestError(_("Error: ") .. (err or "Unknown error"), function(drop)
                if drop then send_cfg = withoutExtras(send_cfg, offer) end
                sendNow()
            end, nil, offer)
        end
    end

    sendNow = function()
        require("koassistant.chat.background_chat").send({
            history = history, config = configuration, document_path = document_path,
            plugin = plugin, book_metadata = book_metadata, ui = ui,
        }, send_cfg, function(live_plugin, live_ui)
            BookToolRunner.queryWith(queryChatGPT, history:getMessages(), send_cfg,
                onResponseReady, live_plugin, live_ui)
        end)
    end
    sendNow()
end

return {
    showChatGPTDialog = showChatGPTDialog,
    -- Exported for the X-Ray browser's search-results "Add as alias…" row
    -- (inline require there — a top-level require would be circular)
    showAliasTargetPicker = showAliasTargetPicker,
    showPredecessorEntity = showPredecessorEntity,
    -- (main.lua: a card's name that several entries of an earlier book hold)
    predLookupHandled = predLookupHandled,
    showEarlierBooksSweep = showEarlierBooksSweep,
    confirmLaterBooksSweep = confirmLaterBooksSweep,
    collectPredGroups = collectPredGroups,
    executeDirectAction = executeDirectAction,
    executeActionForResult = executeActionForResult,
    generateSummaryCache = generateSummaryCache,
    extractSurroundingContext = extractSurroundingContext,
    contextAfterLimit = contextAfterLimit,
    fetchSelectionContextWindow = fetchSelectionContextWindow,
    launchArtifactChat = launchArtifactChat,
    -- Exported for runtime self-require from the quick chip's hold (60-upvalue
    -- cap) and for the reply-dialog reuse planned in parity slice (b).
    showQuickPresetEditor = showQuickPresetEditor,
    showQuickPresetNudge = showQuickPresetNudge,
    quickPresetNudgeLabel = quickPresetNudgeLabel,
    applyQuickReplyOverrides = applyQuickReplyOverrides,
    -- A failed reply, and what a failed request can be tried again without:
    -- the reopened chat's reply (chat_history_dialog.lua) and a runtime
    -- self-require in the input dialog's Send
    showReplyError = showReplyError,
    -- A request that failed, said the one way: the merges, and an AI Wiki of an
    -- X-Ray entry
    showRequestError = showRequestError,
    isUserCancel = isUserCancel,
    -- A chat whose answer came while the reader read on is shown later, from
    -- the background list (koassistant/chat/background_chat.lua)
    showResponseDialog = showResponseDialog,
    retryOffer = retryOffer,
    withoutExtras = withoutExtras,
    -- Exported for the chat window's model row (B806) and for the reply send's
    -- runtime self-require
    privateChatConfig = privateChatConfig,
    replyView = replyView,
    replyTarget = replyTarget,
    quickPresetForces = quickPresetForces,
    quickToolsOff = quickToolsOff,
    showAttachMenu = showAttachMenu,
    attachChipLabel = attachChipLabel,
    -- Exported for the main-settings action row (AskGPT:showQuickPresetModelMode)
    showQuickPresetModelMode = showQuickPresetModelMode,
    showQuickPresetBehavior = showQuickPresetBehavior,
    quickPresetBehaviorLabel = quickPresetBehaviorLabel,
    -- Exported for runtime self-require from performSend's scope-consent check
    -- (60-upvalue cap — a direct file-local reference inside that closure breaks
    -- the whole-plugin load)
    effectiveDispatchProvider = effectiveDispatchProvider,
    -- Exported for runtime self-require from the input dialog's onPromptComplete
    -- (same 60-upvalue cap)
    attachRerunContext = attachRerunContext,
    -- Exported for main.lua's global tier pins screen (tier GUI phase 2) — the
    -- same key-filtered provider→model picker the ⚡ menu uses (and the hold
    -- menu's "Other model…", B345)
    pickProviderModel = pickProviderModel,
    -- Exported for the hold menu's run buttons (koassistant_run_options.stateFor):
    -- what a Quick run's model is, read the way the bake reads it
    resolveQuickPresetModel = resolveQuickPresetModel,
    -- Test seam (tests/unit/test_run_options.lua): the request bake
    _buildUnifiedRequestConfig = buildUnifiedRequestConfig,
    webSearchPreview = webSearchPreview,  -- the message's web flag before the bake (B588)
    _markOneShot = markOneShot,  -- test seam: the request that has no later turn (B728)
    DISPATCH_TRANSIENTS = DISPATCH_TRANSIENTS,  -- the keys a dispatch consumes from its source config
    savedResultPlace = savedResultPlace,  -- where a run saves its answer, nil for one that saves none (B930)
    dropDispatchTransients = dropDispatchTransients,  -- the funnel's Cancel clears them as a dispatch would
    WINDOW_STATE = WINDOW_STATE,  -- what a chat window adds to a run started from it
    putWindowState = putWindowState,  -- and its one writer
    -- A passage's run with no source pick (B935): what it sends of the book,
    -- read by the dispatch and by the funnel's question; and the pages up to
    -- the reader's place, for the source popup's so-far scopes too
    defaultSource = defaultSource,
    opensSourcePicker = opensSourcePicker,
    runWithSource = runWithSource,
    runDefaultSource = runDefaultSource,
    sourceForRun = sourceForRun,
    -- Where a run goes, for all that comes before its request (B1012), and the
    -- rule for a run started with no window, which the dispatch asks too
    runTarget = runTarget,
    settleDirectEntry = settleDirectEntry,
    summaryProvider = summaryProvider,
    rangeToPlace = rangeToPlace,
    -- Test seam (tests/unit/test_front_matter_flow.lua): what a headless run hands back
    _headlessResult = headlessResult,
    -- B930: the sentence that refuses a second run of a result that is on its
    -- way in the background, for a door that asks a question of its own before
    -- the runner is reached (the scope popup's Run): the runner's own function
    resultOnItsWay = sameResultOnItsWay,
}
