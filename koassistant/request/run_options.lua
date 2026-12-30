--[[
koassistant/request/run_options.lua - run an action another way, once (B345,
docs/run_options_plan.md), plus the dispatch-scoped model stash.

A run option is a one-run pick from an action's hold menu: Quick on/off, a
model (up to three spots: the reader's favorites, then recent "More models…"
picks, then the provider's Fast model), no reasoning, web on/off, the reader's
domain for an action that leaves it out; a long-press on Send offers the models
and no reasoning. It stands in for the chips for that run, so the action's own
settings still win over its Quick and reasoning parts, and its Always over a run
without web search; a picked MODEL also beats the action's own model pin, With
domain the action's own Domain, and With Web Search its Never.
Artifact actions (cached, parsed or incremental) take the model only.

Request side: the pick rides features._run_variant, always with an exact
provider/model (the Fast tier is resolved here, when the button is built, so
the label and the request agree). Dialogs.executeDirectAction and the input
dialog set it just-in-time; buildUnifiedRequestConfig consumes it.

`buttons()` and `addRecent()` are pure (unit-tested); `stateFor()` reads the
live settings.

The stash: a dispatch-scoped model write (an action's pin, a tier hint, the
Quick preset's model, a run option) must not outlive the chat it was made for.
The next dispatch from the same config (a compact-window action swap, a re-run)
undoes it first. beginDispatch() does that and opens the new dispatch's stash;
stashBucket() records a per-provider model slot before a write overwrites it.
]]

local _ = require("koassistant.core.gettext")

local RunOptions = {}

-- The shipped options, in menu order. Each pair shows only the half that
-- changes something for the run; list() puts the recent picks ahead of Fast.
RunOptions.DEFAULTS = {
    -- The domain in effect, for an action that leaves it out or has its own (the
    -- line "Does not use: Domain (History)" stands above it: action_hold.lua)
    { id = "domain_on", domain = true },
    -- Who translates, for the plugin's own Translate alone (B785): the half
    -- that is not the standing choice
    { id = "engine_machine", engine = "machine" },
    { id = "engine_ai", engine = "ai" },
    { id = "quick_on", quick = true },
    { id = "quick_off", quick = false },
    { id = "book_info_off", book_info = "none" },
    { id = "book_info_on", book_info = "on" },
    { id = "fast", tier = "fast" },
    { id = "reasoning_off", reasoning = "off" },
    { id = "web_off", web = false },
    { id = "web_on", web = true },
}

-- Model buttons in the hold menu (recent picks, then Fast), before "More models…"
RunOptions.MODEL_SPOTS = 3
-- Recent picks kept: more than the spots, since some are hidden for an action
RunOptions.RECENT_KEEP = 5

local function modelList(features, key)
    local out = {}
    local l = features and features[key]
    if type(l) ~= "table" then return out end
    for _idx, r in ipairs(l) do
        if type(r) == "table" and type(r.provider) == "string" and type(r.model) == "string" then
            out[#out + 1] = { provider = r.provider, model = r.model }
        end
    end
    return out
end

--- The reader's recent "More models…" picks, newest first.
function RunOptions.recentModels(features)
    return modelList(features, "run_recent_models")
end

--- The reader's favorite models, in the order they were added.
function RunOptions.favoriteModels(features)
    return modelList(features, "favorite_models")
end

--- The hold menu's options: the defaults, with the favorites and then the
--- recent picks ahead of Fast (they fill the model spots in that order).
--- opts.send: a long-press on Send, where Quick and web stay on their chips
function RunOptions.list(features, opts)
    local send = opts and opts.send
    local out = {}
    for _idx, e in ipairs(RunOptions.DEFAULTS) do
        if e.tier then
            for _idx2, f in ipairs(RunOptions.favoriteModels(features)) do out[#out + 1] = f end
            for _idx2, r in ipairs(RunOptions.recentModels(features)) do out[#out + 1] = r end
        end
        if not (send and (e.quick ~= nil or e.web ~= nil or e.book_info ~= nil or e.engine ~= nil
                or e.domain ~= nil)) then
            out[#out + 1] = e
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Favorites: a long-press on a model row in any model picker adds or removes
-- it; ♥ marks it there (★ already marks a model the reader added).
-- ---------------------------------------------------------------------------

RunOptions.FAVORITE_MARK = "\u{2665} "

function RunOptions.isFavorite(features, provider, model)
    for _idx, f in ipairs(RunOptions.favoriteModels(features)) do
        if f.provider == provider and f.model == model then return true end
    end
    return false
end

--- "♥ " for a favorite, "" otherwise: the prefix every picker puts on the row.
function RunOptions.favoriteMark(features, provider, model)
    return RunOptions.isFavorite(features, provider, model) and RunOptions.FAVORITE_MARK or ""
end

--- The list with the model removed, or added at the end. Pure.
--- @return table list, boolean now_favorite
function RunOptions.toggledFavorites(list, provider, model)
    local out, found = {}, false
    for _idx, f in ipairs(list or {}) do
        if f.provider == provider and f.model == model then
            found = true
        else
            out[#out + 1] = f
        end
    end
    if not found then out[#out + 1] = { provider = provider, model = model } end
    return out, not found
end

--- Add or remove a favorite, save it and say so. The pickers' long-press.
--- @return boolean now_favorite
function RunOptions.toggleFavorite(plugin, provider, model)
    if not (plugin and plugin.settings and provider and model) then return false end
    local f = plugin.settings:readSetting("features") or {}
    local list, now_on = RunOptions.toggledFavorites(RunOptions.favoriteModels(f), provider, model)
    f.favorite_models = list
    plugin.settings:saveSetting("features", f)
    plugin.settings:flush()
    local T = require("ffi/util").template
    local Notification = require("koassistant.ui.notice")
    require("ui/uimanager"):show(Notification:new{
        text = now_on and T(_("Added to favorites: %1"), model)
            or T(_("Removed from favorites: %1"), model),
        timeout = 2,
    })
    return now_on
end

--- A "More models…" pick joins the recent list: a new model goes first, one
--- already there keeps its place (the spots stay put), the oldest drops.
--- @return table|nil the new list, nil when nothing changes
function RunOptions.addRecent(list, provider, model)
    if not (provider and model) then return nil end
    for _idx, r in ipairs(list or {}) do
        if r.provider == provider and r.model == model then return nil end
    end
    local out = { { provider = provider, model = model } }
    for _idx, r in ipairs(list or {}) do
        if #out >= RunOptions.RECENT_KEEP then break end
        out[#out + 1] = r
    end
    return out
end

--- Save a "More models…" pick to the recent list.
function RunOptions.rememberPick(plugin, provider, model)
    if not (plugin and plugin.settings) then return end
    local f = plugin.settings:readSetting("features") or {}
    local nxt = RunOptions.addRecent(RunOptions.recentModels(f), provider, model)
    if not nxt then return end
    f.run_recent_models = nxt
    plugin.settings:saveSetting("features", f)
    plugin.settings:flush()
end

--- Whether this run is one on part of the work whose answer the book keeps
--- (AskGPT:_sectionRun and _generateSectionXray: the copy of the action such a
--- run uses has its caching flags off, and the place the answer goes to in its
--- scope). A passage's own bound carries no such place.
function RunOptions.savesPart(action)
    local scope = type(action) == "table" and action._section_scope
    return type(scope) == "table" and scope.cache_key ~= nil
end

--- Artifact actions take the model part of a run option only: their output is
--- cached, parsed or merged, and their reasoning / Quick settings protect that.
--- The same on part of the work, where it is saved too.
function RunOptions.isModelOnly(action)
    if type(action) ~= "table" then return false end
    return action.use_response_caching == true
        or RunOptions.savesPart(action)
        or action.cache_as_xray == true
        or action.cache_as_analyze == true
        or action.cache_as_summary == true
        or action.update_prompt ~= nil
        or action.interactive_quiz == true
        -- AI Wiki: cached per selection by the dispatch (executeDirectAction)
        or action.id == "wiki"
end

--- The provider/model an entry's model part points at.
--- @param e table list entry ({ tier = ... } or { provider = ..., model = ... })
--- @param base_provider string provider a tier resolves against
--- @param resolve_tier function|nil (provider, tier) -> provider, model
--- @return string|nil provider, string|nil model
function RunOptions.variantTarget(e, base_provider, resolve_tier)
    if type(e) ~= "table" then return nil end
    if e.provider then return e.provider, e.model end
    if e.tier then
        resolve_tier = resolve_tier or require("koassistant.request.model_lists").resolveTierTarget
        return resolve_tier(base_provider, e.tier)
    end
    return nil
end

-- The facet's icon (the chips' and Quick Settings' own) when emoji icons are on
local function withIcon(icon, text, st)
    return require("koassistant.core.constants").getEmojiText(icon, text, st.emoji)
end

local function labelFor(v, st)
    if v.provider then
        return withIcon("\u{1F916}", v.model, st)
    elseif v.engine == "machine" then
        return withIcon(require("koassistant.core.constants").SIGNS.translate, _("With Google Translate"), st)
    elseif v.engine == "ai" then
        return withIcon("\u{1F916}", _("With AI"), st)
    elseif v.quick == true then
        return withIcon("\u{26A1}", _("With Quick Answer"), st)
    elseif v.quick == false then
        return withIcon("\u{26A1}", _("Without Quick Answer"), st)
    elseif v.book_info == "none" then
        return withIcon("\u{1F512}", _("Without book information"), st)
    elseif v.book_info == "on" then
        return withIcon("\u{1F512}", _("With book information"), st)
    elseif v.domain then
        return withIcon("\u{1F3DB}\u{FE0F}",
            require("ffi/util").template(_("With domain: %1"), st.domain.name), st)
    elseif v.reasoning == "off" then
        return withIcon("\u{1F9E0}", _("Without reasoning"), st)
    elseif v.web == true then
        return withIcon("\u{1F310}", _("With Web Search"), st)
    end
    return withIcon("\u{1F310}", _("Without Web Search"), st)
end

--- One entry as a button for this action, or nil when it cannot apply here or
--- would change nothing.
--- @param e table list entry
--- @param model_only boolean the action takes the model part only
--- @param st table state (see stateFor)
--- @return table|nil { label = string, variant = table }
function RunOptions.button(e, model_only, st)
    if type(e) ~= "table" then return nil end
    local v = {}
    if e.tier ~= nil or e.provider ~= nil then
        local p, m = RunOptions.variantTarget(e, st.tier_base, st.resolveTier)
        if not p or not m then return nil end
        if st.configured and not st.configured(p) then return nil end
        -- (on a picture of the page: a model that reads none)
        if st.reads and not st.reads(p, m) then return nil end
        -- The model a normal tap already uses changes nothing
        if p == st.base.provider and m == st.base.model then return nil end
        v.provider, v.model = p, m
    elseif e.engine ~= nil then
        -- Who translates: the plugin's own Translate only, and the half that
        -- is not what a plain tap already does
        local g = st.engine
        if not g or not g.applies or e.engine == g.current then return nil end
        v.engine = e.engine
    elseif e.book_info ~= nil then
        -- Without / With book info (a stopgap of 2026-10-19 until the presets
        -- plan settles a chat without the book): the half that changes the
        -- Book info in effect for this run. Every action with a book in scope,
        -- the artifact builders included (a privacy choice, not a quality one)
        local b = st.book_info
        if not b or not b.applies or (e.book_info == "none") == (b.level == "none") then return nil end
        v.book_info = e.book_info
    elseif model_only then
        return nil
    elseif e.domain ~= nil then
        if not (st.domain and st.domain.applies) then return nil end
        v.domain = true
    elseif e.quick ~= nil then
        if not st.quick.receptive or (e.quick == true) == st.quick.on then return nil end
        v.quick = e.quick == true
    elseif e.reasoning == "off" then
        local r = st.reasoning
        if r.pinned or r.mode ~= "on" or not r.can_disable then return nil end
        v.reasoning = "off"
    elseif e.web ~= nil then
        -- (an action's Always holds for every run, its Never gives way to this pick)
        local w = st.web
        if w.pinned or not w.capable or (e.web == true) == w.on then return nil end
        v.web = e.web == true
    else
        return nil
    end
    return { label = labelFor(v, st), variant = v }
end

--- The run buttons for an action, in list order; at most MODEL_SPOTS model
--- buttons, each model once (a recent pick can be the Fast model).
function RunOptions.buttons(list, action, st)
    local out, seen, models = {}, {}, 0
    local model_only = RunOptions.isModelOnly(action)
    for _idx, e in ipairs(list or {}) do
        local b = RunOptions.button(e, model_only, st)
        if b and b.variant.provider then
            local key = b.variant.provider .. "/" .. b.variant.model
            if seen[key] or models >= RunOptions.MODEL_SPOTS then
                b = nil
            else
                seen[key] = true
                models = models + 1
            end
        end
        if b then out[#out + 1] = b end
    end
    return out
end

--- Live state for an action's hold menu: what the action would run on without
--- a run option, mirroring the request bake (pin > Quick preset model > tier
--- hint > global), and the Quick / reasoning / web state for that run.
--- @param plugin table AskGPT instance
--- @param action table
--- @param opts table { surface, book_file (file-browser row), session = { quick, web, web_touched } (input dialog chips),
---   base = {provider, model}|nil (a chat's own model: the reply's long-press on Send),
---   picture = true when the run is about a picture of the page (B085) }
--- Whether a run of this action carries the book's name at all: a book or
--- library action does (its book line, or the books it is about), a highlight
--- action only with include_book_context or a title or author placeholder in
--- its prompt (the dispatch's rule for the highlight context). Translate,
--- Quick Define, Dictionary, Deep Analysis and Grammar never do, so the
--- Without book info / With book info run option would change nothing for them
--- (the Quick audit of 2026-10-20, finding 5). Pure.
function RunOptions.namesBook(action)
    if type(action) ~= "table" then return false end
    if action.context ~= "highlight" then return true end
    if action.include_book_context then return true end
    local p = action.prompt
    if type(p) ~= "string" then return false end
    return (p:find("{title}", 1, true) or p:find("{author}", 1, true)
        or p:find("{author_clause}", 1, true)) ~= nil
end

--- Whether an action's result is built and continued by more requests than
--- the one a run option rides: the X-Ray (a chain of checkpoints, the steps
--- built while reading, every later update). A one-run privacy choice would
--- reach the first request at most (a chain drops it: only a one-request
--- build carries a run option), so Without book info is not offered there;
--- the book's own Book info setting holds for all of them. Pure.
function RunOptions.spansRequests(action)
    return type(action) == "table" and action.cache_as_xray == true
end

-- What a tap on this action does about the web by the action's own value
-- (ActionService.webRule). An Automatic asks which run it is: about a paper, or from
-- a source the reader keeps for it (none is known yet where its popup asks).
local function webRuleOf(action, features, about_book, ds)
    local ActionService = require("koassistant.prompts.action_service")
    if action.enable_web_search ~= require("koassistant.prompts.action_fields").WEB_AUTOMATIC then
        return ActionService.webRule(action)
    end
    local KeptSource = require("koassistant.ui.kept_source")
    local source
    if KeptSource.applies(action) then source = KeptSource.parse((KeptSource.resolve(action, features, ds))) end
    return ActionService.webRule(action, { source = source, research = ActionService.runsInResearch(action, {
        research = about_book ~= nil
            and require("koassistant.books.book_settings").resolveResearch(about_book, features),
    }) })
end

function RunOptions.stateFor(plugin, action, opts)
    opts = opts or {}
    local ModelConstraints = require("koassistant.request.model_constraints")
    local ModelLists = require("koassistant.request.model_lists")
    local BookSettings = require("koassistant.books.book_settings")
    local features = (plugin.settings and plugin.settings:readSetting("features")) or {}
    local global_provider = plugin:getCurrentProvider()
    local global_model = plugin:getCurrentModel()

    local ds
    if opts.book_file then
        ds = require("koassistant.storage.doc_settings").resolve(opts.book_file, plugin.ui)
    elseif plugin._openBookDS then
        ds = plugin:_openBookDS()
    end
    local session = opts.session or {}

    local model_only = RunOptions.isModelOnly(action)
    local receptive = not model_only and action.accept_quick_answer == true
    local quick_on
    if session.quick ~= nil then
        quick_on = receptive and session.quick == true
    else
        quick_on = receptive and BookSettings.resolveQuickAnswerDefault(ds, features)
    end

    local function withDefault(provider, model)
        return { provider = provider, model = model
            or ModelConstraints.dispatchModel({ provider = provider, features = features }) }
    end
    local base
    -- (on something picked from a page: the model the reader keeps for those. Send's
    -- caller hands that one in itself, since its picture can be an attached one)
    local kept = opts.picture and not opts.send
        and require("koassistant.request.pictures").modelFor(features, action, true)
    if opts.base and opts.base.provider then
        base = withDefault(opts.base.provider, opts.base.model)
    elseif kept then
        base = withDefault(kept.provider, kept.model)
    elseif action.provider then
        local m = action.model
        if not m and action.model_tier and features.use_action_tiers ~= false then
            m = ModelLists.resolveTierModel(action.provider, action.model_tier)
        end
        base = withDefault(action.provider, m)
    else
        local preset = quick_on
            and require("koassistant.ui.dialogs").resolveQuickPresetModel(features, global_provider)
        if preset and preset.provider then
            base = withDefault(preset.provider, preset.model)
        elseif action.model_tier and features.use_action_tiers ~= false then
            local p, m = ModelLists.resolveTierTarget(global_provider, action.model_tier)
            if m then base = { provider = p, model = m } end
        end
        base = base or { provider = global_provider, model = global_model }
    end

    local action_reasoning = ModelConstraints.parseActionReasoning(action, base.provider)
    local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
    local decision = ModelConstraints.resolveReasoning(base.provider, base.model, {
        global_stance = ReasoningPrefs.getStance(features),
        model_pref = ReasoningPrefs.getModelPref(features, base.provider, base.model),
        action_override = action_reasoning,
        session_override = (quick_on and features.quick_preset_reasoning_off ~= false)
            and { force = "off" } or nil,
    })
    local prof = decision.profile or {}
    local controllable = decision.axis ~= "none"

    -- The book whose own values the request reads (BookSettings.requestBook): the
    -- open one for a selection too, none for an action about nothing or a library
    local about_book = action.context ~= "general" and action.context ~= "library" and ds or nil
    local quickPresetForces = require("koassistant.request.quick_preset").forces
    local web_on
    if session.web ~= nil then
        web_on = session.web == true
    else
        web_on = BookSettings.resolveWebSearch(about_book, features, base.provider)
    end
    local can_search = ModelConstraints.supportsWebSearch(base.provider, base.model)
    -- What the reader has on for a run from here, whether this action takes it or
    -- not (ActionHold.leavesOut)
    local standing = { web = web_on == true and can_search or nil }
    if session.quick ~= nil then
        standing.quick = session.quick == true or nil
    else
        standing.quick = BookSettings.resolveQuickAnswerDefault(ds, features) or nil
    end
    -- The Quick preset strips web, unless the dialog's Web chip was touched
    -- while Quick was on (pin-beats-preset)
    if quick_on and not session.web_touched and quickPresetForces("web", true, features, action) then
        web_on = false
    end
    -- The domain in effect, by its id (a deleted one is none)
    local domain_id = BookSettings.resolveDomain(about_book, features)
    local its_domain = domain_id
        and require("koassistant.prompts.domain_loader").getDomainById(domain_id, features.custom_domains or {})
    if its_domain and not quickPresetForces("domain", quick_on, features, action) then
        standing.domain = domain_id
    end

    -- Book info for this run: a book or highlight action with a book in
    -- scope that names the book (namesBook), never one that cannot run
    -- without the title (the AI-knowledge actions, DataAccess.needsTitle)
    -- nor one whose result takes more requests than this run (spansRequests)
    local book_info = { applies = false }
    if ds and action.context ~= "general" and action.context ~= "library"
            and RunOptions.namesBook(action)
            and not RunOptions.spansRequests(action)
            and not require("koassistant.ui.data_access").needsTitle(action, nil) then
        -- the dialog's own switch (the gear menu's Send book info) counts
        local fv = features
        if session.book_info ~= nil then
            fv = setmetatable({ _session_book_info = session.book_info }, { __index = features })
        end
        book_info = { applies = true, level = BookSettings.resolveBookInfoLevel(ds, fv) }
    end

    -- Who translates (B785): the plugin's own Translate, by the same resolver
    -- the dispatch asks (this book, then all books). A picture is a model's to
    -- read, whoever translates words
    local engine = { applies = false }
    if not opts.picture and require("koassistant.request.machine_translate").appliesTo(action) then
        engine = { applies = true, current = BookSettings.resolveTranslateEngine(ds, features) }
    end

    -- What the action leaves out and one run may take is not offered for what Google
    -- translates, nor where the answer is to be the passage itself, written out
    local takes_more = not action.passage_as_text and engine.current ~= "machine"
    -- The domain once, where the action leaves it out or has another of its own
    local domain = { applies = takes_more and standing.domain ~= nil
        and (action.skip_domain == true or action.domain ~= nil and action.domain ~= standing.domain),
        name = its_domain and (its_domain.name or its_domain.display_name) or domain_id }
    local web_rule = webRuleOf(action, features, about_book, ds)

    -- Key filter, as in every quick picker: disarmed while no real key exists
    local filter_on = plugin.hasAnyRealApiKey and plugin:hasAnyRealApiKey()
    return {
        base = base,
        engine = engine,
        domain = domain,
        standing = standing,
        book_info = book_info,
        tier_base = (opts.base and opts.base.provider) or action.provider or global_provider,
        quick = { receptive = receptive, on = quick_on == true },
        reasoning = {
            pinned = action_reasoning ~= nil,
            mode = decision.mode,
            can_disable = controllable and prof.can_disable == true,
        },
        web = {
            pinned = web_rule == "always",
            never = web_rule == "never",
            on = web_rule == "follows" and web_on == true,
            capable = can_search and takes_more,
        },
        configured = function(p)
            if not filter_on then return true end
            return plugin:isProviderConfigured(p)
        end,
        reads = opts.picture and function(p, m)
            return ModelConstraints.readsPictures(p, m) ~= false
        end or nil,
        resolveTier = ModelLists.resolveTierTarget,
        emoji = features.enable_emoji_icons ~= false,
    }
end

-- ---------------------------------------------------------------------------
-- Dispatch-scoped model writes (the stash). The per-chat model state of the
-- source config is dropped too: a new dispatch starts a new chat.
-- ---------------------------------------------------------------------------

--- The provider and model a configuration stands on, under what an earlier
--- dispatch wrote on it (a window's configuration carries its run's): what the
--- next run from it starts with, before its own picks.
--- @param config table
--- @param features table|nil  whose stash counts (nil = the configuration's own)
--- @return string|nil provider, string|nil model
function RunOptions.baseTarget(config, features)
    config = config or {}
    local st = (features or config.features or {})._model_stash
    if type(st) == "table" and type(st.orig) == "table" then
        return st.orig.provider or nil, st.orig.model or nil
    end
    return config.provider, config.model
end

--- Undo the previous dispatch's model writes and open this dispatch's stash.
--- Call once per predefined dispatch, right after createTempConfig (which
--- copied the source config and applied the action's provider pin; the caller
--- re-applies the pin after this).
function RunOptions.beginDispatch(temp_config, source_config, action)
    local tf = temp_config and temp_config.features
    if type(tf) ~= "table" then return end
    local src = source_config or {}
    temp_config.provider, temp_config.model = RunOptions.baseTarget(src, tf)
    if action and action.provider and type(temp_config.provider_settings) == "table" then
        temp_config.provider_settings[action.provider] =
            src.provider_settings and src.provider_settings[action.provider]
    end
    local st = tf._model_stash
    if type(st) == "table" and type(st.orig) == "table" then
        for prov, val in pairs(st.ps or {}) do
            temp_config.provider_settings = temp_config.provider_settings or {}
            -- Clone: the per-provider tables are shared with the source config
            local ps = {}
            for k, v in pairs(temp_config.provider_settings[prov] or {}) do ps[k] = v end
            ps.model = val or nil
            temp_config.provider_settings[prov] = ps
        end
    end
    tf._model_stash = {
        orig = { provider = temp_config.provider or false, model = temp_config.model or false },
        ps = {},
    }
    -- The previous chat's reply baseline and run-option records
    tf._quick_reply_orig = nil
    tf._before_quick = nil
    tf._no_search_yet = nil
    tf._run_model = nil
    tf._run_reasoning = nil
end

--- Record a per-provider model slot before this dispatch overwrites it.
function RunOptions.stashBucket(config, provider)
    local st = config and config.features and config.features._model_stash
    if type(st) ~= "table" or not provider then return end
    st.ps = st.ps or {}
    if st.ps[provider] == nil then
        local b = config.provider_settings and config.provider_settings[provider]
        st.ps[provider] = (b and b.model) or false
    end
end

return RunOptions
