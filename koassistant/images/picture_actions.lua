--[[--
What a reader does with a picture they have (B1082, B1084): change something in
it (Change picture…: a box for their words, picture_change.lua asks the model),
and draw its prompt again (Regenerate…: one window with what the picture was
made with, each of it theirs to change for this picture alone; Edit prompt…
leads into that window with the text they wrote). One copy for every place a
picture can be held or looked at.

Nothing picked here is a setting. The one thing stored is a model's ID typed for
changes at a server whose image model is a typed ID (PictureChange.modelKey).

An item is the gallery's: { name (the picture's file name), entry (its record,
nil without one) }, or, to be changed, a part of a page of the book: { name (its
place there), record (pictures.lua's), entry (what is known of it) }
(PictureMenu.change). ctx = { plugin, ui (the reader's while the picture's book is
the open one), on_start (a run begins: the window that led here goes),
on_changed(name) (the reader has seen the new picture and closed the view, on
the picture of that name) }.

@module koassistant.images.picture_actions
]]

local UIManager = require("ui/uimanager")
local ImageGenerator = require("koassistant.images.image_generator")
local PictureChange = require("koassistant.images.picture_change")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local PictureActions = {}

-- What was last asked for of a picture, while the app runs: its box opens with
-- it again after a Cancel, a refusal or a failure. Gone once the changed
-- picture is there
local kept = {}

local function notice(text)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text })
end

-- Whether the screen is held sideways. KOReader's keyboard takes more than half
-- of a small one's height there, and it does not make a box lower to stand above
-- it: a box of ours is wider then and its field shorter, so that its buttons
-- stay in reach
local function sideways()
    local Screen = require("device").screen
    return Screen:getWidth() > Screen:getHeight()
end

local function ready(plugin)
    if plugin and plugin.settings then return true end
    notice(_("Image generation is not available here."))
    return false
end

-- The settings as they are now, and the chat provider
local function settingsNow(plugin)
    local features = plugin.settings:readSetting("features") or {}
    return features, require("koassistant.core.config_helper").mainProvider(features)
end

-- A run from here on: the window that led here goes, the connection comes, the
-- settings are read once more
local function start(ctx, run)
    if ctx.on_start then ctx.on_start() end
    require("ui/network/manager"):runWhenConnected(function()
        local plugin = ctx.plugin
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        run(plugin.configuration, plugin.settings)
    end)
end

--- Whether a picture's record has a prompt that can be drawn again. Pure.
function PictureActions.hasPrompt(entry)
    return type(entry) == "table" and type(entry.prompt) == "string" and entry.prompt:find("%S") ~= nil
end

--- Whether a picture is another one changed (its record says what was asked
--- for). Pure.
function PictureActions.isChanged(entry)
    return type(entry) == "table" and type(entry.changes) == "table" and #entry.changes > 0
end

-- The picture a changed one was made from, as the gallery's items are, while
-- its file is there
local function pictureBefore(entry)
    local name = type(entry.from) == "string" and entry.from
    local path = name and ImageGenerator.getImagesDir() .. "/" .. name
    if not path or require("libs/libkoreader-lfs").attributes(path, "mode") ~= "file" then return nil end
    local record = ImageGenerator.readIndex()[name]
    return { name = name, path = path, entry = type(record) == "table" and record or nil }
end

--- Whether Regenerate… has something to do for a picture: it has a prompt, or
--- the picture it was changed from is still there.
function PictureActions.canRegenerate(entry)
    return PictureActions.hasPrompt(entry) or PictureActions.isChanged(entry) and pictureBefore(entry) ~= nil
end

-- ---------------------------------------------------------------------------
-- Changing it
-- ---------------------------------------------------------------------------

-- Detail's choices, in the words of its Settings row
local function detailOptions()
    local item = require("koassistant.ui.settings_schema"):getItemById("image_gen_detail")
    return item and item.options or {}
end

--- Change picture…: the box. What should be different, in the reader's words;
--- over its buttons who makes the change (at first who drew the picture, with
--- the same model where that one can), each a list that hangs from its button
--- and comes back here. opts = { again = a changed picture's item (the change
--- it came from is made once more, from the picture before it: `item` is that
--- one), state (the box as it was) }.
function PictureActions.change(item, ctx, opts)
    opts = opts or {}
    local plugin = ctx.plugin
    if not ready(plugin) then return end
    local again_of = opts.again
    -- whose record says who makes the change
    local like = again_of and again_of.entry or item.entry or {}
    local key = again_of and again_of.name .. "\n" .. item.name or item.name
    local state = opts.state or kept[key]
    if not state then
        local features, main_provider = settingsNow(plugin)
        local provider, model = PictureChange.start(like, features, main_provider, plugin.settings)
        if not provider then
            -- nobody can draw at all: who does is asked first, as for a new
            -- picture (its answer is the Provider setting)
            if opts.asked then
                notice(_("Image generation is not available here."))
                return
            end
            ImageGenerator.providerFirst(plugin, function()
                PictureActions.change(item, ctx, { again = again_of, asked = true })
            end)
            return
        end
        state = {
            words = again_of and like.changes[#like.changes] or "",
            provider = provider, model = model or nil,
            detail = type(like.detail) == "string" and like.detail or nil,
        }
    end

    local dialog
    local show
    -- The box built again, with what is typed in it by now
    local function rebuild()
        state.words = dialog:getInputText() or ""
        UIManager:close(dialog)
        show()
    end
    local function providerRows(features, main_provider)
        local rows, shown = {}, {}
        local function row(provider)
            shown[provider] = true
            return {
                text = ImageGenerator.providerName(provider, plugin, features),
                checked_func = function() return state.provider == provider end,
                callback = function()
                    if state.provider == provider then return end
                    state.provider, state.model = provider, PictureChange.modelFor(provider, features, like) or nil
                end,
            }
        end
        for _idx, p in ipairs(PictureChange.providers(features, main_provider, plugin.settings)) do
            rows[#rows + 1] = row(p)
        end
        if not shown[state.provider] then rows[#rows + 1] = row(state.provider) end
        -- the reader's own servers and their other providers: asked at their
        -- pick alone, as for a new picture
        local others = {}
        for _idx, list in ipairs({ ImageGenerator.providerOptions(features),
                ImageGenerator.otherProviders(features, plugin.settings, plugin) }) do
            for _i, o in ipairs(list) do
                if ImageGenerator.openEndpoint(o.value, features) and not shown[o.value] then
                    others[#others + 1] = row(o.value)
                end
            end
        end
        if #others > 0 then
            rows[#rows + 1] = { text = _("Another provider…"), replace_items = function() return others end }
        end
        return rows
    end
    local function modelRows(features, who)
        local provider = state.provider
        local models, typed = PictureChange.choices(provider, features, like)
        local rows = {}
        for _idx, model in ipairs(models) do
            rows[#rows + 1] = {
                text = ImageGenerator.modelName(provider, model),
                checked_func = function() return state.model == model end,
                callback = function() state.model = model end,
            }
        end
        if typed then
            rows[#rows + 1] = {
                text = _("Server default"),
                checked_func = function() return state.model == nil end,
                callback = function() state.model = nil end,
            }
            rows[#rows + 1] = {
                text = _("Enter a model ID…"),
                opens_dialog = true,
                callback = function()
                    require("koassistant.images.image_options").askModelId(plugin, provider, function(id)
                        if id then state.model = id end
                        rebuild()
                    end, T(_("The ID of a model that changes a picture, as %1 names it."), who),
                        PictureChange.modelKey(provider))
                end,
            }
        end
        return rows
    end

    show = function()
        local features, main_provider = settingsNow(plugin)
        local who = ImageGenerator.providerName(state.provider, plugin, features)
        local function dial(id, text, title, rows)
            return {
                id = id, text = text, opens_menu = true, font_size = 16, font_bold = false,
                callback = function()
                    plugin:showQuickSettingsPopup(title, rows(), true, rebuild, function()
                        return dialog.button_table:getButtonById(id).dimen
                    end)
                end,
            }
        end
        local buttons = { {
            dial("provider", T(_("Provider: %1 ▾"), who), _("Provider"), function()
                return providerRows(features, main_provider)
            end),
            dial("model", T(_("Model: %1 ▾"), ImageGenerator.modelName(state.provider, state.model) or _("Server default")),
                _("Model"), function() return modelRows(features, who) end),
        }, { {
            id = "close",
            text = _("Cancel"),
            callback = function()
                state.words = dialog:getInputText() or ""
                kept[key] = state
                UIManager:close(dialog)
            end,
        } } }
        if PictureChange.takesDetail(state.provider, state.model, features, like) then
            local value = state.detail or select(2, ImageGenerator.shapeAndDetail(features))
            local rows, label = {}, value
            for _idx, o in ipairs(detailOptions()) do
                if o.value == value then label = o.text end
                rows[#rows + 1] = {
                    text = o.text,
                    checked_func = function() return o.value == value end,
                    callback = function() state.detail = o.value end,
                }
            end
            table.insert(buttons[2], dial("detail", T(_("Detail: %1 ▾"), label), _("Detail"), function() return rows end))
        end
        table.insert(buttons[2], {
            id = "change",
            text = _("Change"),
            is_enter_default = true,
            callback = function()
                local words = (dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                if words == "" then
                    -- (a toast: any other window would open under the keyboard)
                    UIManager:show(require("koassistant.ui.notice"):new{ text = _("Say first what should be different.") })
                    return
                end
                state.words = words
                kept[key] = state
                UIManager:close(dialog)
                start(ctx, function(configuration, settings)
                    PictureChange.run({
                        name = item.name, entry = item.entry, record = item.record, words = words,
                        provider = state.provider, model = state.model, detail = state.detail,
                        plugin = plugin, ui = ctx.ui,
                        on_saved = function() kept[key] = nil end,
                        on_viewer_close = ctx.on_changed,
                        back = function() PictureActions.change(item, ctx, { again = again_of, state = state }) end,
                    }, configuration, settings)
                end)
            end,
        })
        local said
        if again_of then
            said = _("The picture before this one is changed once more, with these words or your own. The picture you have is kept.")
        elseif item.record then
            said = _("Say what should be different. The rest stays as it is. You find the new picture under Generated Images; the book is not changed.")
        else
            said = _("Say what should be different. The rest stays as it is, and the picture you have is kept.")
        end
        local Screen, wide = require("device").screen, sideways()
        if PictureChange.can(state.provider, state.model, PictureChange.featuresFor(state.model, features, like)) ~= true then
            -- (no room for both sideways: the one that warns)
            said = (wide and "" or said .. "\n\n")
                .. _("⚠ It is not known whether this model can change a picture. It may draw a new one instead.")
        end
        dialog = require("ui/widget/inputdialog"):new{
            title = _("Change the picture"),
            description = said,
            width = wide and math.floor(Screen:getWidth() * 0.8) or nil,
            input = state.words,
            input_hint = _("For example: without the beard, at night, as a pencil sketch"),
            allow_newline = true,
            -- (sideways, as many lines as the keyboard leaves room for)
            text_height = not wide and Screen:scaleBySize(96) or nil,
            use_available_height = wide or nil,
            buttons = require("koassistant.ui.window_buttons").overKeyboard(buttons, function() return dialog end),
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
    show()
end

-- ---------------------------------------------------------------------------
-- Drawing its prompt again
-- ---------------------------------------------------------------------------

-- The plugin as the window's buttons see it. They are the settings' own rows,
-- which read and write what `settings` holds: here a copy, so what is picked is
-- this picture's alone. A key typed and a provider added on the way are the
-- reader's for good: those two go to the plugin itself, and are read back.
local function standIn(plugin, features)
    local settings = { data = setmetatable({ features = features }, { __index = plugin.settings.data }) }
    function settings:readSetting(name)
        local own = rawget(self.data, name)
        if own ~= nil then return own end
        return plugin.settings:readSetting(name)
    end
    function settings:saveSetting(name, value)
        self.data[name] = value
        return self
    end
    function settings:flush() return self end
    local out = { settings = settings }
    function out:updateConfigFromSettings() end
    local function readBack(after)
        return function(...)
            local own = settings:readSetting("features")
            for name, value in pairs((settingsNow(plugin))) do
                if not tostring(name):find("^image_gen_") then own[name] = value end
            end
            if after then after(...) end
        end
    end
    function out:showApiKeyDialog(provider, name, optional, on_change, append, on_cancel, quiet)
        plugin:showApiKeyDialog(provider, name, optional, readBack(on_change), append, on_cancel, quiet)
    end
    function out:showAddCustomProviderDialog(preset, on_change, on_cancel)
        plugin:showAddCustomProviderDialog(preset, readBack(on_change), on_cancel)
    end
    return setmetatable(out, { __index = plugin })
end

-- The settings as the window opens with them: how the picture was made, where
-- its record says so (who drew it and with what, the Shape, the Detail, the
-- Style and the Layout), else the reader's settings. nil when nobody can draw
local function startsAt(plugin, entry)
    local own = {}
    local features, main_provider = settingsNow(plugin)
    for name, value in pairs(features) do own[name] = value end
    local provider = ImageGenerator.madeBy(entry, features, plugin.settings)
    if provider and not PictureActions.isChanged(entry) then
        own["image_gen_model_" .. provider] = type(entry.model) == "string" and entry.model ~= "" and entry.model or false
        if type(entry.caps) == "table" then own.image_gen_openrouter_caps = entry.caps end
    end
    provider = provider or ImageGenerator.effectiveProvider(features, main_provider, plugin.settings)
    if not provider then return nil end
    own.image_gen_provider = provider
    if type(entry.shape) == "string" then own.image_gen_shape = entry.shape end
    if type(entry.detail) == "string" then own.image_gen_detail = entry.detail end
    local look = require("koassistant.images.prompt_writer").lookValues(ImageGenerator.recordedStyle(entry))
    own.image_gen_style, own.image_gen_layout = look.style, look.layout
    if look.custom then own.image_gen_style_custom = look.custom end
    return own
end

-- The prompt in an editor. An emptied one is no edit
local function editBox(prompt, on_ok)
    local Screen, wide = require("device").screen, sideways()
    local dialog
    dialog = require("ui/widget/inputdialog"):new{
        title = _("Edit prompt"),
        description = _("The new picture is drawn from this text, and the text is saved with it. The picture you have is kept."),
        input = prompt or "",
        allow_newline = true,
        -- upright, the field has the room the keyboard leaves
        use_available_height = not wide or nil,
        width = wide and math.floor(Screen:getWidth() * 0.8) or nil,
        text_height = wide and Screen:scaleBySize(78) or nil,
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = _("OK"),
                callback = function()
                    local text = dialog:getInputText()
                    UIManager:close(dialog)
                    if type(text) == "string" and text:find("%S") then on_ok(text) end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- What becomes of the prompt in the Regenerate window (B1084). w = { style
--- (the style line the window opened with), written (AI wrote the prompt),
--- picked, picked_for (the reader's pick on the Prompt button, and the style it
--- was made for) }. "as_is": it goes as it stands. With another Style or Layout
--- than the picture's: "ai", the prompt writer changes the look of a prompt AI
--- wrote (the look is woven into it, and a style's sentence in front of it was
--- drawn by none of three models, 2026-12-25), "swap", a plain prompt's own
--- style sentence is the new one's; each until the reader picks otherwise for
--- that style. Second value: whether the style is another one. Pure.
function PictureActions.promptWay(w, features)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local style = PromptWriter.styleText(features)
    if style == w.style then return "as_is", false end
    if w.picked and w.picked_for == style then return w.picked, true end
    if not w.written then return "swap", true end
    -- (None names no look to rewrite it for)
    if style ~= "" and PromptWriter.writerOn(features) then return "ai", true end
    return "as_is", true
end

-- The window. w = { window (the stand-in), prompt, edited, style, written,
-- picked, picked_for }: it opens again as it was where a run comes back to it
local function showWindow(item, ctx, w)
    local plugin, entry = ctx.plugin, item.entry
    local PromptWriter = require("koassistant.images.prompt_writer")
    local window = w.window
    local function again() showWindow(item, ctx, w) end

    -- The Prompt button: what becomes of the prompt, in view and the reader's
    -- to change
    local function promptDial(features, rebuild, picker)
        local way, restyled = PictureActions.promptWay(w, features)
        local style = PromptWriter.styleText(features)
        local text
        if way == "ai" then
            text = w.edited and _("Your edit, rewritten by AI") or _("Rewritten by AI")
        elseif way == "swap" then
            text = w.edited and _("Your edit, with the new style") or _("With the new style")
        else
            text = w.edited and _("Your edit") or _("As it is")
        end
        local function choice(id, words)
            return {
                text = words,
                checked_func = function() return way == id end,
                callback = function() w.picked, w.picked_for = id, style end,
            }
        end
        return {
            id = "prompt",
            text = T(_("Prompt: %1 ▾"), text),
            callback = function()
                local rows = { choice("as_is", w.edited and _("Your edit, as it is") or _("As it is")) }
                if restyled and not w.written then
                    rows[#rows + 1] = choice("swap", _("With the new style"))
                elseif restyled and style ~= "" then
                    local _provider, model = PromptWriter.target(features,
                        require("koassistant.core.config_helper").mainProvider(features))
                    model = model or (plugin.getCurrentModel and plugin:getCurrentModel())
                    rows[#rows + 1] = choice("ai", model and T(_("Rewritten by AI (%1)"), model) or _("Rewritten by AI"))
                end
                rows[#rows + 1] = {
                    text = _("Edit it…"),
                    opens_dialog = true,
                    callback = function()
                        editBox(w.prompt, function(edit)
                            w.prompt, w.edited = edit, edit ~= entry.prompt
                            rebuild()
                        end)
                    end,
                }
                if w.edited then
                    rows[#rows + 1] = {
                        text = _("The prompt as it was"),
                        callback = function() w.prompt, w.edited = entry.prompt, false end,
                    }
                end
                picker(_("Prompt"), rows)
            end,
        }
    end

    -- What a reader would not expect of the picture they will get
    local function lines(features)
        local out = {}
        local way, restyled = PictureActions.promptWay(w, features)
        if restyled and way == "as_is" then
            local why
            if not w.written then
                why = _("The prompt goes without the style you picked. Tap Prompt to send it with the new style.")
            elseif PromptWriter.styleText(features) == "" then
                why = _("This prompt says how the picture is drawn, and None takes nothing out of it. Tap Prompt to edit it yourself.")
            else
                why = _("This prompt says how the picture is drawn, so the picture keeps its old style. Tap Prompt to have AI rewrite it for the new one.")
            end
            out[1] = { id = "old_style", text = _("⚠ The new style is not in the prompt. Tap for more."),
                callback = function() notice(why) end }
        end
        if PictureActions.isChanged(entry) then
            out[#out + 1] = { id = "without_changes", text = _("⚠ Your changes are not drawn again. Tap for more."),
                callback = function()
                    notice(_("This picture was changed after it was drawn. This window draws the first picture's prompt again, without those changes. To go on from the picture you have, use Change picture…"))
                end }
        end
        return out
    end

    local function draw(in_background, key_asked)
        local features = window.settings:readSetting("features")
        local provider = features.image_gen_provider
        local who, why = ImageGenerator.effectiveProvider(features, provider, window.settings)
        if not who then
            if why == "no_key" and not key_asked and plugin.showApiKeyDialog then
                window:showApiKeyDialog(provider, ImageGenerator.providerName(provider, plugin, features), false,
                    function() draw(in_background, true) end, nil, again)
                return
            end
            again()
            if why ~= "no_key" then
                notice(T(_("%1 can't be asked for pictures."), ImageGenerator.providerName(provider, plugin, features)))
            end
            return
        end
        local way = PictureActions.promptWay(w, features)
        start(ctx, function(configuration, settings)
            ImageGenerator.regenerate({
                name = item.name, entry = entry, prompt = w.prompt, edited = w.edited or nil,
                restyle = way ~= "as_is" and way or nil,
                features = features, start_away = in_background or nil, back = again,
                plugin = plugin, ui = ctx.ui, on_viewer_close = ctx.on_changed,
            }, configuration, settings)
        end)
    end

    require("koassistant.images.image_options").show(window, {
        title = _("Regenerate this picture"),
        one_picture = true,
        prompt_dial = promptDial,
        lines = lines,
        actions = { { text = _("Regenerate"), background_text = _("Regenerate in background"), callback = draw } },
    })
end

-- The window over a picture, at how it was made, for its prompt or the
-- reader's edit of it
local function openWindow(item, ctx, edit, asked)
    local plugin, entry = ctx.plugin, item.entry
    local own = startsAt(plugin, entry)
    if not own then
        if not asked then
            ImageGenerator.providerFirst(plugin, function() openWindow(item, ctx, edit, true) end)
        end
        return
    end
    showWindow(item, ctx, {
        window = standIn(plugin, own),
        prompt = edit or entry.prompt, edited = edit ~= nil and edit ~= entry.prompt,
        style = (require("koassistant.images.prompt_writer").styleText(own)),
        written = ImageGenerator.promptWritten(entry),
    })
end

--- Regenerate…: the window that draws a picture's prompt again. A picture that
--- was changed is made the same way again: the box, with the words it came
--- from, over the picture before it, while that one is there.
function PictureActions.regenerate(item, ctx)
    if not ready(ctx.plugin) then return end
    if PictureActions.isChanged(item.entry) then
        local before = pictureBefore(item.entry)
        if before then
            PictureActions.change(before, ctx, { again = item })
            return
        end
    end
    if PictureActions.hasPrompt(item.entry) then openWindow(item, ctx) end
end

--- Edit prompt…: the prompt in an editor; its OK opens the window with the
--- reader's text in it.
function PictureActions.editPrompt(item, ctx)
    if not (ready(ctx.plugin) and PictureActions.hasPrompt(item.entry)) then return end
    editBox(item.entry.prompt, function(edit) openWindow(item, ctx, edit) end)
end

return PictureActions
