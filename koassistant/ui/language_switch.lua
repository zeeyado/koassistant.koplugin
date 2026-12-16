--[[
koassistant/ui/language_switch.lua - the AI response language row of a
sending window's gear (B893): the input window's and a chat window's (its
reply box's too), under the model row.

A chat can be answered in a language of its own: one of Your Languages,
picked here, for this chat alone and kept with it; Follow gives it back to
the book's language or the global one. The row shows only when Your
Languages holds two or more. What a pick does to the requests is
SystemPrompts.pickedLanguageInstruction / pickedLanguageLine, put on the wire
by BookToolRunner.queryWith; the pick itself is features._session_language on
the chat's config (the input window's: through the dialog's life, as Send
book info).

ModelSwitch.gearRows places the row; the labels are pure (unit-tested).
]]

local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local Languages = require("koassistant.core.languages")

local LanguageSwitch = {}

--- Your Languages as a list (Additional Languages do not count). Pure.
--- @param features table
--- @return table language ids, in their order
function LanguageSwitch.choices(features)
    features = features or {}
    local list = require("koassistant.books.book_settings").languageList(
        features.interaction_languages or features.user_languages)
    local out, seen = {}, {}
    for _idx, id in ipairs(list) do
        if type(id) == "string" and id ~= "" and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

--- Whether the row is offered: Your Languages holds two or more. Pure.
function LanguageSwitch.offered(features)
    return #LanguageSwitch.choices(features) >= 2
end

--- The global primary language (the setting the Follow row falls back to). Pure.
function LanguageSwitch.globalLanguage(features)
    features = features or {}
    return (require("koassistant.prompts.system_prompts").parseUserLanguages(
        features.interaction_languages or features.user_languages, features.primary_language))
end

--- The row as the gear names it: the language the chat is answered in, and
--- "(this chat)" when it was picked for the chat. Pure.
--- @param follows string|nil the language the chat follows (nil: the global one)
--- @param picked string|nil the chat's own language
--- @param features table
function LanguageSwitch.rowText(follows, picked, features)
    if type(picked) == "string" and picked ~= "" then
        return T(_("%1 (this chat)"), T(_("AI response language: %1"), Languages.getDisplay(picked)))
    end
    return T(_("AI response language: %1"),
        Languages.getDisplay(follows or LanguageSwitch.globalLanguage(features)))
end

--- The Follow row: whose language the chat follows, and which. Pure.
--- @param follows string|nil the language the chat follows (nil: the global one)
--- @param features table
function LanguageSwitch.followText(follows, features)
    local global = LanguageSwitch.globalLanguage(features)
    if follows and follows ~= global then
        return T(_("Follow book (%1)"), Languages.getDisplay(follows))
    end
    return T(_("Follow global (%1)"), Languages.getDisplay(follows or global))
end

--- The row for a gear menu.
--- @param plugin the plugin's instance
--- @param spec table {
---   picked = function() -> string|nil    the chat's own language, nil = it follows,
---   follows = function() -> string|nil   the language it follows (nil: the global one),
---   pick = function(language|nil)        a pick for the chat; nil = follow,
---   say = boolean                        a notice after a pick (an open chat) }
--- @param done function closes the gear menu (and redraws what it was over)
--- @return table|nil the row (a ButtonDialog button), nil when not offered
function LanguageSwitch.row(plugin, spec, done)
    local features = plugin.settings:readSetting("features") or {}
    if type(spec) ~= "table" or not LanguageSwitch.offered(features) then return nil end
    return {
        text = LanguageSwitch.rowText(spec.follows(), spec.picked(), features),
        callback = function() LanguageSwitch.show(plugin, spec, done) end,
    }
end

--- The list: Follow, then each of Your Languages, the one in effect marked.
function LanguageSwitch.show(plugin, spec, done)
    local features = plugin.settings:readSetting("features") or {}
    local picked = spec.picked()
    if picked == "" then picked = nil end
    local follows = spec.follows()
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function dot(on) return on and "\u{25CF} " or "\u{25CB} " end
    local function choose(language)
        UIManager:close(dialog)
        if language ~= picked then
            spec.pick(language)
            if spec.say then
                UIManager:show(require("ui/widget/notification"):new{
                    text = T(_("This chat now answers in %1."), Languages.getDisplay(
                        language or follows or LanguageSwitch.globalLanguage(features))),
                })
            end
        end
        if done then done() end
    end
    local buttons = {
        {{ text = dot(picked == nil) .. LanguageSwitch.followText(follows, features),
           callback = function() choose(nil) end }},
    }
    for _idx, id in ipairs(LanguageSwitch.choices(features)) do
        local language = id
        table.insert(buttons, {{ text = dot(picked == language) .. Languages.getDisplay(language),
            callback = function() choose(language) end }})
    end
    dialog = ButtonDialog:new{
        title = _("AI response language"),
        title_align = "center",
        width_factor = 0.7,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

return LanguageSwitch
