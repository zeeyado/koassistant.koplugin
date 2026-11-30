--[[--
KOReader's long-press settings, and which of the plugin's switches they let
run (B792).

KOReader decides which of its own functions a long-press ends in
(ReaderHighlight:onHoldRelease): a word held in place is looked up, unless
the reader turned "Dictionary on single word selection" off, which makes it
selected text; selected text takes the Long-press action, of which "Ask with
popup dialog" alone opens the highlight menu and "Dictionary" looks the whole
selection up; "Do nothing" ends every long-press before it starts. A very long
press opens the menu whatever the action.

Each switch of the plugin's takes over ONE of those functions, so it runs only
while KOReader's settings call that function. The plugin never changes a
KOReader setting by itself: `blocked` says why a switch cannot run, `notice`
words it for the reader, and `apply` is the one tap they are offered.

Pure but for `read` and `apply`, which take KOReader's settings object.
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

--- Why a switch cannot run under KOReader's long-press settings, pure.
-- "highlight" (the highlight bypass) and "short" (Short Selections as a Word)
-- take over the highlight menu, which opens for selected text under "Ask with
-- popup dialog" alone. "dictionary" (the dictionary bypass) takes over the
-- lookup, which a held word reaches unless it is treated as selected text, and
-- which the Long-press action "Dictionary" gives every selection.
-- @param kind string "highlight" | "dictionary" | "short"
-- @param state table LongPress.read's result
-- @return table|nil { why = "action" | "nothing" | "single_word", action,
--   fix = { action = "ask", single_word = false } (what `apply` would change) }
function LongPress.blocked(kind, state)
    local action, single = state.action, state.single_word
    if kind == "dictionary" then
        if action == "nothing" then
            local fix = { action = "ask" }
            if single then fix.single_word = false end
            return { why = "nothing", action = action, fix = fix }
        end
        if single and action ~= "dictionary" then
            return { why = "single_word", action = action, fix = { single_word = false } }
        end
        return nil
    end
    if action == "ask" then return nil end
    return {
        why = action == "nothing" and "nothing" or "action",
        action = action,
        fix = { action = "ask" },
    }
end

local HEADS = {
    highlight = function() return _("The highlight bypass is on, but it cannot run yet.") end,
    dictionary = function() return _("The dictionary bypass is on, but it cannot run yet.") end,
    short = function() return _("Short Selections as a Word is on, but it cannot run yet.") end,
}

--- The notice for a switch that cannot run: what is on, which setting of
--- KOReader's keeps it from running, and the question whose yes is `apply`.
--- KOReader's own labels are named as its menu shows them.
function LongPress.notice(kind, block)
    local path = koLabel("Taps and gestures") .. " → " .. koLabel("Long-press on text")
    local single_label = koLabel("Dictionary on single word selection")
    local ask = koLabel(LongPress.ACTION_NAMES.ask)
    local cause, question
    if block.why == "single_word" then
        cause = T(_("KOReader's own setting %1 → %2 is off, so a long-pressed word is treated as selected text and is not looked up."), path, single_label)
        question = _("Turn it on?")
    else
        local name = koLabel(LongPress.ACTION_NAMES[block.action] or tostring(block.action))
        if block.why == "nothing" then
            cause = T(_("KOReader's own setting %1 is on \"%2\", so a long-press on text does nothing."), path, name)
        else
            cause = T(_("KOReader's own setting %1 is on \"%2\", so KOReader does that with selected text."), path, name)
        end
        if block.fix.single_word == false then
            question = T(_("Set it to \"%1\" and turn on %2?"), ask, single_label)
        else
            question = T(_("Set it to \"%1\"?"), ask)
        end
    end
    return (HEADS[kind] or HEADS.highlight)() .. "\n\n" .. cause .. "\n\n" .. question
end

--- The one tap: KOReader's settings changed as `fix` says, the way its own
--- menu changes them (ReaderHighlight:onSetHighlightAction; the switch's
--- flipNilOrFalse).
-- @param fix table a block's `fix`
-- @param settings KOReader's settings object
-- @param view the open reader's view, when a book is open: it keeps "Do
--   nothing" as a flag of its own
function LongPress.apply(fix, settings, view)
    if fix.action then
        settings:saveSetting("default_highlight_action", fix.action)
        if view and view.highlight then
            view.highlight.disabled = fix.action == "nothing"
        end
    end
    if fix.single_word == false then
        settings:delSetting("highlight_action_on_single_word")
    end
end

return LongPress
