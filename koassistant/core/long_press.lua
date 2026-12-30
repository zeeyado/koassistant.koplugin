--[[--
KOReader's long-press settings, and the plugin's switches that take a
long-press over (B792, B799).

KOReader decides which of its own functions a long-press ends in
(ReaderHighlight:onHoldRelease): a word held in place is looked up, unless
the reader turned "Dictionary on single word selection" off, which makes it
selected text; selected text takes the Long-press action, of which "Ask with
popup dialog" opens the highlight menu and every other choice does its own
thing; "Do nothing" ends every long-press before it starts. A very long press
opens the menu whatever the action.

A switch of the plugin's that is ON takes its touch whatever KOReader's action
is: the bypasses bypass what the reader chose there, and turning one off gives
the touch back to KOReader. `plan` says what a release becomes; main.lua's
wrapper of onHoldRelease hands KOReader a long hold for a release a switch
takes (KOReader's own way from any action to the highlight menu), and its
wrapper of that menu runs the switch `takes` names. No setting of KOReader's
is read differently or written for it.

The one thing no switch takes over is "Do nothing": KOReader starts no
selection then, so there is nothing to take. `blocked` says so, `notice` words
it for the reader, and `apply` is the one tap they are offered. What KOReader does
while no switch is on can be picked from our settings too (B1147): `choices` is
KOReader's own list, and a pick goes through `apply`.

Pure but for `read` and `apply`, which take KOReader's settings object, and
`choices`, which reads KOReader's list.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local LongPress = {}

--- KOReader's own names of its long-press actions (the message ids of
--- ReaderHighlight's list), so that a notice names the action as its menu does
LongPress.ACTION_NAMES = {
    ask = "Ask with popup dialog",
    nothing = "Do nothing",
    highlight = "Highlight",
    select = "Select and highlight",
    note = "Add note",
    translate = "Translate",
    wikipedia = "Wikipedia",
    dictionary = "Dictionary",
    search = "Fulltext search",
}

-- A label of KOReader's own menu, in the language KOReader shows it in
local function koLabel(msgid)
    local ok, gettext = pcall(require, "gettext")
    local text = ok and gettext and gettext(msgid) or nil
    return type(text) == "string" and text or msgid
end

-- Their order in KOReader's menu
local ORDER = { "ask", "nothing", "highlight", "select", "note", "translate", "wikipedia", "dictionary", "search" }

--- What its menu lets one pick, in its order and its words: the table of the KOReader
--- that runs, which may know of more than this file does; without it (a test), ours.
-- @return table { { id, label }, ... }
function LongPress.choices()
    local ok, module = pcall(require, "apps/reader/modules/readerhighlight")
    local own = ok and type(module) == "table" and module.long_press_action
    local list = {}
    for _idx, entry in ipairs(type(own) == "table" and own or {}) do
        if type(entry) == "table" and type(entry[1]) == "string" and type(entry[2]) == "string" then
            list[#list + 1] = { id = entry[2], label = entry[1] }
        end
    end
    if #list == 0 then
        for i, id in ipairs(ORDER) do list[i] = { id = id, label = koLabel(LongPress.ACTION_NAMES[id]) } end
    end
    return list
end

--- One of them by the name its menu shows
function LongPress.actionLabel(action)
    local name = LongPress.ACTION_NAMES[action]
    if name then return koLabel(name) end
    for _idx, choice in ipairs(LongPress.choices()) do
        if choice.id == action then return choice.label end
    end
    return tostring(action)
end

--- The name of the setting itself, as its menu shows it
function LongPress.settingLabel() return koLabel("Long-press on text") end

--- Whether KOReader looks a word up at a long press, as it is set now, pure: as it comes
--- it does; with "Dictionary on single word selection" off a word is text like any other
--- and its Long-press action decides.
-- @param state table read's result
function LongPress.looksUp(state)
    if state.action == "nothing" then return false end
    return not state.single_word or state.action == "dictionary"
end

--- What a long press on a word can bring up, by the names Settings has, pure. KOReader's
--- own way is named by what KOReader is set to now, never by how it comes (B1196).
-- @param state table read's result
-- @param bypass string the Dictionary Bypass with its action (AskGPT:bypassLabel)
-- @return table { window, popup, ai }
function LongPress.wordPlaces(state, bypass)
    return {
        window = LongPress.looksUp(state) and _("KOReader's Dictionary Window (default)")
            or T(_("As set in KOReader: %1"), LongPress.actionLabel(state.action)),
        popup = _("KOReader's Dictionary in the Minimal Popup"),
        ai = bypass,
    }
end

--- Which of them it is now, pure.
-- @param features the plugin's settings
-- @return string "ai" | "popup" | "window"
function LongPress.wordPlace(features)
    if features.dictionary_bypass_enabled == true then return "ai" end
    return features.dictionary_in_popup == true and "popup" or "window"
end

--- Puts it on one of them, pure. "ai" leaves the popup's switch alone: it
--- decides about the words that still go to KOReader's dictionary.
-- @param features the plugin's settings, written to
-- @return boolean whether the dictionary bypass was turned over by it
function LongPress.setWordPlace(features, place)
    local ai = place == "ai"
    local switched = (features.dictionary_bypass_enabled == true) ~= ai
    features.dictionary_bypass_enabled = ai
    if not ai then features.dictionary_in_popup = place == "popup" end
    -- (the wizard has nothing left to ask)
    features._dictionary_popup_decided = true
    return switched
end

--- What KOReader's settings say now. Nothing is written: a missing value is
--- read as KOReader reads it.
-- @param settings KOReader's settings object (G_reader_settings)
-- @return table { action = the Long-press action's id, single_word = true
--   when a held word is treated as selected text }
function LongPress.read(settings)
    local action = settings and settings:readSetting("default_highlight_action")
    local single = settings and settings:readSetting("highlight_action_on_single_word")
    return {
        action = type(action) == "string" and action or "ask",
        single_word = single == true,
    }
end

--- The plugin's switches that take a long-press over, from its settings.
-- @return table { dictionary_bypass, highlight_bypass, short_words (1 = off) }
function LongPress.switches(features)
    features = features or {}
    return {
        dictionary_bypass = features.dictionary_bypass_enabled and true or false,
        highlight_bypass = features.highlight_bypass_enabled and true or false,
        short_words = tonumber(features.short_selection_words) or 1,
    }
end

--- Which switch takes a selection KOReader would give its Long-press action,
--- pure. The word rule first: a word goes where a word goes.
-- @param touch table { held_word = a word held in place (KOReader's
--   is_word_selection), as_word = the selection counts as a word by the
--   reader's Look Up Short Selections }
-- @param on table LongPress.switches' result
-- @return string|nil "word" = KOReader's lookup of a held word, which the
--   dictionary bypass takes; "lookup" = KOReader's lookup of a selection (its
--   dictionary, or the dictionary bypass's action); "bypass" = the highlight
--   bypass's action; nil = none, KOReader's own action
function LongPress.takes(touch, on)
    if touch.held_word and on.dictionary_bypass then return "word" end
    if (on.short_words or 1) > 1 and touch.as_word then return "lookup" end
    if on.highlight_bypass then return "bypass" end
    return nil
end

--- Which switch takes what a long press picked from the picture of a page
--- (page_hold.lua), pure. There KOReader's own lookup would cost a request that nobody
--- asked for, so where KOReader would open its dictionary the menu opens, which has it.
-- @param state table LongPress.read's result
-- @param touch table takes' touch
-- @param on table LongPress.switches' result
-- @return string|nil "dictionary" = the dictionary bypass's action, "highlight" = the
--   highlight bypass's; nil = the menu
function LongPress.onPicture(state, touch, on)
    local take = LongPress.takes(touch, on)
    if take == "word" or take == "lookup" and on.dictionary_bypass then return "dictionary" end
    if take ~= "bypass" or touch.held_word and not state.single_word then return nil end
    return "highlight"
end

--- What a release in the book becomes, pure.
-- @param state table LongPress.read's result
-- @param touch table takes' touch, and long = a real very long press
-- @param on table LongPress.switches' result
-- @return table { take = takes' answer, lift = whether KOReader must be handed
--   a long hold so that its dispatch ends in the highlight menu, where the
--   plugin's wrapper runs the switch }
function LongPress.plan(state, touch, on)
    -- a very long press is the reader's way to the highlight menu
    if touch.long then return { take = nil, lift = false } end
    -- a held word KOReader looks up itself: that lookup is the dictionary
    -- bypass's already
    if touch.held_word and not state.single_word then return { take = nil, lift = false } end
    local take = LongPress.takes(touch, on)
    -- under "Ask" KOReader opens the menu by itself
    return { take = take, lift = take ~= nil and state.action ~= "ask" }
end

--- Why a switch cannot run at all, pure: KOReader's Long-press action is "Do
--- nothing", under which no long-press starts a selection.
-- @param kind string "highlight" | "dictionary" | "short" | "page" (for the notice)
-- @param state table LongPress.read's result
-- @return table|nil { why = "nothing", action, fix = { action = "ask" } (what
--   `apply` would change) }
function LongPress.blocked(kind, state)
    if state.action ~= "nothing" then return nil end
    return { why = "nothing", action = state.action, fix = { action = "ask" } }
end

local HEADS = {
    highlight = function() return _("The highlight bypass is on, but it cannot run yet.") end,
    dictionary = function() return _("The dictionary bypass is on, but it cannot run yet.") end,
    short = function() return _("Look Up Short Selections is on, but it cannot run yet.") end,
    page = function() return _("Read Pages as Images is on, but a long-press cannot use it yet.") end,
}

--- The notice for a switch that cannot run: what is on, the setting of
--- KOReader's that keeps it from running, and the question whose yes is
--- `apply`. KOReader's own labels are named as its menu shows them.
function LongPress.notice(kind, block)
    local path = koLabel("Taps and gestures") .. " → " .. LongPress.settingLabel()
    local name, ask = LongPress.actionLabel(block.action), LongPress.actionLabel("ask")
    return (HEADS[kind] or HEADS.highlight)() .. "\n\n"
        .. T(_("KOReader's own setting %1 is on \"%2\", so a long-press on text does nothing."), path, name) .. "\n\n"
        .. T(_("Set it to \"%1\"?"), ask)
end

--- KOReader's Long-press action changed as `fix` says, the way its own menu
--- changes it (ReaderHighlight:onSetHighlightAction).
-- @param fix table a block's `fix`, or { action = one of `choices` }
-- @param settings KOReader's settings object
-- @param view the open reader's view, when a book is open: it keeps "Do
--   nothing" as a flag of its own
function LongPress.apply(fix, settings, view)
    if not fix.action then return end
    settings:saveSetting("default_highlight_action", fix.action)
    if view and view.highlight then
        view.highlight.disabled = fix.action == "nothing"
    end
end

return LongPress
