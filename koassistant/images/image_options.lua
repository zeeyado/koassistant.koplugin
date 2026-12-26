--[[--
The picture popup (B537): what one picture is drawn with, on a tap of Generate
Image, at Illustrate… and at a picture's Regenerate… (picture_actions.lua: there
every value is that picture's alone), in the shape of the scope and source popup
(the button that draws at the foot).
First the note and the X-Ray entries the prompt writer reads (a passage
picture: at first the entries the passage and the note name, carried entries
among them), both gone after the run; a picture in the reader's own words
(B965) has those words there, "What to draw: …", in the note's place, and its
entries go along whether or not a writer reads them. What was attached in the
chat window (B965) has a button there too, and only then: "Attached: …" opens
the window's own Attach menu on this picture's list; X-Ray entries attached
there (B546) are on the list of entries instead. Then the settings (image round S9,
B496), each a button that names it and shows its value, a tap opens its list
(the X-Ray creation form's dials: "Shape: Portrait ▾", two to a row): Prompt
(Write the prompt with AI; for the reader's own words Write it out with AI,
a setting of its own) beside Style, Shape beside Detail, the provider
beside the model that draws. Those are the Settings rows themselves, built
from the schema through SettingsManager, so a pick is the setting, saved as
Settings → Advanced → Image Generation saves it. The popup stays open under
the pickers it opens (the note box, the entry list, the setting lists), so
every exit of a picker returns to it; a change rebuilds it in place.
docs/image_round_plan.md sections 12 and 13.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ImageOptions = {}

-- Each image provider's model row (settings_schema.lua)
local MODEL_ROW = {
    openai = "image_gen_model_openai",
    xai = "image_gen_model_xai",
    gemini = "image_gen_model_gemini",
    openrouter = "image_gen_model_openrouter",
    replicate = "image_gen_model_replicate",
}

-- The longest a note, the picked names or a value show on their button; a
-- typed style shares its row with the Layout
local SHOWN_MAX = 40
local STYLE_MAX = 20

--- A picker's items as the quick-settings popup shows them: a label for an
--- item that only computes one (Custom…). Pure.
function ImageOptions.popupItems(items)
    -- one copy, with the quick panels (koassistant/ui/quick_panel.lua)
    return require("koassistant.ui.quick_panel").popupItems(items)
end

--- An open provider's image model in words (a custom provider, B845; any
--- other provider picked under Another provider…, B851): the ID typed for it,
--- or Server default (no model is named, the server draws with its own). Pure.
function ImageOptions.customModelLabel(stored)
    if type(stored) == "string" and stored:find("%S") and stored ~= "default" then return stored end
    return _("Server default")
end

-- The model ID stored for an open provider, nil for Server default
local function storedModelId(plugin, provider)
    local v = (plugin.settings:readSetting("features") or {})["image_gen_model_" .. tostring(provider)]
    return (type(v) == "string" and v:find("%S") and v ~= "default") and v or nil
end

local function saveFeature(plugin, key, value)
    local f = plugin.settings:readSetting("features") or {}
    f[key] = value
    plugin.settings:saveSetting("features", f)
    plugin.settings:flush()
    plugin:updateConfigFromSettings()
end

--- The box an open provider's model ID is typed in (the Style row's Custom…
--- shape). done(id): run when it closes, on Save (with the ID) and on Cancel
--- (nil). An empty Save changes nothing. description = the line under the
--- title; key = the setting the ID is kept in (nil = the one it draws with;
--- PictureChange.modelKey: the one it changes pictures with).
function ImageOptions.askModelId(plugin, provider, done, description, key)
    local UIManager = require("ui/uimanager")
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    local stored = key and (plugin.settings:readSetting("features") or {})[key]
    dialog = InputDialog:new{
        title = _("Image model ID"),
        description = description or _("The image model's ID, as the server names it."),
        input = key and (type(stored) == "string" and stored or "") or storedModelId(plugin, provider) or "",
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                    if done then done() end
                end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    local text = (dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                    UIManager:close(dialog)
                    if text ~= "" then saveFeature(plugin, key or "image_gen_model_" .. tostring(provider), text) end
                    if done then done(text ~= "" and text or nil) end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- The picker of an open provider's image model (B845, PR #130; B851): Server
--- default, or the model's ID typed in a box. Server default is stored as
--- false: a deleted key would not reach the configuration's copy. after: run
--- when the box closes, on Save and on Cancel (the picture popup comes back).
function ImageOptions.customModelItems(plugin, provider, after)
    local key = "image_gen_model_" .. tostring(provider)
    local function stored() return storedModelId(plugin, provider) end
    return {
        {
            text = _("Server default"),
            radio = true,
            checked_func = function() return stored() == nil end,
            callback = function() saveFeature(plugin, key, false) end,
            keep_menu_open = true,
        },
        {
            text_func = function()
                local id = stored()
                return id and T(_("Model ID (%1)"), id) or _("Enter a model ID…")
            end,
            radio = true,
            checked_func = function() return stored() ~= nil end,
            keep_menu_open = true,
            opens_dialog = true,
            callback = function(touchmenu_instance)
                ImageOptions.askModelId(plugin, provider, function()
                    if touchmenu_instance and touchmenu_instance.updateItems then
                        touchmenu_instance:updateItems()
                    end
                    if after then after() end
                end)
            end,
        },
    }
end

--- The picker of Replicate's image model: Default, the listed models by
--- name, then a model ID typed as owner/name (any model on Replicate; one
--- that is not owner/name is not saved). after: run when the box closes, on
--- Save and on Cancel (the picture popup comes back).
function ImageOptions.replicateModelItems(plugin, after)
    local UIManager = require("ui/uimanager")
    local ImageGenerator = require("koassistant.images.image_generator")
    local ModelLists = require("koassistant.request.model_lists")
    local function stored()
        local v = (plugin.settings:readSetting("features") or {}).image_gen_model_replicate
        return (type(v) == "string" and v ~= "" and v ~= "default") and v or "default"
    end
    local function save(value)
        local f = plugin.settings:readSetting("features") or {}
        f.image_gen_model_replicate = value
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        plugin:updateConfigFromSettings()
    end
    local function radio(text, value)
        return {
            text = text,
            radio = true,
            checked_func = function() return stored() == value end,
            callback = function() save(value) end,
            keep_menu_open = true,
        }
    end
    local items = { radio(T(_("Default (%1)"),
        ImageGenerator.modelName("replicate", ModelLists.getDefaultImageModel("replicate")) or "?"), "default") }
    for _idx, id in ipairs(ModelLists.getImageModels("replicate") or {}) do
        local m = ImageGenerator.replicateModel(id)
        items[#items + 1] = radio(m and m.name or id, id)
    end
    items[#items + 1] = {
        text_func = function()
            local id = stored()
            if id ~= "default" and not ImageGenerator.replicateModel(id) then return T(_("Model ID (%1)"), id) end
            return _("Enter a model ID…")
        end,
        radio = true,
        checked_func = function()
            local id = stored()
            return id ~= "default" and not ImageGenerator.replicateModel(id)
        end,
        keep_menu_open = true,
        opens_dialog = true,
        callback = function(touchmenu_instance)
            local InputDialog = require("ui/widget/inputdialog")
            local current = stored()
            local dialog
            dialog = InputDialog:new{
                title = _("Replicate model ID"),
                description = _("The model's ID on Replicate, as owner/name (for example prunaai/p-image)."),
                input = (current ~= "default" and not ImageGenerator.replicateModel(current)) and current or "",
                buttons = { {
                    {
                        text = _("Cancel"),
                        id = "close",
                        callback = function()
                            UIManager:close(dialog)
                            if after then after() end
                        end,
                    },
                    {
                        text = _("Save"),
                        is_enter_default = true,
                        callback = function()
                            local text = (dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                            UIManager:close(dialog)
                            local valid = ImageGenerator.replicateModelId(text)
                            if valid then
                                save(text)
                                if touchmenu_instance and touchmenu_instance.updateItems then
                                    touchmenu_instance:updateItems()
                                end
                            end
                            if after then after() end
                            -- on top of the picture popup that after() brings back
                            if text ~= "" and not valid then
                                UIManager:show(require("ui/widget/infomessage"):new{
                                    text = T(_("\"%1\" is not a Replicate model ID: it is written owner/name."), text),
                                })
                            end
                        end,
                    },
                } },
            }
            UIManager:show(dialog)
            dialog:onShowKeyboard()
        end,
    }
    return items
end

--- The list behind Another provider… (B851), one builder for its three doors
--- (a level of the Settings menu, the picture popup's list swapped, the first
--- tap's question): every other provider the reader has set up whose address
--- gives an images route (ImageGenerator.otherProviders: asked as a custom
--- provider is, at the reader's word, never tested here), then Add custom
--- provider..., the model menu's own dialog. A pick is saved as Provider and
--- asks for the model's ID at once where none is stored for it: such a
--- provider's model is the ID the reader types. A server added here is that
--- pick (the reader came to say who makes the images), unless images cannot
--- be asked at its address, which is then said. after: run once a pick is
--- made and its box has closed. back (the question's list, which closes for
--- the add dialog with nothing under it): run when that dialog ends without
--- a pick. Nothing is written or shown before a tap, and no argument is
--- needed: the menu search calls it.
function ImageOptions.otherItems(plugin, after, back)
    local ImageGenerator = require("koassistant.images.image_generator")
    local function features() return plugin.settings:readSetting("features") or {} end
    local function pick(value, name, touchmenu_instance)
        saveFeature(plugin, "image_gen_provider", value)
        local function done()
            if touchmenu_instance and touchmenu_instance.updateItems then
                touchmenu_instance:updateItems()
            end
            if after then after() end
        end
        if storedModelId(plugin, value) then
            done()
        else
            ImageOptions.askModelId(plugin, value, done,
                T(_("The image model's ID, as %1 names it. Cancel leaves it to the server's own default."), name))
        end
    end
    local list = {}
    for _idx, o in ipairs(ImageGenerator.otherProviders(features(), plugin.settings, plugin)) do
        local value, name = o.value, o.text
        list[#list + 1] = {
            text = name,
            radio = true,
            checked_func = function() return features().image_gen_provider == value end,
            keep_menu_open = true,
            opens_dialog = true,
            callback = function(touchmenu_instance) pick(value, name, touchmenu_instance) end,
        }
    end
    if #list == 0 then
        list[1] = { text = _("No other provider of yours can be asked for images.") }
    end
    list[#list].separator = true
    list[#list + 1] = {
        text = _("Add custom provider..."),
        keep_menu_open = true,
        opens_dialog = true,
        callback = function(touchmenu_instance)
            plugin:showAddCustomProviderDialog(nil, function(id)
                local name = ImageGenerator.providerName(id, plugin, features())
                if type(id) == "string" and ImageGenerator.customEndpoint(id, features()) then
                    pick(id, name, touchmenu_instance)
                    return
                end
                if back then back() end
                require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
                    text = T(_("%1 was added, but it cannot be used for images. That takes an OpenAI-style address, one ending in /v1 or /chat/completions."), name),
                })
            end, back)
        end,
    }
    return list
end

--- That list by itself, for the first tap's question (its Another provider…
--- row). on_pick(provider) once one is picked there and its box has closed;
--- on_back() when the list is closed without a pick (the question again).
function ImageOptions.pickOther(plugin, on_pick, on_back)
    local items = ImageOptions.otherItems(plugin, function()
        local v = (plugin.settings:readSetting("features") or {}).image_gen_provider
        if on_pick and type(v) == "string" and v ~= "" and v ~= "auto" then on_pick(v) end
    end, function()
        ImageOptions.pickOther(plugin, on_pick, on_back)
    end)
    plugin:showQuickSettingsPopup(_("Your other providers (not tested for images):"),
        ImageOptions.popupItems(items), true, on_back)
end

--- The Provider list (B851; the maintainer, 2026-12-07, of a custom provider
--- being the only choice beside the four there were then: "why only that?"):
--- Follow main provider, the image providers and the reader's custom providers that
--- could draw (ImageGenerator.providerOptions), then Another provider…
--- (otherItems). One builder for Settings → Advanced → Image Generation →
--- Provider and the picture popup's Provider button (the row opens a level in
--- the menu, sub_item_table_func, and swaps the popup's list, replace_items).
--- after: run when a box this list opened closes (the popup draws again).
--- one_picture: for a picture that has its provider by name (Regenerate…),
--- Follow main provider is no choice. Nothing is written or shown before a
--- tap, and no argument is needed: the menu search calls it.
function ImageOptions.providerItems(plugin, after, one_picture)
    local ImageGenerator = require("koassistant.images.image_generator")
    local function features() return plugin.settings:readSetting("features") or {} end
    local function picked()
        local v = features().image_gen_provider
        return (type(v) == "string" and v ~= "") and v or "auto"
    end
    -- the provider picked under Another provider…, nil for every other value
    local function other()
        local v = picked()
        return ImageGenerator.builtinEndpoint(v, features()) and v or nil
    end
    local items = {}
    for _idx, o in ipairs(ImageGenerator.providerOptions(features())) do
        local value = o.value
        if not (one_picture and value == "auto") then
            items[#items + 1] = {
                text = o.text,
                radio = true,
                checked_func = function() return picked() == value end,
                callback = function() saveFeature(plugin, "image_gen_provider", value) end,
                keep_menu_open = true,
            }
        end
    end
    local function others() return ImageOptions.otherItems(plugin, after) end
    items[#items + 1] = {
        text_func = function()
            local id = other()
            return id and T(_("Another provider (%1)"), ImageGenerator.providerName(id, plugin, features()))
                or _("Another provider…")
        end,
        -- a choice among the others (a circle, not a box), which leads on
        radio = true,
        checked_func = function() return other() ~= nil end,
        sub_item_table_func = others,
        replace_items = others,
    }
    return items
end

--- Prompt writer's value in words (B850): Chat model, Fast model, or the model
--- picked for it. Pure.
function ImageOptions.writerModelLabel(features)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local mode = PromptWriter.writerMode(features)
    if mode == "pick" then return PromptWriter.pickedModel(features).model end
    if mode == "fast" then return _("Fast model") end
    return _("Chat model")
end

--- Prompt writer's choices (B850; the contributor of PR #130: "a model
--- selection option ... for prompt writing ... by using the existing model
--- selection functionality"): the chat model, the chat provider's fast model,
--- and a model of its own picked from the usual list (ModelSwitch.show: the
--- favorites, the recent picks, More models…), each row naming its model.
--- Settings → Advanced → Image Generation → Prompt writer lists them as they
--- are; the picture popup's Prompt list words them as who writes
--- (opts.written: the model by its id alone, the fast model only where one
--- is known) and a pick there turns the writer on (opts.turn_on, with
--- opts.on = whether it is on). A model of its own is stored as
--- image_gen_writer_model = "pick" beside image_gen_writer_pick = { provider,
--- model }, and only at a real pick: closing the model list changes nothing.
--- after: run when the model list made its pick (the popup draws again).
--- Nothing is written or shown before a tap, and no argument is needed: the
--- menu search calls it.
function ImageOptions.writerModelItems(plugin, after, opts)
    opts = opts or {}
    local PromptWriter = require("koassistant.images.prompt_writer")
    local function features() return plugin.settings:readSetting("features") or {} end
    local function main() return require("koassistant.core.config_helper").mainProvider(features()) end
    local function on() return not opts.on or opts.on() end
    local function save(mode, pick)
        if opts.turn_on then opts.turn_on() end
        local f = features()
        f.image_gen_writer_model = mode
        if pick then f.image_gen_writer_pick = { provider = pick.provider, model = pick.model } end
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        plugin:updateConfigFromSettings()
    end
    -- a model by its id; in the Settings list with its provider when that
    -- is not the chat provider (the popup's rows have no room for it: a row
    -- longer than the popup is wide is drawn smaller, and the run's question
    -- and its progress line name the provider)
    local function named(provider, model)
        if not (type(model) == "string" and model ~= "") then return nil end
        if not opts.written and provider and provider ~= main() then
            local who = plugin.getProviderDisplayName and plugin:getProviderDisplayName(provider) or provider
            return model .. " · " .. tostring(who)
        end
        return model
    end
    local function chatName()
        return named(main(), plugin.getCurrentModel and plugin:getCurrentModel() or nil)
    end
    local function fastName()
        return named(require("koassistant.request.model_lists").resolveTierTarget(main(), "fast"))
    end
    local function pickName()
        local pick = PromptWriter.pickedModel(features())
        return pick and named(pick.provider, pick.model) or nil
    end
    local function radio(mode, text_func)
        return {
            text_func = text_func,
            radio = true,
            checked_func = function() return on() and PromptWriter.writerMode(features()) == mode end,
            callback = function() save(mode) end,
            keep_menu_open = true,
        }
    end
    local items = {
        radio("chat", function()
            local name = chatName()
            if opts.written then
                return name and T(_("Written by AI: chat model (%1)"), name) or _("Written by AI: chat model")
            end
            return name and T(_("Chat model (%1)"), name) or _("Chat model")
        end),
    }
    -- the popup lists the fast model only where the chat provider has one
    -- (or while Prompt writer stands on it); the Settings list always does
    if not opts.written or fastName() or PromptWriter.writerMode(features()) == "fast" then
        items[#items + 1] = radio("fast", function()
            local name = fastName()
            if opts.written then
                return name and T(_("Written by AI: fast model (%1)"), name) or _("Written by AI: fast model (none known)")
            end
            return name and T(_("Fast model (%1)"), name) or _("Fast model (none known, so the chat model)")
        end)
    end
    items[#items + 1] = {
        text_func = function()
            local name = pickName()
            if opts.written then
                return name and T(_("Written by AI: another model (%1)"), name) or _("Written by AI: another model…")
            end
            return name and T(_("Another model (%1)"), name) or _("Another model…")
        end,
        radio = true,
        checked_func = function() return on() and PromptWriter.writerMode(features()) == "pick" end,
        keep_menu_open = true,
        opens_dialog = true,
        callback = function(touchmenu_instance)
            local pick = PromptWriter.pickedModel(features())
            local function done()
                if touchmenu_instance and touchmenu_instance.updateItems then touchmenu_instance:updateItems() end
                if after then after() end
            end
            -- the model picked earlier leads the list (and is where More
            -- models… starts); it is the row marked only while the writer
            -- is on it, so after Chat model or Fast model a tap takes it again
            local in_use = on() and PromptWriter.writerMode(features()) == "pick"
            require("koassistant.ui.model_switch").show(plugin, done, {
                title = _("Prompt writer"),
                current = in_use and pick or false,
                start = pick or nil,
                first = pick and { pick } or nil,
                pick = function(provider, model) save("pick", { provider = provider, model = model }) end,
            })
        end,
    }
    return items
end

-- A text on one line, cut on a whole character
local function shown(text, max)
    local flat = text:gsub("%s+", " "):match("^%s*(.-)%s*$")
    local head = require("koassistant.request.scope_resolver").utf8Head(flat, max or SHOWN_MAX)
    if #head < #flat then head = head .. "…" end
    return head
end

--- The box a style is typed in: the Style list's Custom…, for all books
--- (the Settings row, the picture popup) or for one book, group or folder (the
--- Image style picker). o = { scope ("book" | "group" | "folder", nil = all books), current
--- (the words the box opens with), on_save(text), on_cancel() }. A Save of an
--- empty box is a Cancel: Follow global is the list's own row.
function ImageOptions.askStyle(o)
    o = o or {}
    local UIManager = require("ui/uimanager")
    local InputDialog = require("ui/widget/inputdialog")
    local title, description = _("Custom style"),
        _("How the pictures should look, in your words (for example: a 1920s travel poster).")
    if o.scope == "book" then
        title = _("Custom style (this book)")
        description = _("How this book's pictures should look, in your words (for example: a 1970s science-fiction paperback painting).")
    elseif o.scope == "group" then
        title = _("Custom style (this group)")
        description = _("How the pictures of this group's books should look, in your words (for example: a 1970s science-fiction paperback painting).")
    elseif o.scope == "folder" then
        title = _("Custom style (this folder)")
        description = _("How the pictures of the books in this folder should look, in your words (for example: a 1970s science-fiction paperback painting).")
    end
    local dialog
    dialog = InputDialog:new{
        title = title,
        description = description,
        input = type(o.current) == "string" and o.current or "",
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                    if o.on_cancel then o.on_cancel() end
                end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    local text = (dialog:getInputText() or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
                    UIManager:close(dialog)
                    if text ~= "" then
                        if o.on_save then o.on_save(text) end
                    elseif o.on_cancel then
                        o.on_cancel()
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- A kept look's place in whole percent, nil when it was not recorded
local function keptPercent(look)
    local at = type(look) == "table" and tonumber(look.at) or nil
    return at and math.floor(at * 100 + 0.5) or nil
end

--- The row that opens an entry's look (B883), in the entry's menu: with a
--- kept look, where it was kept (how far the book's X-Ray had reached), so
--- that an old one is seen at a glance. Pure.
function ImageOptions.lookLabel(look)
    if type(look) ~= "table" then return _("Look in pictures…") end
    local pct = keptPercent(look)
    if not pct then return _("Look in pictures (kept)…") end
    return T(_("Look in pictures (kept at %1%)…"), pct)
end

--- The words above the look's box: what a look is, what works, and for a
--- kept one where it was kept. Pure.
function ImageOptions.lookHint(look)
    local hint = _("How this person looks in every picture of this book: face, hair, build, age. Clothes are better left to the scene.")
    local pct = keptPercent(look)
    if pct then hint = hint .. "\n" .. T(_("Kept when the book's X-Ray reached %1%."), pct) end
    return hint
end

--- The picture popup's line for the kept looks a picture will use (B883): it
--- says whose, and a tap opens them. One line of the popup's text budget,
--- ending as the X-Ray form's line does: two people by name, more by their
--- number. Pure.
--- @param names table the people's names, one at least
function ImageOptions.keptLine(names)
    if #names == 1 then
        return T(_("Uses the look you kept for %1. Tap to change."), shown(names[1]))
    end
    if #names == 2 then
        return T(_("Uses the looks you kept for %1 and %2. Tap to change."), shown(names[1]), shown(names[2]))
    end
    return T(_("Uses the looks you kept for %1 people. Tap to change."), #names)
end

--- What a picture is made with of the things attached to it (B965): nil with
--- none, and while the words go as they are (state.as_is, picked in the Prompt
--- list): only a written prompt has anything of them. Pure.
function ImageOptions.attachedOf(state)
    local list = state and state.attached
    if type(list) ~= "table" or #list == 0 or state.as_is then return nil end
    return list
end

--- Whether this picture has something that only a written prompt takes in:
--- what is attached to it; for the reader's own words, what Search the text
--- finds; for a passage's, X-Ray entries that were attached (B546: own words
--- take their entries along either way). Pure.
local function needsWriter(state, words)
    if type(state) ~= "table" then return false end
    if type(state.attached) == "table" and #state.attached > 0 then return true end
    if words then return state.search == true and not state.search_na end
    return state.entries_attached == true
end

--- Whether the book's text is searched for this picture before its prompt is
--- written (Search the text, B965): the row's value, while the model that
--- writes the prompt can search the book, and while there is one that writes
--- it (never with the words as typed). Pure.
function ImageOptions.searches(state)
    return type(state) == "table" and state.search == true and not state.search_na and not state.as_is
end

--- What Search the text starts on for a picture in the reader's own words: as
--- the chat window's Text button was set, else on where the reader turned Text
--- Search on for the book or for all of them. That it ships as on says nothing
--- here: for a picture the search is always a request more. Nothing to search
--- (no book, or not the one that is open): state.search stays nil, no row then.
--- @param state table the picture's own
--- @param book string|nil the picture's book, by its path
--- @param ui table|nil the reader's
--- @param features table the settings
--- @param wanted boolean|nil the window's Text button, nil = not set there, or no window
function ImageOptions.startSearch(state, book, ui, features, wanted)
    local can, why = require("koassistant.images.image_generator").canSearch(features, book, ui)
    if can == nil then return end
    if wanted == nil then
        local on, chosen = require("koassistant.books.book_settings").resolveBookTools(ui.doc_settings, features)
        wanted = on and chosen
    end
    state.search = wanted == true
    state.search_na = not can and why or nil
end

--- Whether AI writes this picture's prompt: the setting of its kind (a
--- passage's, or the reader's own words'); with something attached it does
--- whatever the setting says, unless the words are to go as they are. Pure.
function ImageOptions.writes(state, features, words)
    if needsWriter(state, words) then return not state.as_is end
    return require("koassistant.images.prompt_writer").writerOn(features, words)
end

--- The attached things' button: their names, or the way to add one after the
--- last was taken off. Pure.
function ImageOptions.attachedLabel(state)
    if #state.attached == 0 then return _("Attach…") end
    local names = shown(require("koassistant.request.attachments").labels(state.attached))
    if state.as_is then return T(_("Attached, not used: %1 ▾"), names) end
    return T(_("Attached: %1 ▾"), names)
end

--- The people whose kept look a picture will use (B883), as the run reads
--- them (ImageGenerator.looksFor): the entry to draw (spec.subject), or with
--- the prompt writer on, and always under the reader's own words
--- (spec.words), the people on the picture's list of entries
--- (state.picked, in spec.xray). Each { name, item, category_key, data }.
function ImageOptions.keptLooks(spec, state, features)
    local out = {}
    if type(spec.book) ~= "string" then return out end
    local ImageGenerator = require("koassistant.images.image_generator")
    local PromptWriter = require("koassistant.images.prompt_writer")
    local looks = ImageGenerator.readLooks(spec.book, spec.ui)
    if not next(looks) then return out end
    local function add(data, item, category_key)
        if not (item and PromptWriter.isPerson(category_key)) then return end
        local names, others, main = ImageGenerator.entryNames(data, item, category_key)
        if ImageGenerator.findLook(looks, names, others, main) then
            out[#out + 1] = { name = require("koassistant.xray.xray_parser").getItemName(item, category_key),
                item = item, category_key = category_key, data = data }
        end
    end
    local subject = spec.subject
    if type(subject) == "table" then
        add(subject.data, subject.item, subject.category_key)
    elseif type(spec.xray) == "table" and (spec.words or ImageOptions.writes(state, features)) then
        for _idx, name in ipairs(type(state.picked) == "table" and state.picked or {}) do
            add(spec.xray, ImageGenerator.entryNamed(spec.xray, name))
        end
    end
    return out
end

--- The box of one person's look in pictures (B883): the reader's own words,
--- typed, or drafted by AI on a tap of Draft from the book and changed
--- before anything is kept. o = { file (the book), ui, data (its parsed
--- X-Ray), item, category_key (the person's entry), text (what the box opens
--- with in place of the kept look: a draft, a look read from a picture),
--- on_close() (after Save, Remove or Cancel) }. Save keeps the text (an
--- emptied box removes the look); Remove asks nothing more: the box showed
--- what goes. The box stays open under a draft's question and request, so
--- no way out of them (a declined Wi-Fi, a Cancel, a Stop, a failure) loses
--- what it holds; the draft takes its text's place when it comes.
function ImageOptions.showLook(plugin, o)
    o = o or {}
    local UIManager = require("ui/uimanager")
    local InputDialog = require("ui/widget/inputdialog")
    local Screen = require("device").screen
    local ImageGenerator = require("koassistant.images.image_generator")
    local name = require("koassistant.xray.xray_parser").getItemName(o.item, o.category_key) or ""
    local kept = ImageGenerator.lookOf(o.file, o.ui, o.data, o.item, o.category_key)
    local dialog
    local closed = false
    local function close()
        closed = true
        UIManager:close(dialog)
    end
    local function done()
        if o.on_close then o.on_close() end
    end
    local function save(text)
        -- how far the book's X-Ray has reached: where this look is kept
        local xray = require("koassistant.artifacts.action_cache").parsedXrayFor(o.file)
        ImageGenerator.keepLook(o.file, o.ui, o.data, o.item, o.category_key, text,
            xray and xray.entry and xray.entry.progress_decimal)
    end
    local last = {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                close()
                done()
            end,
        },
    }
    if kept then
        last[#last + 1] = {
            text = _("Remove"),
            callback = function()
                close()
                save(nil)
                done()
            end,
        }
    end
    last[#last + 1] = {
        text = _("Save"),
        is_enter_default = true,
        callback = function()
            local text = dialog:getInputText()
            close()
            -- an emptied box of a person with no look is a Cancel
            if kept or (type(text) == "string" and text:match("%S")) then save(text) end
            done()
        end,
    }
    dialog = InputDialog:new{
        title = T(_("Look in pictures: %1"), name),
        description = ImageOptions.lookHint(kept),
        input = type(o.text) == "string" and o.text or (kept and kept.text) or "",
        input_hint = _("For example: a small, very upright woman in her seventies with silver hair in a tight bun and round steel spectacles"),
        allow_newline = true,
        -- only text_height sizes an InputDialog
        text_height = Screen:scaleBySize(96),
        buttons = {
            { {
                text = _("Draft from the book"),
                callback = function()
                    -- the keyboard out of the question's and the request's
                    -- way, and back after them only where it was up (a
                    -- reader with keys has none on screen)
                    local keyboard = dialog:isKeyboardVisible()
                    if keyboard then dialog:onCloseKeyboard() end
                    ImageGenerator.askLook({
                        plugin = plugin, ui = o.ui, file = o.file, item = o.item, category_key = o.category_key,
                        on_done = function(text)
                            if closed then
                                -- the box went while the network was awaited:
                                -- the draft the reader asked for is shown all the same
                                ImageOptions.showLook(plugin, { file = o.file, ui = o.ui, data = o.data, item = o.item,
                                    category_key = o.category_key, text = text, on_close = o.on_close })
                                return
                            end
                            dialog:setInputText(text, nil, false)
                            if keyboard then dialog:onShowKeyboard() end
                        end,
                        on_stop = function()
                            if keyboard and not closed then dialog:onShowKeyboard() end
                        end,
                    })
                end,
            } },
            last,
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- The note's button: Add a note…, or the note's first words. Pure.
function ImageOptions.noteLabel(note)
    if not (type(note) == "string" and note:match("%S")) then return _("Add a note…") end
    return T(_("Note: %1"), shown(note))
end

--- The words' button (a picture in the reader's own words, B965): What to
--- draw…, or their start. Pure.
function ImageOptions.wordsLabel(words)
    if not (type(words) == "string" and words:match("%S")) then return _("What to draw…") end
    return T(_("What to draw: %1"), shown(words))
end

--- The box a picture in the reader's own words is typed in (B965): the
--- note's box under a title and a hint of its own. on_ok(words), nil when it
--- was left empty; Cancel does nothing.
function ImageOptions.askWords(prefill, on_ok)
    require("koassistant.images.image_generator").askNote(prefill, on_ok, {
        title = _("What to draw"),
        hint = _("The picture in your own words: who or what is in it, where, the light, the mood, how it is drawn"),
    })
end

--- The picks' button: the names on the list, or none; scene = a search of the
--- text fills the list up with who and what it finds. Pure.
function ImageOptions.picksLabel(picked, scene)
    if type(picked) ~= "table" or #picked == 0 then
        return T(_("X-Ray entries: %1 ▾"), scene and _("from the text") or _("none"))
    end
    return T(_("X-Ray entries: %1 ▾"), shown(table.concat(picked, ", ")))
end

--- A note's entries on the picture's list (B537: the popup shows what the
--- writer reads), changed in place: the entries the note names come first
--- (a note's "this is X" brings X, as before the list); the ones an earlier
--- note brought go when this one does not name them; five at most, room made
--- by the entries only the passage names, never by one picked by hand.
--- Pure. Returns the names the note names that did not fit.
--- @param state table { picked = names, from_note = names }
--- @param data table parsed X-Ray
--- @param note string|nil the note (nil = none now)
--- @param passage string|nil the selection
--- @return table names left out
function ImageOptions.addNoteEntries(state, data, note, passage)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local max = PromptWriter.ENTRIES_MAX
    local function names(list)
        local out = {}
        for _idx, e in ipairs(list) do out[#out + 1] = e.name end
        return out
    end
    local function set(list)
        local out = {}
        for _idx, n in ipairs(list or {}) do out[n:lower()] = true end
        return out
    end
    local note_names = names(PromptWriter.entriesFor(nil, data, nil, note))
    local new_note = set(note_names)
    local by_passage = set(names(PromptWriter.entriesFor(passage, data, 100)))
    local old_note = set(state.from_note)
    -- The list without the earlier note's entries this note does not name,
    -- sorted by what may give way: picked by hand, then named by the passage
    local list, hand, passage_only = {}, {}, {}
    for _idx, n in ipairs(type(state.picked) == "table" and state.picked or {}) do
        local low = n:lower()
        if not (old_note[low] and not new_note[low] and not by_passage[low]) then
            list[#list + 1] = n
            if not new_note[low] then
                if by_passage[low] then passage_only[#passage_only + 1] = n else hand[#hand + 1] = n end
            end
        end
    end
    local take, room, left_out = {}, max, {}
    for _idx, n in ipairs(hand) do
        if room > 0 then take[n:lower()] = true; room = room - 1 end
    end
    for _idx, n in ipairs(note_names) do
        if room > 0 then take[n:lower()] = true; room = room - 1 else left_out[#left_out + 1] = n end
    end
    for _idx, n in ipairs(passage_only) do
        if room > 0 then take[n:lower()] = true; room = room - 1 end
    end
    local out, from_note = {}, {}
    for _idx, n in ipairs(note_names) do
        if take[n:lower()] then
            out[#out + 1] = n
            from_note[#from_note + 1] = n
        end
    end
    for _idx, n in ipairs(list) do
        if take[n:lower()] and not new_note[n:lower()] then out[#out + 1] = n end
    end
    state.picked, state.from_note = out, from_note
    return left_out
end

--- X-Ray entries attached in the chat window (B546) are the picture's own from
--- here: on its list, as picked by hand, and no longer among what is attached.
--- They stay there when one of them is not in the X-Ray as this picture may
--- read it (carried over from a book whose text is Never for who draws): the
--- run says why it leaves them out. More than a picture takes: the popup says
--- which stayed behind (state.left_out).
--- @param state table { picked, attached }
--- @param data table|nil the X-Ray its entries are picked from
--- @param book string|nil the picture's book
function ImageOptions.takeEntries(state, data, book)
    local Attachments = require("koassistant.request.attachments")
    local PromptWriter = require("koassistant.images.prompt_writer")
    local entry = type(data) == "table" and book and state.attached
        and Attachments.xrayEntries(book, state.attached)
    if not entry then return end
    for _idx, name in ipairs(entry.names) do
        if #PromptWriter.pickedIn({ name }, data) == 0 then return end
    end
    Attachments.replace(entry, nil, state.attached)
    if #state.attached == 0 then state.attached = nil end
    state.picked, state.left_out, state.entries_attached = {}, {}, true
    for _idx, name in ipairs(entry.names) do
        local list = #state.picked < PromptWriter.ENTRIES_MAX and state.picked or state.left_out
        list[#list + 1] = name
    end
end

--- The words a picture is asked for in (B965), kept as this picture's, and
--- the entries of the book's X-Ray (data, nil = none) they name put on its
--- list, as a note's are. Pure. Returns the names that did not fit.
--- @param state table { words, picked, from_note, style_over }
function ImageOptions.setWords(state, data, words)
    state.words = type(words) == "string" and words:match("%S") and words or nil
    -- (the Style picked over the words before was picked over those)
    state.style_over = nil
    if type(data) ~= "table" then return {} end
    return ImageOptions.addNoteEntries(state, data, state.words, nil)
end

-- What a note or the words name and the list had no room for, said once
local function sayLeftOut(left)
    if #left == 0 then return end
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
        text = T(_("Not added (a picture takes %1 entries at most): %2"),
            require("koassistant.images.prompt_writer").ENTRIES_MAX, table.concat(left, ", ")),
        timeout = 3,
    })
end

--- The popup's rows in order, without widgets. Each:
---   { id, gap = true|nil, kind = "buttons", items = { { id, text, enabled, callback } } }
---   { id, kind = "line", text, callback } (a grey line that takes a tap:
---   the kept looks this picture will use)
--- Rows of buttons draw as one table; gap starts another below a space. A
--- callback changes a setting or the picture's state and then calls rebuild;
--- one that opens a picker leaves the popup open under it.
--- spec: { writer (the Prompt button), note (offer the note), words (the
--- picture is asked for in the reader's own words, state.words, B965),
--- passage (the
--- selection, read for the entry suggestions), xray (the X-Ray whose entries
--- can be picked, carried ones folded in by PromptWriter.withCarried; nil =
--- no picks), book (the picture's book, by its path: the Style button then
--- shows the style in effect for that book and opens the For this book /
--- Global picker; nil = a picture without a book), ui (the reader's, for the
--- book's settings), one_picture (Regenerate…: the values are one picture's),
--- prompt_dial = function(features, rebuild, picker) (that picture's Prompt
--- button, an item) and lines = function(features) (grey lines under the
--- rows, { { id, text, callback }, ... }), subject (Illustrate: { data, item, category_key } = the
--- X-Ray entry the picture draws, for its kept look), attach =
--- function(providers, on_change) (the Attach menu on state.attached; a pick
--- is judged for those providers), state = { note, words,
--- picked, from_note, style_over (the Style goes although the words say how
--- the picture is made), attached (attachments.lua's entries, nil = the
--- window had none), entries_attached (X-Ray entries attached there are on
--- its list: takeEntries), as_is (the words go as they are, nothing attached
--- with them), search (Search the text for the reader's own words, on or off;
--- nil = no row: startSearch), search_na (why the model that writes the
--- prompt cannot search the book, nil = it can), by_hand (the reader changed
--- the list of entries: a search adds nobody to it) } (the picture's own),
--- spoiler (whether the search stops at the reader's page) }.
function ImageOptions.rows(plugin, spec, rebuild)
    local SettingsSchema = require("koassistant.ui.settings_schema")
    local SettingsManager = require("koassistant.ui.settings_manager")
    local ImageGenerator = require("koassistant.images.image_generator")
    local PromptWriter = require("koassistant.images.prompt_writer")
    spec = spec or {}
    local state = spec.state or {}
    local features = plugin.settings:readSetting("features") or {}
    local drawing = ImageGenerator.effectiveProvider(features,
        require("koassistant.core.config_helper").mainProvider(features), plugin.settings)
    local function menuItem(id)
        local item = SettingsSchema:getItemById(id)
        return item and SettingsManager:createMenuItem(plugin, item, SettingsSchema), item
    end
    local function titleOf(mi, fallback)
        return mi and (mi.text_func and mi.text_func() or mi.text) or fallback
    end
    local function picker(label, items)
        plugin:showQuickSettingsPopup(label, ImageOptions.popupItems(items), true, rebuild)
    end
    -- The value a list stands on: its checked item's words
    local function valueOf(items)
        for _idx, it in ipairs(items or {}) do
            if it.checked_func and it.checked_func() then
                return shown(it.text or (it.text_func and it.text_func()) or "")
            end
        end
    end
    local rows = {}

    -- The picture's own: what to draw in the reader's words, on a row of its
    -- own; or the note; and the entries the writer reads
    if spec.words then
        rows[#rows + 1] = { id = "words", kind = "buttons", items = { {
            id = "words",
            text = ImageOptions.wordsLabel(state.words),
            callback = function()
                ImageOptions.askWords(state.words, function(text)
                    -- an emptied box leaves the words that were there
                    if text then sayLeftOut(ImageOptions.setWords(state, spec.xray, text)) end
                    rebuild()
                end)
            end,
        } } }
    end
    local mine = {}
    if spec.note then
        mine[#mine + 1] = {
            id = "note",
            text = ImageOptions.noteLabel(state.note),
            callback = function()
                ImageGenerator.askNote(state.note, function(text)
                    state.note = text
                    if type(spec.xray) == "table" then
                        sayLeftOut(ImageOptions.addNoteEntries(state, spec.xray, text, spec.passage))
                    end
                    rebuild()
                end)
            end,
        }
    end
    -- Search the text (B965): whether the AI looks up in the open book what
    -- the words ask for before it writes the prompt. Whether it can is asked
    -- at every build: the model that writes can change under Prompt
    if spec.words and state.search ~= nil then
        local can, why = ImageGenerator.canSearch(features, spec.book, spec.ui)
        state.search_na = not can and why or nil
        mine[#mine + 1] = {
            id = "search",
            text = state.search_na and _("Search the text: N/A")
                or T(_("Search the text: %1 ▾"), ImageOptions.searches(state) and _("On") or _("Off")),
            callback = function()
                if state.search_na then
                    local writer = PromptWriter.target(features, require("koassistant.core.config_helper").mainProvider(features))
                    local text = require("koassistant.tools.book_tool_runner").unavailableText(state.search_na,
                        writer and ImageGenerator.providerName(writer, plugin))
                    if state.search_na == "provider" then
                        text = text .. "\n\n" .. _("For a picture this is the model that writes its prompt: another one can be picked under Prompt.")
                    end
                    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
                    return
                end
                local function choice(on, text)
                    return {
                        text = text,
                        checked_func = function() return ImageOptions.searches(state) == on end,
                        callback = function()
                            if ImageOptions.searches(state) == on then return end
                            state.search = on
                            -- (only a written prompt has anything of what is found)
                            if on then state.as_is = nil end
                        end,
                    }
                end
                picker(_("Search the text"), {
                    choice(false, _("Off: drawn from your words")),
                    choice(true, spec.spoiler and _("On: the AI looks it up in the book first, up to your page")
                        or _("On: the AI looks it up in the book first")),
                })
            end,
        }
    end
    if type(spec.xray) == "table" and #PromptWriter.pickable(spec.xray) > 0 then
        mine[#mine + 1] = {
            id = "picks",
            text = ImageOptions.picksLabel(state.picked, ImageOptions.searches(state) and not state.by_hand),
            -- only the prompt writer reads them; under the reader's own
            -- words they go along by themselves
            enabled = spec.words or not spec.writer or ImageOptions.writes(state, features),
            callback = function()
                ImageGenerator.pickEntries(
                    PromptWriter.pickerTiers(spec.xray, spec.passage, state.note or state.words, state.picked),
                    state.picked, function(names)
                        if table.concat(names, "\n") ~= table.concat(state.picked or {}, "\n") then
                            state.by_hand = true
                        end
                        state.picked = names
                        -- (the attached ones taken off: the setting decides again)
                        if #names == 0 then state.entries_attached = nil end
                        rebuild()
                    end)
            end,
        }
    end
    if #mine > 0 then
        rows[#rows + 1] = { id = "picture", kind = "buttons", items = mine }
    end
    if spec.attach and type(state.attached) == "table" then
        rows[#rows + 1] = { id = "attached", kind = "buttons", items = { {
            id = "attached",
            text = ImageOptions.attachedLabel(state),
            callback = function()
                local had = #state.attached
                -- who gets what is attached: the prompt writer, and whoever
                -- draws from the prompt it wrote
                local writer = PromptWriter.target(features, require("koassistant.core.config_helper").mainProvider(features))
                local providers = { writer }
                if drawing and drawing ~= writer then providers[#providers + 1] = drawing end
                spec.attach(providers, function()
                    -- (something new is there to be used)
                    if #state.attached > had then state.as_is = nil end
                    rebuild()
                end)
            end,
        } } }
    end
    -- The looks the reader kept for the people this picture draws (B883): a
    -- standing choice made on their entries, so one grey line says it, only
    -- while it applies, and a tap opens the look (several: whose first)
    local kept = ImageOptions.keptLooks(spec, state, features)
    if #kept > 0 then
        local names = {}
        for _idx, k in ipairs(kept) do names[#names + 1] = k.name end
        local function open(k)
            ImageOptions.showLook(plugin, { file = spec.book, ui = spec.ui, data = k.data, item = k.item,
                category_key = k.category_key, on_close = rebuild })
        end
        rows[#rows + 1] = {
            id = "kept_look",
            kind = "line",
            text = ImageOptions.keptLine(names),
            callback = function()
                if #kept == 1 then
                    open(kept[1])
                    return
                end
                local UIManager = require("ui/uimanager")
                local dialog
                local buttons = {}
                for _idx, k in ipairs(kept) do
                    buttons[#buttons + 1] = { { text = k.name, callback = function()
                        UIManager:close(dialog)
                        open(k)
                    end } }
                end
                dialog = require("ui/widget/buttondialog"):new{ title = _("Look in pictures"), buttons = buttons }
                UIManager:show(dialog)
            end,
        }
    end

    -- How the prompt is made (where a prompt is written) on a row of its
    -- own, then the Style beside the Layout (how it is drawn, and what kind
    -- of picture: B882), then Shape and Detail; a tap opens the list
    -- (Style's Custom… asks for the reader's words in a box of its own).
    local first = {}
    local writer_mi = spec.writer and menuItem(spec.words and "image_gen_words_writer" or "image_gen_writer")
    if writer_mi then
        -- the Write the prompt with AI setting (for the reader's own words
        -- the setting of theirs) as two choices; a pick that matches the
        -- setting leaves it. With something attached the choice is this
        -- picture's alone: only a written prompt has anything of it, so the
        -- setting does not decide and is not changed
        local for_this = needsWriter(state, spec.words)
        local function written()
            if for_this then return not state.as_is end
            return writer_mi.checked_func() and true or false
        end
        local function choose(on)
            return function()
                if for_this then
                    state.as_is = not on or nil
                elseif written() ~= on then
                    writer_mi.callback()
                end
            end
        end
        local as_is = spec.words and _("As you typed it") or _("Passage as is")
        first[#first + 1] = {
            id = "prompt",
            text = T(_("Prompt: %1 ▾"), written() and _("Written by AI") or as_is),
            callback = function()
                -- who writes it: Prompt writer's three choices (B850; a pick
                -- turns the writer on), or nobody
                local items = ImageOptions.writerModelItems(plugin, rebuild, {
                    written = true,
                    on = written,
                    turn_on = choose(true),
                })
                -- (as typed is the shipped choice for the reader's own words,
                -- so it leads their list)
                table.insert(items, spec.words and 1 or #items + 1, {
                    text = spec.words and _("Your words as you typed them, with the style")
                        or _("The passage as is, with your note and the style"),
                    checked_func = function() return not written() end,
                    callback = choose(false),
                })
                picker(_("Prompt"), items)
            end,
        }
        rows[#rows + 1] = { id = "prompt", gap = #rows > 0 or nil, kind = "buttons", items = first }
        first = {}
    end
    if spec.prompt_dial then
        rows[#rows + 1] = { id = "prompt", kind = "buttons", items = { spec.prompt_dial(features, rebuild, picker) } }
    end
    local style_mi = menuItem("image_gen_style")
    -- A book's picture (#132): the button names the style in effect for that
    -- book, marked "(book)" where the book or its group has one of its own,
    -- and opens the list every per-book setting has (For this book / Global).
    -- A picture without a book, or whose book is gone from the device, has
    -- the Style setting's own list.
    local has_book = ImageGenerator.bookThere(spec.book)
    local own_style, own_words
    if has_book then own_style, own_words = ImageGenerator.bookStyle(spec.book, spec.ui) end
    local style_value
    if own_style then
        -- a listed style's name, or the start of the book's own words (the
        -- mark already says they are not the setting's)
        local mark = _(" (book)")
        style_value = shown(own_words or PromptWriter.styleLabel({ image_gen_style = own_style }),
            math.max(8, STYLE_MAX - #mark)) .. mark
    else
        style_value = shown(PromptWriter.styleLabel(features), STYLE_MAX)
    end
    -- The reader's own words can say how the picture is made ("a photo of
    -- ...", B1007): they win over the Style. The button says so, and its list
    -- puts the Style back for this picture, or picks another
    local said = spec.words and require("koassistant.images.words_kind").of(state.words) or nil
    local function openStyles()
        local function styleNow()
            return (PromptWriter.styleText(ImageGenerator.withBookStyle(plugin.settings:readSetting("features"),
                has_book and spec.book or nil, spec.ui)))
        end
        local before = styleNow()
        local function done()
            if said and styleNow() ~= before then state.style_over = true end
            rebuild()
        end
        if has_book then
            require("koassistant.books.book_settings").showImageStylePicker({
                plugin = plugin, ui = spec.ui, document_path = spec.book, on_close = done,
            })
        else
            plugin:showQuickSettingsPopup(titleOf(style_mi, _("Style")),
                ImageOptions.popupItems(plugin:imageStyleItems(done)), true, done)
        end
    end
    first[#first + 1] = {
        id = "style",
        text = T(_("Style: %1 ▾"), said and not state.style_over and _("from your words") or style_value),
        callback = function()
            if not said then
                openStyles()
                return
            end
            picker(_("Style"), {
                {
                    text = T(_("From your words: %1"), shown(said, SHOWN_MAX)),
                    checked_func = function() return not state.style_over end,
                    callback = function() state.style_over = nil end,
                },
                {
                    text = style_value,
                    checked_func = function() return state.style_over == true end,
                    callback = function() state.style_over = true end,
                },
                { text = _("Another style…"), opens_dialog = true, callback = openStyles },
            })
        end,
    }
    -- The Layout: the list of the Settings row, or for a book's picture the
    -- list every per-book setting has, marked "(book)" as the Style is
    local layout_mi = menuItem("image_gen_layout")
    local own_layout = has_book and ImageGenerator.bookLayout(spec.book, spec.ui) or nil
    local layout_value
    if own_layout then
        layout_value = PromptWriter.layoutLabel({ image_gen_layout = own_layout }) .. _(" (book)")
    else
        layout_value = layout_mi and valueOf(layout_mi.sub_item_table) or PromptWriter.layoutLabel(features)
    end
    first[#first + 1] = {
        id = "layout",
        text = T(_("Layout: %1 ▾"), layout_value),
        callback = function()
            if has_book then
                require("koassistant.books.book_settings").showImageLayoutPicker({
                    plugin = plugin, ui = spec.ui, document_path = spec.book, on_close = rebuild,
                })
            elseif layout_mi then
                picker(titleOf(layout_mi, _("Layout")), layout_mi.sub_item_table)
            end
        end,
    }
    -- under the Prompt row the two follow at once; without it they start
    -- the dials, below a space
    rows[#rows + 1] = { id = "style", gap = (not writer_mi and not spec.prompt_dial and #rows > 0) or nil,
        kind = "buttons", items = first }
    local look = {}
    local shape_mi = menuItem("image_gen_shape")
    if shape_mi then
        look[#look + 1] = { id = "shape", text = T(_("Shape: %1 ▾"), valueOf(shape_mi.sub_item_table) or ""),
            callback = function() picker(titleOf(shape_mi), shape_mi.sub_item_table) end }
    end
    local detail_mi = menuItem("image_gen_detail")
    if detail_mi then
        look[#look + 1] = {
            id = "detail",
            text = T(_("Detail: %1 ▾"), valueOf(detail_mi.sub_item_table) or ""),
            -- grayed in place while the model in use has a single setting
            enabled = not detail_mi.enabled_func or detail_mi.enabled_func() ~= false,
            callback = function() picker(titleOf(detail_mi), detail_mi.sub_item_table) end,
        }
    end
    rows[#rows + 1] = { id = "look", kind = "buttons", items = look }

    -- The provider and the model that draws, side by side; a tap opens the
    -- Settings row's picker, titled as Settings titles it
    local drawn = {}
    local provider_mi = menuItem("image_gen_provider")
    if provider_mi then
        -- the row's list as it is now: the reader's custom providers among
        -- its choices (B845), Another provider… last (B851)
        local text = ImageGenerator.providerOptionText(features, features.image_gen_provider, plugin)
        drawn[#drawn + 1] = { id = "provider", text = T(_("Provider: %1 ▾"), text), callback = function()
            picker(titleOf(provider_mi), ImageOptions.providerItems(plugin, rebuild, spec.one_picture))
        end }
    end
    local model_id = MODEL_ROW[drawing]
    local model_mi = model_id and menuItem(model_id)
    if drawing and ImageGenerator.openEndpoint(drawing, features) then
        -- an open provider draws (a custom one, B845; another of the
        -- reader's, B851): its model is a typed ID, or the server's own
        local custom_mi = menuItem("image_gen_model_custom")
        local value = ImageOptions.customModelLabel(features["image_gen_model_" .. drawing])
        drawn[#drawn + 1] = { id = "model", text = T(_("Model: %1 ▾"), value), callback = function()
            picker(titleOf(custom_mi, _("Other provider model")),
                ImageOptions.customModelItems(plugin, drawing, rebuild))
        end }
    elseif model_mi then
        local value = ImageGenerator.modelName(drawing, require("koassistant.request.model_lists")
            .resolveImageModel(drawing, features["image_gen_model_" .. drawing]))
        local title = titleOf(model_mi)
        drawn[#drawn + 1] = { id = "model", text = T(_("Model: %1 ▾"), value or ""), callback = function()
            local items
            if model_id == "image_gen_model_openrouter" then
                items = plugin:openRouterImageModelItems(rebuild)
            elseif model_id == "image_gen_model_replicate" then
                items = plugin:replicateImageModelItems(rebuild)
            else
                items = model_mi.sub_item_table
            end
            picker(title, items)
        end }
    end
    rows[#rows + 1] = { id = "drawn", kind = "buttons", items = drawn }
    for _idx, line in ipairs(spec.lines and spec.lines(features) or {}) do
        rows[#rows + 1] = { id = line.id, kind = "line", text = line.text, callback = line.callback }
    end
    return rows
end

--- Show the popup. spec = { title, passage (the selection, read for the entry
--- suggestions; the reader has just selected it, so it is not shown again),
--- writer (the Prompt button), note (the note), words (asked for in the
--- reader's own words), xray (the X-Ray whose entries
--- can be picked), book and ui (the picture's book, for its own style), spoiler
--- (rows'), state = { note, words, picked }, actions = { { text, callback, needs_words,
--- background_text }, ... } (each closes the popup first; one that needs words
--- asks for them while there are none, and the popup stays; background_text =
--- the words of a second button, which draws behind the page: the callback is
--- handed true then) }. plugin = the KOAssistant instance (its settings, the
--- quick-settings popup and the Style and OpenRouter pickers), or a stand-in
--- whose settings are one picture's (picture_actions.lua). Returns the shown
--- window.
function ImageOptions.show(plugin, spec)
    local UIManager = require("ui/uimanager")
    local Blitbuffer = require("ffi/blitbuffer")
    local ButtonTable = require("ui/widget/buttontable")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font = require("ui/font")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local MovableContainer = require("ui/widget/container/movablecontainer")
    local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
    local Size = require("ui/size")
    local TitleBar = require("ui/widget/titlebar")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local Screen = require("device").screen
    spec = spec or {}
    spec.state = spec.state or {}

    local Device = require("device")
    local current, first_frame_h, scrolled
    local function build()
        local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
        local dialog_w = math.floor(math.min(screen_w, screen_h) * 0.8)
        local content_w = dialog_w - 2 * Size.padding.large
        -- The window first: every widget in it repaints through it, so a row
        -- of the scrolled layout is cropped by the scroll
        local window = InputContainer:new{ dimen = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h } }
        local function rebuild()
            -- A picker's late callback (OpenRouter's catalog arrives after its
            -- fetch) never reopens a popup the reader closed or drew from
            if not (current and UIManager:isWidgetShown(current)) then return end
            scrolled = current._scroll and current._scroll:getScrolledOffset() or nil
            UIManager:close(current)
            build()
        end
        local rows = ImageOptions.rows(plugin, spec, rebuild)
        -- The rows at a width: the column's, or narrower beside a scrollbar
        local function body(width)
            local vgroup = VerticalGroup:new{ align = "left" }
            -- Rows of buttons in one table, in the creation form's smaller
            -- type; a gap starts another table below a space
            local pending = {}
            local function flush()
                if #pending == 0 then return end
                table.insert(vgroup, VerticalSpan:new{ width = Size.padding.default })
                table.insert(vgroup, ButtonTable:new{
                    width = width, buttons = pending, zero_sep = true, show_parent = window,
                })
                pending = {}
            end
            for _idx, row in ipairs(rows) do
                if row.kind == "buttons" and #row.items > 0 then
                    if row.gap then flush() end
                    local line = {}
                    for _j, it in ipairs(row.items) do
                        line[#line + 1] = { text = it.text, id = it.id, enabled = it.enabled ~= false,
                            callback = it.callback, font_size = 16, font_bold = false }
                    end
                    pending[#pending + 1] = line
                elseif row.kind == "line" then
                    -- a grey line that takes a tap, under the table above it
                    -- (the X-Ray form's lines, built by the same helper)
                    flush()
                    table.insert(vgroup, VerticalSpan:new{ width = Size.padding.small })
                    table.insert(vgroup, require("koassistant.ui.tap_line").new{
                        text = row.text, face = Font:getFace("cfont", 16), width = width,
                        on_tap = row.callback,
                    })
                end
            end
            flush()
            table.insert(vgroup, VerticalSpan:new{ width = Size.padding.default })
            return vgroup
        end
        local vgroup = body(content_w)

        -- The buttons that draw, at the foot
        local action_rows, line = {}, {}
        local actions
        for _idx, a in ipairs(spec.actions or {}) do
            local action = a
            local function draw(in_background)
                if action.needs_words and not spec.state.words then
                    for _j, row in ipairs(rows) do
                        if row.id == "words" then row.items[1].callback() end
                    end
                    return
                end
                UIManager:close(window)
                action.callback(in_background)
            end
            -- A picture can be made behind the page from its start (B930): the
            -- ONE Background button, before there is a window to send away. Its
            -- words are the longer ones: with half the row each, KOReader drew
            -- them smaller than the words beside them
            if action.background_text then
                local BackgroundTasks = require("koassistant.ui.background_tasks")
                local away = BackgroundTasks.button({
                    kind = "picture",
                    text = action.background_text,
                    on_background = function()
                        if BackgroundTasks.canStart(action.text) then draw(true) end
                    end,
                    anchor = function() return actions:getButtonById("background").dimen end,
                })
                away.width = math.floor(content_w * 0.6)
                line[#line + 1] = away
            end
            line[#line + 1] = { text = action.text, callback = function() draw() end }
            if #line == 2 then
                action_rows[#action_rows + 1] = line
                line = {}
            end
        end
        if #line > 0 then action_rows[#action_rows + 1] = line end
        actions = #action_rows > 0 and ButtonTable:new{
            width = content_w, buttons = action_rows, zero_sep = true, show_parent = window,
        } or nil

        local title_bar = TitleBar:new{
            width = dialog_w,
            align = "left",
            with_bottom_line = true,
            title = spec.title or _("Image settings"),
            title_shrink_font_to_fit = true,
            show_parent = window,
            close_callback = function() UIManager:close(window) end,
        }
        -- Taller than the screen (a small screen held sideways): the rows
        -- scroll, the title and the buttons that draw stay
        local fixed_h = title_bar:getSize().h + (actions and actions:getSize().h or 0) + 2 * Size.padding.default
        local max_body = math.floor(screen_h * 0.98) - fixed_h
        local body_h = vgroup:getSize().h
        local scroll
        if body_h > max_body then
            vgroup = body(dialog_w - ScrollableContainer:getScrollbarWidth() - 2 * Size.padding.large)
            body_h = vgroup:getSize().h
            scroll = ScrollableContainer:new{
                dimen = Geom:new{ w = dialog_w, h = max_body },
                show_parent = window,
                CenterContainer:new{ dimen = Geom:new{ w = dialog_w - ScrollableContainer:getScrollbarWidth(), h = body_h }, vgroup },
            }
        end
        local column = VerticalGroup:new{ align = "left", title_bar }
        if scroll then
            table.insert(column, scroll)
        else
            table.insert(column, CenterContainer:new{ dimen = Geom:new{ w = dialog_w, h = body_h }, vgroup })
        end
        if actions then
            table.insert(column, CenterContainer:new{ dimen = Geom:new{ w = dialog_w, h = actions:getSize().h }, actions })
            table.insert(column, VerticalSpan:new{ width = Size.padding.default })
        end
        local frame = FrameContainer:new{
            radius = Size.radius.window, padding = 0, margin = 0,
            background = Blitbuffer.COLOR_WHITE,
            column,
        }
        local movable = MovableContainer:new{ frame }
        -- The top stays where it opened while rows change (the scope popup's
        -- trick), and the bottom never leaves the screen when a row grows (the
        -- creation form's clamp)
        local frame_h = frame:getSize().h
        if not first_frame_h then first_frame_h = frame_h end
        local y_off = math.floor((frame_h - first_frame_h) / 2)
        local top = math.floor((screen_h - frame_h) / 2) + y_off
        local overflow = top + frame_h - screen_h
        if overflow > 0 then
            y_off = y_off - overflow
            top = top - overflow
        end
        if top < 0 then y_off = y_off - top end
        movable:setMovedOffset({ x = 0, y = y_off })

        window[1] = CenterContainer:new{ dimen = Geom:new{ w = screen_w, h = screen_h }, movable }
        window._frame = frame
        window._rows = rows
        if scroll then
            window._scroll = scroll
            window.cropping_widget = scroll
            if scrolled then scroll:setScrolledOffset(scrolled) end
        end
        window.ges_events = {
            TapClose = { GestureRange:new{ ges = "tap", range = Geom:new{ w = screen_w, h = screen_h } } },
        }
        -- Back closes it, as a ButtonDialog's does
        if Device:hasKeys() then
            window.key_events = { Close = { { Device.input.group.Back } } }
        end
        function window:onTapClose(_arg, ges_ev)
            if ges_ev.pos:notIntersectWith(frame.dimen) then UIManager:close(self) end
            return true
        end
        function window:onClose()
            UIManager:close(self)
            return true
        end
        function window:onCloseWidget()
            UIManager:setDirty(nil, function() return "ui", frame.dimen end)
        end
        function window:onShow()
            UIManager:setDirty(self, function() return "ui", frame.dimen end)
            return true
        end
        current = window
        UIManager:show(window)
    end
    build()
    sayLeftOut(spec.state.left_out or {})
    spec.state.left_out = nil
    return current
end

return ImageOptions
