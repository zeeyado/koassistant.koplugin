--[[--
What the Quick preset turns off, what the toolbar says while it does, and what a
chat has of its own behind it.

Quick is on for what the reader types and for the few actions that take it
(ActionService.takesQuick); every other action goes by the buttons' own values,
as its marks say. So a button of the toolbar that the preset has changed reads
the preset's value with an asterisk ("Web OFF*"), in the input window and in the
Reply box, and its long press says in a sentence what the asterisk means (B1052).

A part of the preset is a facet here: "web", "tools" (Text Search) or "domain".
No window, no settings file: everything is read from the tables handed in.

@module koassistant.request.quick_preset
]]

local _ = require("koassistant.core.gettext")

local QuickPreset = {}

-- A tap on Web or Text while Quick is on makes that button the reader's own
-- again for this chat: the preset stands down for it (pin-beats-preset)
local TOUCHED = { web = "_session_web_touched", tools = "_session_tools_touched" }

--- On record in _before_quick for a chat with no On or Off of its own for Text:
--- it follows the settings (BookToolRunner.isOn), and does so again once Quick is
--- off. (nil there says that nothing is on record.)
QuickPreset.FOLLOWS = "follows"

--- Whether the preset turns a facet off, ONE rule for every request, label and
--- notice. `quick_on` is passed by the caller because two signals exist: the
--- bake reads the dispatch consumable _quick_answer_active, the buttons and the
--- Reply box the session's state. Web leaves alone an action that always
--- searches; Text Search has no such exception HERE, because the bake turns it
--- off for every predefined action on its own (deliberate, pinned by the unit
--- test); the domain is left out only where the reader asks for it (Skip domain
--- lens, off as shipped), never an action's own. Book info is no facet: a
--- privacy switch has one home per scope (Settings → Privacy & Data, the gear
--- menu's Send book info for a chat, the hold menu for one run).
--- @param facet string "web" | "tools" | "domain"
--- @param quick_on any truthy while Quick is on
--- @param features table|nil
--- @param action table|nil the action the request is for
--- @return boolean
function QuickPreset.forces(facet, quick_on, features, action)
    if not quick_on or not features then return false end
    if facet == "web" then
        if action and action.enable_web_search == true then return false end
        return features.quick_preset_web_off ~= false and not features[TOUCHED.web]
    end
    if facet == "tools" then
        return features.quick_preset_tools_off ~= false and not features[TOUCHED.tools]
    end
    if facet == "domain" then
        return features.quick_preset_skip_domain == true and not (action and action.domain)
    end
    return false
end

--- What a button of the toolbar shows, and whether that is the preset's doing:
--- only where the preset gives it another value than its own. One that was off
--- anyway says nothing new and gets no asterisk, nor does one the reader tapped
--- while Quick is on.
--- @param own boolean|nil the button's own value
--- @return boolean|nil value, boolean by_quick
function QuickPreset.shown(facet, own, quick_on, features)
    if not QuickPreset.forces(facet, quick_on, features) then return own, false end
    return false, own == true
end

--- A button's words, with the asterisk where the preset changed it.
function QuickPreset.signed(label, by_quick)
    if by_quick then return label .. "*" end
    return label
end

--- What the asterisk means: the line under the title of the picker that a long
--- press on such a button opens (nil for a button that has none).
function QuickPreset.note(by_quick)
    if not by_quick then return nil end
    return _("* Quick turned this off for what you type and for actions that take Quick (⚡). Other actions can still use it.")
end

--- Web and Text as a chat itself has them, apart from the preset that may hold
--- them off: what its first quick reply put away (_quick_reply_orig), else what
--- the preset turned off as the chat began (_before_quick, written by the
--- bake), else what the chat runs with. THE one answer for the Reply box's two
--- buttons, for a reply's overrides and for what is saved of the chat.
--- @param config table|nil the chat's own
--- @return boolean|nil web, boolean|nil tools (nil = the reader's setting holds)
function QuickPreset.own(config)
    local f = config and config.features or {}
    local orig = f._quick_reply_orig
    if orig then return orig.enable_web_search, orig.tools_active end
    local before = f._before_quick or {}
    local web, tools = before.web, before.tools
    if web == nil then web = config and config.enable_web_search end
    if tools == nil then
        tools = f._tools_active
    elseif tools == QuickPreset.FOLLOWS then
        tools = nil
    end
    return web, tools
end

--- The other way: the reader gave the chat a new value for Web or Text (a
--- default picked in the Reply box, which counts in the chat too, or a tap there
--- before Quick was turned on).
--- @param config table the chat's own, its features included
--- @param facet string "web" | "tools"
--- @param on boolean|nil nil for Text: the chat follows the settings from here on
function QuickPreset.setOwn(config, facet, on)
    local f = config.features
    local orig, before = f._quick_reply_orig, f._before_quick
    if facet == "web" then
        config.enable_web_search = on
        if orig then orig.enable_web_search = on end
    else
        f._tools_active = on
        if orig then orig.tools_active = on end
    end
    -- (a new table: an earlier copy of the chat's settings can hold the same one)
    if before then
        local now = { web = before.web, tools = before.tools }
        now[facet] = on
        if facet == "tools" and on == nil then now.tools = QuickPreset.FOLLOWS end
        f._before_quick = now
    end
    f[TOUCHED[facet]] = nil
end

--- What a saved chat keeps of Web or Text: the chat's own value, also while the
--- preset holds it off, and whether the reader set it against the preset. A chat
--- opened again then shows the buttons it was left with, and turning Quick off
--- there brings back what it had.
--- @return boolean|nil value (nil = nothing to keep), boolean|nil pinned
function QuickPreset.saved(facet, config)
    local f = config and config.features or {}
    local now
    if facet == "web" then now = config and config.enable_web_search else now = f._tools_active end
    if now == nil then return nil end
    now = now == true
    if f._session_quick_answer ~= true then return now end
    if not QuickPreset.forces(facet, true, f) then
        return now, f[TOUCHED[facet]] and true or nil
    end
    -- (on in spite of the preset: a tap in the Reply box)
    if now then return true, true end
    local web, tools = QuickPreset.own(config)
    if facet == "web" then return web end
    return tools
end

--- A saved chat's pins (saved's second answers), on its own copy of the
--- settings; nothing handed over = none (a chat that has none, Quick turned on).
function QuickPreset.restorePins(features, web_pinned, tools_pinned)
    features[TOUCHED.web] = web_pinned and true or nil
    features[TOUCHED.tools] = tools_pinned and true or nil
end

return QuickPreset
