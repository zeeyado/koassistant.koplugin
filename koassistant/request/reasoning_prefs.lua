-- koassistant/request/reasoning_prefs.lua
-- Storage + display layer for the per-model reasoning preference store
-- (features.reasoning_prefs). The resolution logic and per-model profiles live
-- in koassistant/request/model_constraints.lua; this module is the thin, shared accessor/mutator used
-- by the Quick Settings popup and the page Reasoning of the settings.
--
-- Store shape (sparse — keys exist only when the user customizes):
--   features.reasoning_prefs = {
--       stance = a step of ReasoningPrefs.STEPS,      -- absent => "default"
--       models = { ["provider/model"] = { state="on"|"off"|"default", effort=, budget= } },
--   }
-- A nil field means "inherit from the layer below". We always use state="off"
-- (string), never false, so nil cleanly means inherit. state="default" is the
-- explicit "Model API default" sentinel: send nothing on the wire, and do NOT
-- fall through to the global stance (unlike a nil pref).
--
-- Reads are pure. Mutators mutate the passed `features` table in place; callers
-- persist via settings:saveSetting("features", f) + settings:flush(), matching
-- the existing Quick Settings callbacks.

local ModelConstraints = require("koassistant.request.model_constraints")
local _ = require("koassistant.core.gettext")

local ReasoningPrefs = {}

local EFFORT_LABELS = {
    minimal = _("Minimal"),
    low = _("Low"),
    medium = _("Medium"),
    high = _("High"),
    xhigh = _("Extra High"),
    max = _("Max"),
    dynamic = _("Dynamic"),
    none = _("Off"),
}

--- THE steps of the reasoning for all models, in the order they are shown (B547):
--- the stored name, its words, and those for a narrow place where they are others.
--- The settings row, the Reasoning window and every label read this one list. What a
--- step asks of a model: ModelConstraints.stepAsks. (The two ends keep the names
--- they were stored under while there were three steps.)
ReasoningPrefs.STEPS = {
    { value = "default", text = _("Default (let each model decide)"), short = _("Default") },
    { value = "minimal", text = _("Off where possible") },
    { value = "low", text = EFFORT_LABELS.low },
    { value = "medium", text = EFFORT_LABELS.medium },
    { value = "high", text = EFFORT_LABELS.high },
    { value = "maximum", text = EFFORT_LABELS.max },
}
local BY_VALUE = {}
for _idx, step in ipairs(ReasoningPrefs.STEPS) do BY_VALUE[step.value] = step end

--- Compose the per-model storage key.
--- @param provider string
--- @param model string
--- @return string
function ReasoningPrefs.modelKey(provider, model)
    return tostring(provider or "?") .. "/" .. tostring(model or "?")
end

-- Read-only view of the prefs root (never nil).
local function root(features)
    return (features and features.reasoning_prefs) or {}
end

--- The step for all models.
--- @return string a value of ReasoningPrefs.STEPS
function ReasoningPrefs.getStance(features)
    local s = root(features).stance
    return BY_VALUE[s] and s or "default"
end

--- That step in a word or two.
function ReasoningPrefs.stanceLabel(features)
    local step = BY_VALUE[ReasoningPrefs.getStance(features)]
    return step.short or step.text
end

--- @return table|nil
function ReasoningPrefs.getModelPref(features, provider, model)
    local m = root(features).models
    return m and m[ReasoningPrefs.modelKey(provider, model)] or nil
end

-- Ensure features.reasoning_prefs (and an optional sub-table) exists; return it.
local function ensure(features, subkey)
    features.reasoning_prefs = features.reasoning_prefs or {}
    local rp = features.reasoning_prefs
    if subkey then
        rp[subkey] = rp[subkey] or {}
    end
    return rp
end

--- Set the step for all models. Mutates features.
function ReasoningPrefs.setStance(features, stance)
    ensure(features).stance = BY_VALUE[stance] and stance or "default"
end

--- Set (or clear, pref=nil) a per-model preference. Mutates features.
function ReasoningPrefs.setModelPref(features, provider, model, pref)
    ensure(features, "models").models[ReasoningPrefs.modelKey(provider, model)] = pref
end

function ReasoningPrefs.clearModelPref(features, provider, model)
    local rp = root(features)
    if rp.models then rp.models[ReasoningPrefs.modelKey(provider, model)] = nil end
end

--- Resolve the effective decision for a provider/model from stored prefs only
--- (no per-action override). Used for the QS chip and the Settings effective view.
--- @return table decision (see ModelConstraints.resolveReasoning)
function ReasoningPrefs.resolve(features, provider, model)
    return ModelConstraints.resolveReasoning(provider, model, {
        global_stance = ReasoningPrefs.getStance(features),
        model_pref = ReasoningPrefs.getModelPref(features, provider, model),
    })
end

--- Human label for an effort/budget level key.
function ReasoningPrefs.effortLabel(opt)
    if not opt then return _("On") end
    return EFFORT_LABELS[opt] or (opt:sub(1, 1):upper() .. opt:sub(2))
end

-- What a decision comes to, in a word; `at_default` where the model is left to
-- itself. A step for all models that changes nothing on this one (Low, on a model
-- that thinks only when asked) is said as what the model then does.
local function inWords(d, at_default)
    if d.axis == "none" then return (d.mode == "on") and _("Always on") or _("None") end
    if d.send_nothing and not d.step then return at_default end
    if d.mode == "off" then return _("Off") end
    if d.option then return ReasoningPrefs.effortLabel(d.option) end
    return _("On")
end

--- Short label for the effective reasoning state of provider/model.
--- e.g. "Default", "Off", "High", "Dynamic", "Always on", "None".
function ReasoningPrefs.summaryLabel(features, provider, model)
    -- (short "Default": maintainer 2026-07-11, QS chips must stay short for e-ink
    -- visuals; the chip's "Reasoning: …" says of what, and the pickers keep the
    -- explicit "Model API default")
    return inWords(ReasoningPrefs.resolve(features, provider, model), _("Default"))
end

--- What the step for all models comes to on one model, whatever is picked for the
--- model itself: the value in its row "Follow global (…)".
function ReasoningPrefs.followLabel(features, provider, model)
    return inWords(ModelConstraints.resolveReasoning(provider, model,
        { global_stance = ReasoningPrefs.getStance(features) }), _("model default"))
end

return ReasoningPrefs
