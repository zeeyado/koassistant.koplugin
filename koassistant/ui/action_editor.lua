--[[
The editor of an action (B571): three screens on one base.

    wizard    a new action in three steps (name and context, prompt, settings),
              and the same steps for an action of the reader's own (Full Editor)
    quick     Quick Edit: the settings of an own action on one screen
    builtin   the settings of a built-in action

    ActionEditor.open(manager, "quick", action)

What an action's settings ARE, how they are read out of it and stored, is
koassistant/prompts/action_fields.lua. Here is what they look like: one
settings screen (showSettings), one picker per setting, one Save. What the
three screens still say or offer differently stands in screenOf, in one place.

An editor works on a state of its own: nothing of the action, of its stored
record or of a built-in's stored edits changes before Save. A picker lies on
the settings screen, or takes its place (the behavior, the domain); every way
out of it leads back there. Action Details takes its words for an action's
values from here too (modelText and the others).
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local ActionFields = require("koassistant.prompts.action_fields")
local Actions = require("koassistant.prompts.actions")
local Constants = require("koassistant.core.constants")
local DomainLoader = require("koassistant.prompts.domain_loader")
local ModelConstraints = require("koassistant.request.model_constraints")
local SystemPrompts = require("koassistant.prompts.system_prompts")

local ActionEditor = {}
ActionEditor.__index = ActionEditor

-- ============================================================
-- An action's values in words
-- ============================================================
-- Each takes a state or an action: the fields have the same names. `features`
-- = the settings' own.

--- The name of a context, one of two or three places included.
function ActionEditor.contextName(context)
    if context == "highlight" then
        return _("Highlight")
    elseif context == "book" then
        return _("Book")
    elseif context == "library" then
        return _("Library")
    elseif context == "general" then
        return _("General")
    elseif context == "both" then
        return _("Highlight & Book")
    elseif context == "highlight+general" then
        return _("Highlight & General")
    elseif context == "book+general" then
        return _("Book & General")
    elseif context == "both+general" then
        return _("Highlight, Book & General")
    end
    return context
end

--- Whether an action can take the book's text, so that a switch for it makes
--- sense: with a highlight there is an open book; an action of the book
--- context runs from the file browser too, unless what it reads needs the
--- book open; a library or a general chat has none.
--- @param is_new boolean the reader may still write a placeholder for the text
function ActionEditor.canReadBookText(action, is_new)
    if Constants.contextIncludes(action.context, "highlight") then return true end
    if Constants.contextIncludes(action.context, "book") then
        return is_new == true or Actions.requiresOpenBook(action)
    end
    return false
end

function ActionEditor.temperatureText(action)
    local temperature = ActionFields.temperature(action)
    return temperature and string.format("%.1f", temperature) or _("Global")
end

function ActionEditor.behaviorText(action, features)
    if action.behavior_override and action.behavior_override ~= "" then return _("Custom") end
    if action.behavior_variant == "none" then return _("None") end
    if not action.behavior_variant then return _("Global") end
    local behavior = SystemPrompts.getBehaviorById(action.behavior_variant, features.custom_behaviors)
    return behavior and behavior.name or action.behavior_variant
end

function ActionEditor.domainText(action, features)
    if action.skip_domain then return _("None") end
    if not action.domain then return _("Global") end
    local domain = DomainLoader.getDomainById(action.domain, features.custom_domains or {})
    return domain and (domain.display_name or domain.name) or action.domain
end

function ActionEditor.webText(action)
    if action.enable_web_search == true then return _("Always") end
    if action.enable_web_search == false then return _("Never") end
    return _("Global")
end

function ActionEditor.backgroundText(action)
    if action.skip_background == true then return _("Never") end
    if action.skip_background == false then return _("Always") end
    return _("Follow domain")
end

function ActionEditor.tierText(action)
    if not action.model_tier then return _("None") end
    local labels = {
        fastest = _("Fastest"),
        ultrafast = _("Ultrafast"),
        fast = _("Fast"),
        standard = _("Standard"),
        flagship = _("Flagship"),
        frontier = _("Frontier"),
    }
    -- (a value the picker does not offer, from custom_actions.lua, is live
    -- too: shown as it is written)
    local label = labels[action.model_tier] or action.model_tier
    -- A model of the action's own always beats the tier: say so, instead of
    -- two rows that both look live
    if action.model then return T(_("%1 (unused: model set)"), label) end
    return label
end

-- The action's tier inside the provider it pins, as the request resolves it
-- (buildUnifiedRequestConfig): what "Provider default" would run
local function tierModel(action, features)
    local tier = action.model_tier
    if not action.provider or not tier or tier == "none" or features.use_action_tiers == false then
        return nil
    end
    return require("koassistant.request.model_lists").resolveTierModel(action.provider, tier)
end

--- The model: the action's own; the tier's inside its own provider ("Auto: …");
--- "Provider default"; a live tier with no provider of its own ("Global
--- (tier: Fast)"); or "Global". Never bare "Global" for an action the tier
--- moves to another model (B915).
function ActionEditor.modelText(action, features)
    if action.model then return action.model end
    if action.provider then
        local by_tier = tierModel(action, features)
        return by_tier and T(_("Auto: %1"), by_tier) or _("Provider default")
    end
    local tier = action.model_tier
    if tier and tier ~= "none" and features.use_action_tiers ~= false then
        return T(_("Global (tier: %1)"), ActionEditor.tierText(action))
    end
    return _("Global")
end

-- The providers' short names in the Reasoning row, in its order
local REASONING_SHORT = {
    { "anthropic", "A" }, { "openai", "O" }, { "gemini", "G" },
    { "zai", "Z" }, { "deepseek", "DS" }, { "sambanova", "SN" },
    { "openrouter", "OR" }, { "groq", "GQ" }, { "requesty", "RQ" },
    { "together", "TG" }, { "fireworks", "FW" },
    { "opencode", "OC" }, { "opencode_go", "OG" },
    { "a2agent", "A2" }, { "nanogpt", "NG" },
    { "xai", "X" }, { "perplexity", "PX" },
}

--- The action's reasoning, the fields from before reasoning_config included.
function ActionEditor.reasoningText(action)
    local config = action.reasoning_config
    if config == "off" then
        return _("Force OFF")
    elseif type(config) == "table" then
        local parts = {}
        for _idx, p in ipairs(REASONING_SHORT) do
            local value, short = config[p[1]], p[2]
            if value == false then
                parts[#parts + 1] = short .. ":OFF"
            elseif value == true then
                parts[#parts + 1] = short .. ":ON"
            elseif type(value) == "table" then
                for _j, key in ipairs({ "effort", "level", "budget" }) do
                    local v = value[key]
                    if v then
                        parts[#parts + 1] = short .. ":"
                            .. (type(v) == "number" and string.format("%d", v) or v:sub(1, 1):upper())
                    end
                end
            end
        end
        -- The table's own default is what every provider it does not name gets
        -- (ModelConstraints.parseActionReasoning). With no provider named it
        -- IS the action's reasoning, so it reads as the plain choice does,
        -- never "Configured" (B915)
        local default_text
        if config.default == "off" or config.default == false then
            default_text = "OFF"
        elseif config.default == "on" or config.default == true then
            default_text = "ON"
        end
        if #parts == 0 then
            if default_text == "OFF" then return _("Force OFF") end
            if default_text == "ON" then return _("Force ON") end
            return _("Configured")
        end
        if default_text then parts[#parts + 1] = "others:" .. default_text end
        return table.concat(parts, ", ")
    end
    if action.extended_thinking == "on" then
        return T(_("On (%1 tokens)"),
            action.thinking_budget or ModelConstraints.reasoning_defaults.anthropic.budget)
    elseif action.extended_thinking == "off" then
        return _("Force OFF")
    end
    return _("Global")
end

-- Which view an answer opens in
local function viewOf(action)
    if action.translate_view then return "translate" end
    if action.dictionary_view then return "dictionary" end
    if action.compact_view then return "compact" end
    return "standard"
end

-- ============================================================
-- What the three screens say or offer differently
-- ============================================================

--- @return table (built at each opening: its words are in the app's language)
---   title, info         above the rows
---   name_row            the action's name as a row of its own
---   foot                the last row
---   outside             where a tap outside leads (nil = it closes the screen)
---   reads_text          whether the box for the book's text shows
---   library             whether the boxes for the library show
---   notices             a word when a box is ticked that sends text or the notebook
---   own_servers         the reader's own servers among the providers, by name
---   temperature         the dial's help; nil = a list of five
---   behavior            the words of the behavior list and of its text box
---   typed_model         the words of the box for a model's id
local function screenOf(name)
    if name == "quick" then
        return {
            title = function() return _("Edit Custom Action") end,
            info = function(ed)
                return T(_([[Quick edit: %1

For name, context, or prompt text changes, use Full Editor.]]), ed.state.text)
            end,
            name_row = true,
            foot = function(ed)
                return {
                    { text = _("Cancel"), callback = function() ed:_closeSettings() end },
                    { text = _("Full Editor"), callback = function()
                        ed:_closeSettings()
                        ActionEditor.open(ed.manager, "wizard", ed.action, ed)
                    end },
                    { text = _("Save"), callback = function()
                        ed:save()
                        ed.manager:refreshMenu()
                    end },
                }
            end,
            reads_text = function(ed) return ActionEditor.canReadBookText(ed.state) end,
            library = function() return true end,
            notices = true,
            own_servers = true,
            behavior = {
                title = _("Select AI Behavior"),
                none_first = true,
                typed = _("Custom behavior..."),
                box = { title = _("Custom AI Behavior"), input_hint = _("Enter custom behavior instructions..."),
                    input_type = "text", newlines = true, close_id = true },
            },
            typed_model = { input_hint = _("Enter model name"), close_id = true, to_list = true },
        }
    end
    local out = {
        behavior = {
            title = _("AI Behavior"),
            typed = _("Custom..."),
            box = { title = _("Custom Behavior"), input_hint = _("Describe how the AI should behave"),
                fullscreen = true, newlines = true },
        },
        typed_model = { input_hint = _("Enter model ID"), described = true },
    }
    if name == "wizard" then
        out.title = function(ed) return ed.action and _("Edit Action - Settings") or _("Step 3/3: Settings") end
        out.foot = function(ed)
            return {
                { text = _("← Back"), callback = function()
                    ed:_closeSettings()
                    ed:showPrompt()
                end },
                { text = ed.action and _("Save") or _("Create"), callback = function()
                    ed:save()
                    ed:_toList()
                end },
            }
        end
        out.outside = function(ed) ed:_toList() end
        out.reads_text = function(ed) return ActionEditor.canReadBookText(ed.state, true) end
        out.library = function() return true end
        out.temperature = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused, deterministic\nHigher = creative, varied")
    else
        out.title = function(ed) return T(_("Edit Built-in: %1"), ed.action.text) end
        out.foot = function(ed)
            return {
                { text = _("Cancel"), callback = function() ed:_closeSettings() end },
                { text = _("Help"), callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _([[These settings override the defaults for this built-in action.

Set to "Global" to use the default setting.

Tip: To edit the action prompt, use 'Duplicate' to create a custom copy.]]),
                    })
                end },
                { text = _("Save"), callback = function()
                    ed:save()
                    ed.manager:refreshMenu()
                end },
            }
        end
        out.reads_text = function(ed) return ActionEditor.canReadBookText(ed.action) end
        -- (only for a built-in that takes the library as it ships)
        out.library = function(ed) return ed.shipped.use_library == true end
        out.notices = true
        out.temperature = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused\nHigher = creative")
    end
    return out
end

-- ============================================================
-- Opening, saving, the way out
-- ============================================================

--- Opens an editor.
--- @param manager table the PromptsManager it belongs to
--- @param name string "wizard" | "quick" | "builtin"
--- @param action table|nil the action as the service holds it; nil = a new one (wizard)
--- @param from table|nil the editor whose changes go along (Quick Edit's Full Editor)
function ActionEditor.open(manager, name, action, from)
    local self = setmetatable({
        manager = manager,
        plugin = manager.plugin,
        action = action,
        words = screenOf(name),
    }, ActionEditor)
    if from then
        self.state, self.loaded = from.state, from.loaded
    elseif action then
        -- (what the reader changes, and what it opened with: a Save writes the difference)
        self.state, self.loaded = ActionFields.read(action), ActionFields.read(action)
    else
        self.state = { text = "", prompt = "", include_book_context = true }
    end
    if name == "wizard" then
        local service = self.plugin.action_service
        self.places = {
            highlight_menu = action ~= nil and service:isInHighlightMenu(action.id),
            dictionary_popup = action ~= nil and service:isInDictionaryPopup(action.id),
        }
        self:showName()
        return self
    end
    if name == "builtin" then self.shipped = Actions.getById(action.id) or {} end
    self:showSettings()
    return self
end

function ActionEditor:_features()
    return self.plugin.settings:readSetting("features") or {}
end

function ActionEditor:_closeSettings()
    local window = self.window
    self.window = nil
    if window then UIManager:close(window) end
end

-- Out of the steps, to the list of actions: drawn anew in the place of the one
-- that may still be open below
function ActionEditor:_toList()
    local manager = self.manager
    if manager.prompts_menu then
        UIManager:close(manager.prompts_menu)
        manager.prompts_menu = nil
    end
    manager:show()
end

-- The two boxes of the first step: puts the action into these menus, or takes
-- it out. Returns whether it came into the highlight menu.
function ActionEditor:_savePlaces(id)
    if not self.places or not Constants.contextIncludes(self.state.context, "highlight") then return false end
    local service, added = self.plugin.action_service, false
    if self.places.highlight_menu ~= service:isInHighlightMenu(id) then
        added = service:toggleHighlightMenuAction(id)
    end
    if self.places.dictionary_popup ~= service:isInDictionaryPopup(id) then
        service:toggleDictionaryPopupAction(id)
    end
    return added
end

--- Closes the settings screen, stores what the reader changed and says so.
function ActionEditor:save()
    local service, action, state = self.plugin.action_service, self.action, self.state
    self:_closeSettings()
    local text
    if self.shipped then
        local edits = ActionFields.edits(state, self.shipped, service:getBuiltinEdits(action))
        service:setBuiltinEdits(action, edits)
        text = edits and _("Settings saved") or _("Settings reset to default")
    else
        local id
        if action then
            -- The stored record with what the reader changed in this editor
            -- written over it (B575), found by the action's id, never by its
            -- place in the list or its name (B576)
            local stored = service:getUserAction(action.id)
            if stored and service:updateUserAction(action.id, ActionFields.merge(stored, state, self.loaded)) then
                id = action.id
                text = _("Action updated successfully")
            else
                text = _("This action no longer exists, so nothing was saved.")
            end
        else
            id = service:addUserAction(ActionFields.merge(nil, state))
            text = _("Action added successfully")
        end
        if id and self:_savePlaces(id) then
            text = text .. "\n" .. _("Added to the highlight menu (shows the next time it opens).")
        end
    end
    UIManager:show(InfoMessage:new{ text = text })
end

-- ============================================================
-- The windows, each kind built once
-- ============================================================

--- A list to pick from.
---   title, info     above the rows
---   rows            each { text =, run = }, or several of them for one line;
---                   `on` = true or false marks it as picked or not, `hold` =
---                   its long press, `stays` = a tap leaves the list open
---   back            where Cancel and a tap outside lead; nil = the screen
---                   below is still there
---   cancel          false = no Cancel row
function ActionEditor:_pick(spec)
    local dialog
    local function button(row)
        local mark = row.on == true and "● " or row.on == false and "○ " or ""
        return {
            text = mark .. row.text,
            callback = function()
                if not row.stays then UIManager:close(dialog) end
                row.run()
            end,
            hold_callback = row.hold and function()
                UIManager:close(dialog)
                row.hold()
            end or nil,
        }
    end
    local buttons = {}
    for _idx, row in ipairs(spec.rows) do
        local line = {}
        for _j, cell in ipairs(row.text and { row } or row) do line[#line + 1] = button(cell) end
        buttons[#buttons + 1] = line
    end
    if spec.cancel ~= false then
        buttons[#buttons + 1] = { button({ text = _("Cancel"), run = spec.back or function() end }) }
    end
    dialog = ButtonDialog:new{
        title = spec.title,
        info_text = spec.info,
        buttons = buttons,
        tap_close_callback = spec.back,
    }
    UIManager:show(dialog)
end

--- A box to type in. OK hands a text that is not empty to `save` and goes to
--- `done`; Cancel goes to `back`.
---   words       title, input_hint, description, fullscreen, input_type, newlines;
---               close_id = KOReader's Back key and a tap outside are Cancel
function ActionEditor:_type(words, input, save, done, back)
    local dialog
    dialog = InputDialog:new{
        title = words.title,
        input = input or "",
        input_hint = words.input_hint,
        description = words.description,
        fullscreen = words.fullscreen,
        input_type = words.input_type,
        allow_newline = words.newlines,
        buttons = { {
            { text = _("Cancel"), id = words.close_id and "close" or nil, callback = function()
                UIManager:close(dialog)
                back()
            end },
            { text = _("OK"), callback = function()
                local text = dialog:getInputText()
                if text and text ~= "" then save(text) end
                UIManager:close(dialog)
                done()
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- ============================================================
-- Step 1: the name and the context
-- ============================================================

-- What a context hands an action by itself
local function contextIncludesText(context, include_book_context)
    if context == "highlight" then
        return include_book_context
            and _("Includes: selected text + book title, author")
            or _("Includes: selected text only")
    elseif context == "book" then
        return _("Includes: book title, author (automatic)")
    elseif context == "library" then
        return _("Includes: list of books with titles/authors, count")
    elseif context == "general" then
        return _("Available: translation language")
    elseif context == "both" then
        return _("Highlight: selected text; Book: title/author")
    end
end

function ActionEditor:showName()
    local state = self.state
    local dialog
    -- (what is typed goes along, wherever the reader goes from here)
    local function to(show)
        state.text = dialog:getInputText()
        UIManager:close(dialog)
        show(self)
    end
    local function box(text, place)
        return {
            text = (self.places[place] and "☑ " or "☐ ") .. text,
            callback = function()
                self.places[place] = not self.places[place]
                to(self.showName)
            end,
        }
    end
    local buttons = { {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
                self:_toList()
            end,
        },
        {
            text = _("Context: ") .. (state.context and ActionEditor.contextName(state.context) or _("Not set")),
            callback = function() to(self.showContexts) end,
        },
        {
            text = _("Next →"),
            callback = function()
                if dialog:getInputText() == "" then
                    UIManager:show(InfoMessage:new{ text = _("Please enter a prompt name") })
                elseif not state.context then
                    UIManager:show(InfoMessage:new{ text = _("Please select a context first") })
                else
                    to(self.showPrompt)
                end
            end,
        },
    } }
    if Constants.contextIncludes(state.context, "highlight") then
        buttons[#buttons + 1] = {
            box(_("Highlight Menu"), "highlight_menu"),
            box(_("Dictionary Popup"), "dictionary_popup"),
        }
    end
    local description = _("Example: 'Summarize', 'Explain Simply', 'Find Themes'")
    local includes = contextIncludesText(state.context, state.include_book_context)
    if includes then description = description .. "\n\n" .. includes end
    dialog = InputDialog:new{
        title = self.action and _("Edit Action - Name") or _("Step 1/3: Name & Context"),
        input = state.text,
        input_hint = _("Enter a short name (shown as button)"),
        description = description,
        buttons = buttons,
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function ActionEditor:showContexts()
    local state = self.state
    local function back() self:showName() end
    local rows = {}
    for _idx, context in ipairs(Constants.getAllContexts()) do
        rows[#rows + 1] = {
            text = ActionEditor.contextName(context),
            on = state.context == context,
            run = function()
                state.context = context
                back()
            end,
        }
    end
    rows[#rows + 1] = {
        text = "ⓘ " .. _("Info"),
        stays = true,
        run = function()
            UIManager:show(InfoMessage:new{
                text = _("Context determines when your action appears and what data is available:") .. "\n\n" ..
                       "• " .. _("Highlight") .. ": " .. _("When text is selected. Gets: selected text, optionally book info") .. "\n\n" ..
                       "• " .. _("Book") .. ": " .. _("File browser or 'New Book Chat/Action'. Gets: title, author") .. "\n\n" ..
                       "• " .. _("Library") .. ": " .. _("Multiple books selected. Gets: the picked books' titles, with their count") .. "\n\n" ..
                       "• " .. _("General") .. ": " .. _("Standalone chat. No automatic context"),
            })
        end,
    }
    self:_pick({ title = _("Select Context"), rows = rows, back = back })
end

-- ============================================================
-- Step 2: the prompt
-- ============================================================

function ActionEditor:showPrompt()
    local state = self.state
    local dialog
    local function to(show)
        state.prompt = dialog:getInputText()
        UIManager:close(dialog)
        show(self)
    end
    dialog = InputDialog:new{
        title = self.action and _("Edit Action - Action Prompt") or _("Step 2/3: Action Prompt"),
        input = state.prompt or "",
        input_hint = _("What should the AI do?"),
        description = _("Write the AI instruction. Tap 'Help' for tips, 'Insert...' for placeholders."),
        fullscreen = true,
        allow_newline = true,
        buttons = { {
            { text = _("← Back"), callback = function() to(self.showName) end },
            {
                text = _("Help"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _([[Writing Action Prompts

• Use 'Insert...' to add placeholders like {title}, {author}, {highlighted_text}

• Tip: When using this action, there's an input field for optional additional context

• Reading-mode placeholders ({reading_progress}, {book_text}, {highlights}, {annotations}) auto-hide this action in File Browser — it only appears when reading

• Test actions with the web inspector: 'lua tests/inspect.lua --web' from the plugin folder

• See README for full placeholder list and examples]]),
                    })
                end,
            },
            { text = _("Insert..."), callback = function() to(self.showPlaceholders) end },
            {
                text = _("Next →"),
                callback = function()
                    if dialog:getInputText() == "" then
                        UIManager:show(InfoMessage:new{ text = _("Action prompt cannot be empty") })
                    else
                        to(self.showSettings)
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- The placeholders, each with the contexts that fill it in
local function placeholderList()
    local in_a_book = { "highlight", "book" }
    return {
        { "{highlighted_text}", _("Selected Text"), { "highlight" } },
        { "{user_input}", _("Typed Input"), { "highlight", "book", "library", "general" } },
        { "{title}", _("Book Title"), in_a_book },
        { "{author}", _("Author Name"), in_a_book },
        { "{author_clause}", _("Author Clause"), in_a_book },
        { "{count}", _("Book Count"), { "library" } },
        { "{books_list}", _("Books List"), { "library" } },
        { "{translation_language}", _("Translation Language"), { "highlight", "book", "library", "general" } },
        -- What is read from the book and from the reader's data (each needs its switch)
        { "{reading_progress}", _("Reading Progress (%)"), in_a_book },
        { "{progress_decimal}", _("Progress (0.0-1.0)"), in_a_book },
        { "{page_number}", _("Page Number"), in_a_book },
        { "{page_text_section}", _("Current Page Text (with label)"), in_a_book },
        { "{page_text}", _("Current Page Text (raw)"), in_a_book },
        { "{book_text_section}", _("Book Text (with label)"), in_a_book },
        { "{book_text}", _("Book Text (raw)"), in_a_book },
        { "{highlights_section}", _("Highlights (with label)"), in_a_book },
        { "{highlights}", _("Highlights (raw)"), in_a_book },
        { "{annotations_section}", _("Annotations (with label)"), in_a_book },
        { "{annotations}", _("Annotations (raw)"), in_a_book },
        { "{chapter_title}", _("Current Chapter"), in_a_book },
        { "{chapters_read}", _("Chapters Read Count"), in_a_book },
        { "{time_since_last_read}", _("Time Since Last Read"), in_a_book },
        { "{notebook_section}", _("Notebook (with label)"), in_a_book },
        { "{notebook}", _("Notebook (raw)"), in_a_book },
        { "{full_document_section}", _("Full Document (with label)"), in_a_book },
        { "{full_document}", _("Full Document (raw)"), in_a_book },
        -- Saved results
        { "{xray_cache_section}", _("X-Ray Cache (with label)"), { "book" } },
        { "{xray_cache}", _("X-Ray Cache (raw)"), { "book" } },
        { "{analyze_cache_section}", _("Analysis Cache (with label)"), { "book" } },
        { "{analyze_cache}", _("Analysis Cache (raw)"), { "book" } },
        { "{summary_cache_section}", _("Summary Cache (with label)"), { "book" } },
        { "{summary_cache}", _("Summary Cache (raw)"), { "book" } },
        { "{surrounding_context_section}", _("Surrounding Context (with label)"), { "highlight" } },
        { "{surrounding_context}", _("Surrounding Context (raw)"), { "highlight" } },
        -- This action's own recent answers (action_history_plan.md; it needs saved chats)
        { "{previous_results_section}", _("Previous Results of This Action (with label)"), { "general" } },
        { "{previous_results}", _("Previous Results of This Action (raw)"), { "general" } },
    }
end

function ActionEditor:showPlaceholders()
    local state = self.state
    local function back() self:showPrompt() end
    local rows = {}
    for _idx, p in ipairs(placeholderList()) do
        for _j, context in ipairs(p[3]) do
            if Constants.contextIncludes(state.context, context) then
                rows[#rows + 1] = {
                    text = p[2] .. "  →  " .. p[1],
                    run = function()
                        state.prompt = (state.prompt or "") .. p[1]
                        back()
                    end,
                }
                break
            end
        end
    end
    self:_pick({ title = _("Insert Placeholder"), rows = rows, back = back })
end

-- ============================================================
-- The settings screen (step 3 of the wizard)
-- ============================================================

-- Ticks or unticks a box and says what the reader should know about it. A
-- message comes first and the screen is drawn after it: KOReader keeps a
-- message above a window that is shown later.
function ActionEditor:_tick(id, kind, never_text, done_text)
    local state = self.state
    state[id] = not state[id] and true or nil
    if not (state[id] and kind) then return end
    local summary = require("koassistant.request.privacy_gates").summary({ features = self:_features() })
    if summary[kind].state == "never" then
        UIManager:show(InfoMessage:new{ text = never_text, timeout = 4 })
    elseif done_text then
        UIManager:show(Notification:new{ text = done_text, timeout = 2 })
    end
end

-- The rows, two to a line in this order
function ActionEditor:_settingsRows()
    local state, words, features = self.state, self.words, self:_features()
    local for_highlights = Constants.contextIncludes(state.context, "highlight")
    local rows = {}
    local function row(text, callback) rows[#rows + 1] = { text = text, callback = callback } end
    local function box(text, id, kind, never_text, done_text, after)
        row((state[id] and "☑ " or "☐ ") .. text, function()
            self:_tick(id, kind, never_text, words.notices and done_text or nil)
            if after then after() end
            self:showSettings()
        end)
    end

    local provider = state.provider or _("Global")
    if state.provider and words.own_servers then
        -- (an own server is stored by its id)
        provider = self.plugin:getProviderDisplayName(state.provider)
    end
    row(_("Provider: ") .. provider, function() self:showProviders() end)
    row(_("Model: ") .. ActionEditor.modelText(state, features), function()
        if not state.provider then
            UIManager:show(InfoMessage:new{ text = _("Please select a provider first") })
            return
        end
        self:showModels()
    end)
    row(_("Behavior: ") .. ActionEditor.behaviorText(state, features), function()
        self:_closeSettings()
        self:showBehaviors()
    end)
    row(_("Domain: ") .. ActionEditor.domainText(state, features), function()
        self:_closeSettings()
        self:showDomains()
    end)
    row(_("Temp: ") .. ActionEditor.temperatureText(state), function() self:showTemperature() end)
    row(_("Reasoning: ") .. ActionEditor.reasoningText(state), function() self:showReasoning() end)
    row(_("Tier: ") .. ActionEditor.tierText(state), function() self:showTiers() end)
    row(_("Web: ") .. ActionEditor.webText(state), function() self:showWebSearch() end)
    row(_("Background: ") .. ActionEditor.backgroundText(state), function() self:showBackground() end)
    if for_highlights then
        row(_("View: ") .. self:_viewText(), function() self:showViews() end)
    end

    box(_("Skip language"), "skip_language_instruction")
    if for_highlights then
        box(_("Include book info"), "include_book_context")
    end
    -- Takes the Quick preset (R6, 2026-10-20): the ⚡ chip, an action's Quick
    -- answer and the Quick default reach only the actions with this on. Never
    -- an action that saves a result: a short answer would break what it saves.
    if require("koassistant.request.run_options").isModelOnly(self.action or state) then
        rows[#rows + 1] = { text = _("Takes the Quick preset: never (it saves a result)"), enabled = false }
    else
        box(_("Takes the Quick preset"), "accept_quick_answer")
    end

    if words.reads_text(self) then
        box(_("Allow text extraction"), "use_book_text", "book_text",
            _("Text extraction enabled. Note: book text is set to Never for all books (Settings → Privacy & Data → Text Extraction), so this action is refused until that changes."),
            _("Text extraction enabled for this action."))
    end
    if for_highlights or Constants.contextIncludes(state.context, "book") then
        if state.use_annotations then
            -- notes come with their highlights: the box is held
            row("☑ " .. _("Allow highlight use") .. " ←", function()
                UIManager:show(InfoMessage:new{
                    text = _("Highlights are always on when annotations are enabled."),
                    timeout = 3,
                })
            end)
        else
            box(_("Allow highlight use"), "use_highlights", "highlights",
                _("Highlight use enabled. Note: highlights are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."))
        end
        box(_("Allow annotation use (notes)"), "use_annotations", "annotations",
            _("Annotation use enabled. Note: annotation notes are set to Never for all books (Settings → Privacy & Data), so none are sent until that changes."),
            nil, function() if state.use_annotations then state.use_highlights = true end end)
        box(_("Allow notebook use"), "use_notebook", "notebook",
            _("Notebook use enabled. Note: the notebook is set to Never for all books (Settings → Privacy & Data), so it is not sent until that changes."),
            _("Notebook use enabled for this action."))
    end
    if words.library(self) then
        -- The habits are read from the library's books: their box shows once
        -- Library Scan is ticked, and goes off with it
        box(_("Allow Library Scan"), "use_library", "book_list",
            _("Library Scan enabled for this action. Note: Library Scan is set to Never (Settings → Privacy & Data), so it is not sent until that changes."),
            nil, function() if not state.use_library then state.use_advanced_stats = nil end end)
        if state.use_library then
            box(_("Allow reading habits"), "use_advanced_stats", "habits",
                _("Reading habits enabled for this action. Note: reading habits are set to Never (Settings → Privacy & Data), so they are not sent until that changes."))
        end
    end
    return rows
end

--- The settings screen, drawn anew in the place of the one that is open.
function ActionEditor:showSettings()
    self:_closeSettings()
    local words = self.words
    local buttons = {}
    if words.name_row then
        buttons[1] = { {
            text = _("Name: ") .. self.state.text,
            callback = function()
                self:_closeSettings()
                self:showNameBox()
            end,
        } }
    end
    local rows = self:_settingsRows()
    for i = 1, #rows, 2 do buttons[#buttons + 1] = { rows[i], rows[i + 1] } end
    buttons[#buttons + 1] = words.foot(self)
    self.window = ButtonDialog:new{
        title = words.title(self),
        info_text = words.info and words.info(self) or nil,
        buttons = buttons,
        tap_close_callback = function()
            -- (KOReader closes it after this)
            self.window = nil
            if words.outside then words.outside(self) end
        end,
    }
    UIManager:show(self.window)
end

--- Quick Edit's box for the name.
function ActionEditor:showNameBox()
    local function back() self:showSettings() end
    self:_type({ title = _("Action Name"), input_hint = _("Enter action name"), close_id = true },
        self.state.text, function(text) self.state.text = text end, back, back)
end

-- ============================================================
-- One picker per setting
-- ============================================================

function ActionEditor:showProviders(show_all)
    local ModelLists = require("koassistant.request.model_lists")
    local state, plugin, own_servers = self.state, self.plugin, self.words.own_servers
    -- A provider without a model of its own: the request follows that
    -- provider's default (or its tier's model) as it changes, instead of
    -- freezing today's
    local function set(provider)
        return function()
            state.provider, state.model = provider, nil
            self:showSettings()
        end
    end
    local providers = {}
    for _idx, id in ipairs(ModelLists.getAllProviders()) do
        providers[#providers + 1] = { id = id, name = own_servers and (id:gsub("^%l", string.upper))
            or plugin:getProviderDisplayName(id) .. " (" .. #(ModelLists[id] or {}) .. " models)" }
    end
    local global = { text = _("Global (use setting)"), run = set(nil) }
    if own_servers then
        global.on = state.provider == nil
        for _idx, server in ipairs(plugin:getCustomProviders()) do
            if server.id then
                providers[#providers + 1] = { id = server.id, name = server.name or server.id,
                    mark = "★ ", config = server }
            end
        end
        table.sort(providers, function(a, b) return a.name:lower() < b.name:lower() end)
    end
    -- The providers with a key, and the one that is picked; "Show all" brings
    -- the rest. All of them while no key is there at all.
    local rows, hidden = { global }, 0
    local has_real_key = plugin:hasAnyRealApiKey()
    for _idx, p in ipairs(providers) do
        local configured = not has_real_key or plugin:isProviderConfigured(p.id, p.config)
        local picked = state.provider == p.id
        if configured or show_all or picked then
            local text = (picked and "● " or "○ ") .. (p.mark or "") .. p.name
            rows[#rows + 1] = { text = configured and text or T(_("%1 (no key)"), text), run = set(p.id) }
        else
            hidden = hidden + 1
        end
    end
    if hidden > 0 then
        rows[#rows + 1] = {
            text = T(_("Show all providers (%1 more)…"), hidden),
            run = function() self:showProviders(true) end,
        }
    end
    self:_pick({ title = _("Select Provider"), rows = rows })
end

function ActionEditor:showModels()
    local state, plugin, words = self.state, self.plugin, self.words
    local features = self:_features()
    local models
    local server = words.own_servers and plugin:getCustomProvider(state.provider)
    if server then
        -- an own server: its default model, then what the reader saved for it
        models = {}
        if server.default_model and server.default_model ~= "" then models[1] = server.default_model end
        for _idx, model in ipairs(plugin:getCustomModels(state.provider)) do
            if model ~= server.default_model then models[#models + 1] = model end
        end
    else
        models = require("koassistant.request.model_lists")[state.provider] or {}
    end
    local function set(model)
        return function()
            state.model = model
            self:showSettings()
        end
    end
    local by_tier = tierModel(state, features)
    local rows = { {
        text = by_tier and T(_("Provider default (tier: %1)"), by_tier) or _("Provider default"),
        on = state.model == nil,
        run = set(nil),
    } }
    -- (♥ = a favorite; a long press adds or removes it, B345)
    local RunOptions = require("koassistant.request.run_options")
    for _idx, model in ipairs(models) do
        rows[#rows + 1] = {
            text = RunOptions.favoriteMark(features, state.provider, model) .. model,
            on = state.model == model,
            run = set(model),
            hold = function()
                RunOptions.toggleFavorite(plugin, state.provider, model)
                self:showModels()
            end,
        }
    end
    rows[#rows + 1] = { text = _("Custom model..."), run = function() self:showModelBox() end }
    self:_pick({
        title = words.own_servers and _("Select Model") or _("Select Model for ") .. state.provider,
        rows = rows,
    })
end

function ActionEditor:showModelBox()
    local state, words = self.state, self.words.typed_model
    self:_type({
        title = _("Custom Model"),
        input_hint = words.input_hint,
        description = words.described and _("Enter the exact model ID for ") .. state.provider or nil,
        close_id = words.close_id,
    }, state.model, function(text) state.model = text end,
        function() self:showSettings() end,
        function() if words.to_list then self:showModels() end end)
end

function ActionEditor:showBehaviors()
    local state, words = self.state, self.words.behavior
    local custom_behaviors = self:_features().custom_behaviors
    local function back() self:showSettings() end
    local own_text, variant = state.behavior_override ~= nil, state.behavior_variant
    -- (one that is no longer there reads as the global one)
    if variant ~= "none" and not SystemPrompts.getBehaviorById(variant, custom_behaviors) then variant = nil end
    local function choice(text, id)
        return {
            text = text,
            on = not own_text and variant == id,
            run = function()
                state.behavior_variant, state.behavior_override = id, nil
                back()
            end,
        }
    end
    local rows = { choice(_("Global (use setting)"), nil) }
    local none = choice(_("None (no behavior)"), "none")
    if words.none_first then rows[#rows + 1] = none end
    -- All of them, as in the picker of the global one: the built-in ones, the
    -- reader's files, the ones made in the app
    for _idx, behavior in ipairs(SystemPrompts.getSortedBehaviors(custom_behaviors)) do
        local tokens = behavior.text and math.floor(#behavior.text / 4) or 0
        rows[#rows + 1] = choice((behavior.display_name or behavior.name)
            .. " (" .. T(_("~%1 tokens"), tokens) .. ")", behavior.id)
    end
    if not words.none_first then rows[#rows + 1] = none end
    rows[#rows + 1] = { text = words.typed, on = own_text, run = function() self:showBehaviorBox() end }
    self:_pick({ title = words.title, rows = rows, back = back })
end

function ActionEditor:showBehaviorBox()
    local state = self.state
    self:_type(self.words.behavior.box, state.behavior_override, function(text)
        state.behavior_override, state.behavior_variant = text, nil
    end, function() self:showSettings() end, function() self:showBehaviors() end)
end

function ActionEditor:showDomains()
    local state = self.state
    local function back() self:showSettings() end
    local function choice(text, on, domain, skip)
        return {
            text = text,
            on = on,
            run = function()
                state.domain, state.skip_domain = domain, skip
                back()
            end,
        }
    end
    local rows = { choice(_("Global (use setting)"), not state.skip_domain and not state.domain, nil, nil) }
    for _idx, domain in ipairs(DomainLoader.getSortedDomains(self:_features().custom_domains or {})) do
        local tokens = domain.context and math.floor(#domain.context / 4) or 0
        rows[#rows + 1] = choice((domain.display_name or domain.name) .. " (" .. T(_("~%1 tokens"), tokens) .. ")",
            not state.skip_domain and state.domain == domain.id, domain.id, nil)
    end
    rows[#rows + 1] = choice(_("None (no domain)"), state.skip_domain == true, nil, true)
    self:_pick({ title = _("Domain"), rows = rows, back = back })
end

function ActionEditor:showTemperature()
    local state = self.state
    local function set(value)
        return function()
            state.temperature = value
            self:showSettings()
        end
    end
    if not self.words.temperature then
        local rows = { { text = _("Global (use setting)"), on = state.temperature == nil, run = set(nil) } }
        for _idx, value in ipairs({ 0.0, 0.3, 0.5, 0.7, 1.0 }) do
            rows[#rows + 1] = { text = string.format("%.1f", value), on = state.temperature == value, run = set(value) }
        end
        self:_pick({ title = _("Select Temperature"), rows = rows })
        return
    end
    -- 0.0 to 2.0 in steps of 0.1, on 0.7 while the action has none of its own
    local values = {}
    for i = 0, 20 do values[#values + 1] = i / 10 end
    local at = math.floor((state.temperature or 0.7) * 10) + 1
    local SpinWidget = require("ui/widget/spinwidget")
    UIManager:show(SpinWidget:new{
        title_text = _("Temperature"),
        info_text = self.words.temperature,
        value_table = values,
        value_index = math.max(1, math.min(at, #values)),
        default_value = 8,
        extra_text = _("Global"),
        extra_callback = set(nil),
        callback = function(spin) set(spin.value)() end,
    })
end

function ActionEditor:showTiers()
    local state = self.state
    local rows = {}
    -- A tier is a speed: the action takes that model of its provider (off with
    -- Faster Models for Quick Actions). A model of the action's own beats it.
    for _idx, tier in ipairs({
        { nil, _("None (use configured model)") },
        { "fastest", _("Fastest available") },
        { "ultrafast", _("Ultrafast") },
        { "fast", _("Fast") },
        { "standard", _("Standard") },
    }) do
        rows[#rows + 1] = {
            text = tier[2],
            on = state.model_tier == tier[1],
            run = function()
                state.model_tier = tier[1]
                self:showSettings()
            end,
        }
    end
    self:_pick({ title = _("Model Tier (speed hint)"), rows = rows, cancel = false })
end

-- A setting that is on, off, or follows something else (nil)
function ActionEditor:_threeWays(id, title, follow, on, off, off_first)
    local state = self.state
    local function choice(text, value)
        return {
            text = text,
            on = state[id] == value,
            run = function()
                state[id] = value
                self:showSettings()
            end,
        }
    end
    local rows = { choice(follow, nil), choice(on, true), choice(off, false) }
    if off_first then rows[2], rows[3] = rows[3], rows[2] end
    self:_pick({ title = title, rows = rows })
end

function ActionEditor:showWebSearch()
    self:_threeWays("enable_web_search", _("Web Search"),
        _("Global (use setting)"), _("Always use web search"), _("Never use web search"))
end

--- The reader's standing note about the book. It follows the domain: the
--- actions that leave the domain out (Translate, the dictionary, ...) are the
--- ones such a note would only distract. A choice of its own, because Domain:
--- None would otherwise drop the note without a word.
function ActionEditor:showBackground()
    -- (the field says "leave it out": off = always there)
    self:_threeWays("skip_background", _("Book Background"),
        _("Follow domain (default)"), _("Never include"), _("Always include"), true)
end

-- Whether the action's answers open in the Minimal Popup first: the view then
-- serves the window it grows into, and both the row and the list say so
function ActionEditor:_opensInPopup()
    return self.action ~= nil and Constants.answersInPopup(self:_features(), self.action.id)
end

function ActionEditor:_viewText()
    local names = {
        translate = _("Translate"),
        dictionary = _("Dictionary"),
        compact = _("Dictionary Compact"),
        standard = _("Standard"),
    }
    local name = names[viewOf(self.state)]
    return self:_opensInPopup() and T(_("%1 · opens as Minimal Popup first"), name) or name
end

function ActionEditor:showViews()
    local state = self.state
    local current = viewOf(state)
    local rows = {}
    for _idx, view in ipairs({
        { "standard", _("Standard") },
        { "dictionary", _("Dictionary") },
        { "compact", _("Dictionary Compact") },
        { "translate", _("Translate") },
    }) do
        rows[#rows + 1] = {
            text = view[2],
            on = current == view[1],
            run = function()
                state.translate_view = view[1] == "translate" or nil
                state.dictionary_view = view[1] == "dictionary" or nil
                state.compact_view = view[1] == "compact" or nil
                state.minimal_buttons = state.dictionary_view or state.compact_view
                self:showSettings()
            end,
        }
    end
    rows[#rows + 1] = {
        text = "ⓘ " .. _("Info"),
        stays = true,
        run = function()
            UIManager:show(InfoMessage:new{
                text = _("View modes control how results are displayed:") .. "\n\n" ..
                       "• " .. _("Standard") .. ": " .. _("Full dialog with all response action buttons") .. "\n\n" ..
                       "• " .. _("Dictionary") .. ": " .. _("Full-size dialog with dictionary buttons (language, context, action switcher). Expands to full chat via → Chat button") .. "\n\n" ..
                       "• " .. _("Dictionary Compact") .. ": " .. _("Smaller dialog for quick lookups, with the same dictionary buttons. Grows to fit a longer answer. Expands to full chat via → Chat button") .. "\n\n" ..
                       "• " .. _("Translate") .. ": " .. _("Translation view with language switch button and toggle to show/hide the original text"),
            })
        end,
    }
    local title = _("View Mode")
    if self:_opensInPopup() then
        title = title .. "\n"
            .. _("This action is in the Minimal Popup list: it opens there first, and the view below applies when it expands or doesn't fit.")
    end
    self:_pick({ title = title, rows = rows })
end

-- ============================================================
-- Reasoning: one choice, or one for each provider
-- ============================================================

-- A pick here is the whole of the action's reasoning: the fields from before
-- reasoning_config would still count beside an empty one
function ActionEditor:_setReasoning(config)
    local state = self.state
    state.reasoning_config = config
    state.extended_thinking, state.thinking_budget = nil, nil
end

-- One provider's value (nil = global, false = off, true or a table = on). A
-- table that names nothing any more is no choice at all.
function ActionEditor:_setReasoningOf(provider, value)
    local config = self.state.reasoning_config
    if type(config) ~= "table" then config = {} end
    config[provider] = value
    self:_setReasoning(next(config) ~= nil and config or nil)
end

function ActionEditor:_reasoningOf(provider)
    local config = self.state.reasoning_config
    if type(config) == "table" then return config[provider] end
end

function ActionEditor:showReasoning()
    local function set(config)
        return function()
            self:_setReasoning(config)
            self:showSettings()
        end
    end
    self:_pick({
        title = _("Reasoning/Thinking"),
        info = _([[Reasoning enables complex thinking for supported models.

• Global: no action override — uses your per-model preferences and global stance (Settings → Advanced → Reasoning)
• Force OFF: never use reasoning for this action
• Configure: set a per-provider override just for this action (effort/budget level)

May force temperature to 1.0 for some models.]]),
        rows = {
            { text = _("Global (use setting)"), run = set(nil) },
            { text = _("Force OFF for all providers"), run = set("off") },
            { text = _("Configure per-provider..."), run = function() self:showReasoningByProvider() end },
        },
    })
end

-- The providers, line by line. `switch` = on or off alone; `off` = its levels
-- and off; neither = it always reasons, at one of its levels. The first three
-- have a list of their own.
local function reasoningProviders()
    return {
        { { id = "anthropic", text = _("Anthropic: "), show = "showAnthropicReasoning" } },
        { { id = "openai", text = _("OpenAI: "), show = "showOpenAIReasoning" } },
        { { id = "gemini", text = _("Gemini: "), show = "showGeminiReasoning" } },
        {
            { id = "deepseek", text = _("DeepSeek: "), title = _("DeepSeek Thinking"), switch = true },
            { id = "zai", text = _("Z.AI: "), title = _("Z.AI Thinking"), switch = true },
        },
        {
            { id = "openrouter", text = _("OpenRouter: "), title = _("OpenRouter Reasoning"), off = true },
            { id = "requesty", text = _("Requesty: "), title = _("Requesty Reasoning"), off = true },
            { id = "sambanova", text = _("SambaNova: "), title = _("SambaNova Thinking"), switch = true },
        },
        {
            { id = "xai", text = _("xAI: "), title = _("xAI Reasoning Effort") },
            { id = "perplexity", text = _("Perplexity: "), title = _("Perplexity Reasoning Effort") },
        },
        {
            { id = "groq", text = _("Groq: "), title = _("Groq Reasoning Effort") },
            { id = "together", text = _("Together: "), title = _("Together Reasoning Effort") },
        },
        {
            { id = "fireworks", text = _("Fireworks: "), title = _("Fireworks Reasoning Effort") },
            { id = "a2agent", text = _("A2Agent: "), title = _("A2Agent Reasoning"), off = true },
        },
        {
            { id = "opencode", text = _("OpenCode Zen: "), title = _("OpenCode Zen Reasoning"), off = true },
            { id = "opencode_go", text = _("OpenCode Go: "), title = _("OpenCode Go Reasoning"), off = true },
        },
        {
            { id = "nanogpt", text = _("NanoGPT: "), title = _("NanoGPT Reasoning"), off = true },
        },
    }
end

-- What a provider's row says of its value
local function reasoningStatus(provider, value)
    if value == nil then return _("(global)") end
    if value == false then return _("OFF") end
    local parts = {}
    if type(value) == "table" then
        local claude = provider == "anthropic"
        if value.effort then parts[#parts + 1] = (claude and _("adaptive: ") or "") .. value.effort end
        if value.level then parts[#parts + 1] = value.level end
        if value.budget then parts[#parts + 1] = claude and T(_("%1 tokens"), value.budget) or value.budget end
    end
    return #parts > 0 and _("ON (") .. table.concat(parts, ", ") .. ")" or _("ON")
end

function ActionEditor:showReasoningByProvider()
    local function done() self:showSettings() end
    local rows = {}
    for _idx, line in ipairs(reasoningProviders()) do
        local cells = {}
        for _j, p in ipairs(line) do
            cells[#cells + 1] = {
                text = p.text .. reasoningStatus(p.id, self:_reasoningOf(p.id)),
                run = function() self[p.show or "showReasoningLevels"](self, p) end,
            }
        end
        rows[#rows + 1] = cells
    end
    rows[#rows + 1] = { text = _("Done"), run = done }
    self:_pick({
        title = _("Per-Provider Reasoning"),
        info = _("Configure reasoning per provider.\nToggleable providers: Global/OFF/ON.\nAlways-on providers: effort level only (cannot be turned off)."),
        rows = rows,
        cancel = false,
        -- a tap outside is Done: what was picked shows below (B360)
        back = done,
    })
end

-- One provider's own list. `rows` = { words, value } each, or several to a
-- line, or a row as _pick takes it; Global stands above them.
function ActionEditor:_pickReasoningOf(provider, title, info, rows)
    local function back() self:showReasoningByProvider() end
    local function choice(text, value)
        return { text = text, run = function()
            self:_setReasoningOf(provider, value)
            back()
        end }
    end
    local out = { choice(_("Global (use setting)"), nil) }
    for _idx, row in ipairs(rows) do
        if row.text then
            out[#out + 1] = row
        elseif type(row[1]) == "table" then
            local line = {}
            for _j, cell in ipairs(row) do line[#line + 1] = choice(cell[1], cell[2]) end
            out[#out + 1] = line
        else
            out[#out + 1] = choice(row[1], row[2])
        end
    end
    self:_pick({ title = title, info = info, rows = out, back = back })
end

function ActionEditor:showReasoningLevels(p)
    local rows = {}
    if p.switch or p.off then rows[1] = { _("OFF"), false } end
    if p.switch then
        rows[2] = { _("ON"), true }
    else
        for _idx, effort in ipairs(ModelConstraints.reasoning_defaults[p.id].effort_options) do
            rows[#rows + 1] = { effort:sub(1, 1):upper() .. effort:sub(2) .. _(" effort"), { effort = effort } }
        end
    end
    self:_pickReasoningOf(p.id, p.title, nil, rows)
end

function ActionEditor:showOpenAIReasoning()
    self:_pickReasoningOf("openai", _("OpenAI Reasoning"),
        _("Reasoning effort for per-action override.\nGlobal toggle affects GPT-5.1+ only.\nOther models (o3, GPT-5) always reason at factory defaults."), {
        { _("OFF"), false },
        { _("Low effort"), { effort = "low" } },
        { _("Medium effort"), { effort = "medium" } },
        { _("High effort"), { effort = "high" } },
        { _("Extra High effort (5.2+)"), { effort = "xhigh" } },
    })
end

function ActionEditor:showGeminiReasoning()
    self:_pickReasoningOf("gemini", _("Gemini Thinking"),
        _("Level options: Gemini 3 models (thinkingLevel).\nBudget options: Gemini 2.5 models (thinkingBudget).\nOFF disables thinking for both."), {
        { _("OFF (disable thinking)"), false },
        { { _("Level: Low"), { level = "low" } }, { _("Level: Medium"), { level = "medium" } } },
        { { _("Level: High"), { level = "high" } } },
        { { _("Budget: Dynamic"), { budget = "dynamic" } }, { _("Budget: Low"), { budget = "low" } } },
        { { _("Budget: Medium"), { budget = "medium" } }, { _("Budget: High"), { budget = "high" } } },
        { { _("Budget: Max"), { budget = "max" } } },
    })
end

-- A Claude's two dials stand side by side: an effort for the models that
-- decide themselves when to think, a budget for the ones that take a number
function ActionEditor:showAnthropicReasoning()
    self:_pickReasoningOf("anthropic", _("Anthropic Reasoning"),
        _("Adaptive thinking (4.6): Claude decides when to think.\nExtended thinking (4.5): Manual budget mode.\n\nBoth can coexist: effort for 4.6, budget for 4.5 models."), {
        { _("OFF"), false },
        { text = _("Adaptive (set effort)..."), run = function() self:showAnthropicEffort() end },
        { text = _("Extended (set budget)..."), run = function() self:showAnthropicBudget() end },
    })
end

-- Sets one of the two, and leaves the other as it is
function ActionEditor:_setAnthropic(key, value)
    local now = self:_reasoningOf("anthropic")
    local new = type(now) == "table" and { effort = now.effort, budget = now.budget } or {}
    new[key] = value
    self:_setReasoningOf("anthropic", next(new) ~= nil and new or nil)
end

function ActionEditor:showAnthropicEffort()
    local defaults = ModelConstraints.reasoning_defaults.anthropic_adaptive
    local now = self:_reasoningOf("anthropic")
    local current = type(now) == "table" and now.effort or defaults.effort
    local function back() self:showReasoningByProvider() end
    local function choice(text, effort)
        return { text = text, run = function()
            self:_setAnthropic("effort", effort)
            back()
        end }
    end
    local rows = { choice(_("Global (use setting)"), nil) }
    -- (every level there is: the request checks which of them the model takes)
    for _idx, effort in ipairs(defaults.effort_options_opus) do
        local text = effort:sub(1, 1):upper() .. effort:sub(2)
        if effort == defaults.effort then
            text = text .. _(" (default)")
        elseif effort == "max" or effort == "xhigh" then
            text = text .. _(" (top-tier models only)")
        end
        rows[#rows + 1] = choice(text .. (effort == current and " *" or ""), effort)
    end
    self:_pick({
        title = _("Adaptive Thinking Effort"),
        info = _("For Claude models with adaptive thinking. Claude decides when and how much to think.\n\nLow = may skip thinking\nMedium = balanced\nHigh = almost always thinks\nXHigh / Max = deepest thinking (top-tier models only)"),
        rows = rows,
        back = back,
    })
end

function ActionEditor:showAnthropicBudget()
    local defaults = ModelConstraints.reasoning_defaults.anthropic
    local now = self:_reasoningOf("anthropic")
    local SpinWidget = require("ui/widget/spinwidget")
    UIManager:show(SpinWidget:new{
        title_text = _("Thinking Budget"),
        info_text = T(_("Token budget for extended thinking.\nHigher = more complex reasoning.\nRange: %1 - %2"),
            defaults.budget_min, defaults.budget_max),
        value = type(now) == "table" and now.budget or defaults.budget,
        value_min = defaults.budget_min,
        value_max = defaults.budget_max,
        value_step = defaults.budget_step,
        default_value = defaults.budget,
        ok_always_enabled = true,
        callback = function(spin) self:_setAnthropic("budget", spin.value) end,
        -- Every way out (Set, Cancel, a tap outside) returns to the list:
        -- KOReader runs this on each close, after the button's own function (B360)
        close_callback = function() self:showReasoningByProvider() end,
    })
end

return ActionEditor
