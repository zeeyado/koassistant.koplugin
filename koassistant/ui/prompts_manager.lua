local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local logger = require("koassistant.core.logger")
local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local TextViewer = require("ui/widget/textviewer")
local UIConstants = require("koassistant.ui.constants")
local SystemPrompts = require("koassistant.prompts.system_prompts")
local Actions = require("koassistant.prompts.actions")
local ActionFields = require("koassistant.prompts.action_fields")
local ActionService = require("koassistant.prompts.action_service")
local Constants = require("koassistant.core.constants")

local PromptsManager = {}

-- Helper: manager-row suffix for conditionally-visible actions (A9 sitting
-- 2026-08-17, maintainer): X-Ray lookup renders only when the book has an
-- X-Ray — the label explains a registered-but-absent menu row. Managers only;
-- the real menus never show it (they simply omit the row).
local function dynamicSuffix(action)
    if action and action.requires_xray_cache then
        return " " .. _("(dynamic)")
    end
    return ""
end

-- The editors, and an action's values in words (loaded when one is asked for:
-- the plugin's start does not wait for them)
local function actionEditor()
    return require("koassistant.ui.action_editor")
end

function PromptsManager:new(plugin)
    local o = {
        plugin = plugin,
        width = UIConstants.DIALOG_WIDTH(),
        height = UIConstants.DIALOG_HEIGHT(),
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

-- Check if a context is gesture-compatible (can be registered as a gesture)
-- Only book and general contexts are compatible - highlight requires text selection,
-- library requires file browser multi-select
function PromptsManager:isGestureCompatibleContext(context)
    return context == "book" or context == "general" or context == "book+general"
end

-- The gesture-menu keys an action can stand under: its own context's, the one
-- that is written, and for an action of two places each of the two (this list
-- wrote its first one until B571)
local function gestureKeys(action)
    local keys = { action.context .. ":" .. action.id }
    local contexts = Constants.expandContext(action.context)
    if #contexts > 1 then
        for _idx, context in ipairs(contexts) do keys[#keys + 1] = context .. ":" .. action.id end
    end
    return keys
end

-- Check if an action is registered as a gesture
function PromptsManager:isGestureEnabled(prompt)
    if not self:isGestureCompatibleContext(prompt.context) then
        return false
    end
    local features = self.plugin.settings:readSetting("features") or {}
    local gesture_actions = features.gesture_actions or {}
    for _idx, key in ipairs(gestureKeys(prompt)) do
        if gesture_actions[key] == true then return true end
    end
    return false
end

-- Toggle gesture registration for an action
function PromptsManager:setGestureEnabled(prompt, enabled)
    if not self:isGestureCompatibleContext(prompt.context) then
        return
    end
    local features = self.plugin.settings:readSetting("features") or {}
    local gesture_actions = features.gesture_actions or {}
    local on = {}
    for i, key in ipairs(gestureKeys(prompt)) do
        on[key] = enabled and i == 1
        gesture_actions[key] = on[key] or nil
    end
    features.gesture_actions = gesture_actions
    self.plugin.settings:saveSetting("features", features)
    -- a removed default stays removed (B581)
    if self.plugin.action_service and self.plugin.action_service.setGestureDismissed then
        for key, is_on in pairs(on) do
            self.plugin.action_service:setGestureDismissed(key, not is_on)
        end
    end
    self.plugin.settings:flush()
end

function PromptsManager:show()
    self:loadPrompts()
    self:showPromptsMenu()
end

--- The actions of this list, as the service holds them: one row each, whatever
--- number of places an action works in. An action is its id (B576): two that
--- share a name are two rows.
function PromptsManager:loadPrompts()
    self.prompts = {}

    local service = self.plugin.action_service
    if not service then
        logger.warn("PromptsManager: No prompt service available")
        return
    end

    local seen = {}
    for _idx, context in ipairs(Constants.getAllContexts()) do
        for _j, action in ipairs(service:getAllPrompts(context, true)) do
            local key = tostring(action.id or action.text) .. "|" .. (action.source or "")
            if not seen[key] then
                seen[key] = true
                table.insert(self.prompts, action)
            end
        end
    end

    logger.dbg("PromptsManager: Total prompts loaded: " .. #self.prompts)
end

function PromptsManager:setPromptEnabled(action_id, context, enabled)
    if self.plugin.action_service then
        self.plugin.action_service:setActionEnabled(context, action_id, enabled)
    end
end

function PromptsManager:_buildActionManagerItems()
    local menu_items = {}

    -- Add help text at the top
    table.insert(menu_items, {
        text = _("Tap to toggle • Hold for details • ★ = custom • ⚙ = modified • [gesture] = in gesture menu"),
        dim = true,
        enabled = false,
    })

    -- Add "Add New Prompt" item
    table.insert(menu_items, {
        text = _("+ Add Action"),
        callback = function()
            UIManager:close(self.prompts_menu)
            self.prompts_menu = nil
            self:showPromptEditor(nil)  -- nil = new prompt
        end,
    })

    -- Group prompts by context. An action of two places stands under the first
    -- of them ("both" has a heading of its own)
    local contexts = {
        { id = "highlight", text = _("Highlight Context") },
        { id = "book", text = _("Book Context") },
        { id = "library", text = _("Library Context") },
        { id = "general", text = _("General Context") },
        { id = "both", text = _("Highlight & Book") },
    }
    local function headingOf(prompt)
        return prompt.context == "both" and "both" or Constants.expandContext(prompt.context)[1]
    end

    local features = self.plugin.settings:readSetting("features") or {}
    -- (every list here shows the marks the menus show: listIndicatorOpts)
    local marks = ActionService.listIndicatorOpts(self.plugin, features)

    for _idx,context_info in ipairs(contexts) do
        local context_prompts = {}
        for _j,prompt in ipairs(self.prompts) do
            if headingOf(prompt) == context_info.id then
                table.insert(context_prompts, prompt)
            end
        end

        if #context_prompts > 0 then
            -- Add context header with spacing
            table.insert(menu_items, {
                text = "▶ " .. context_info.text:upper(),
                enabled = false,
                dim = false,
                bold = true,
            })

            -- Add prompts for this context
            for _k,prompt in ipairs(context_prompts) do
                local item_text = ActionService.getActionDisplayText(prompt, features, marks)

                -- Add source indicator
                if prompt.source == "ui" then
                    item_text = "★ " .. item_text
                elseif prompt.source == "config" then
                    item_text = "★ " .. item_text .. " (file)"
                elseif prompt.source == "builtin" and prompt.has_override then
                    item_text = "⚙ " .. item_text
                end

                -- Add open book indicator
                if context_info.id ~= "highlight" and Actions.requiresOpenBook(prompt) then
                    item_text = item_text .. " [reading]"
                end

                -- Add gesture indicator
                if self:isGestureEnabled(prompt) then
                    item_text = item_text .. " [gesture]"
                end

                -- Add checkbox with better spacing
                local checkbox = prompt.enabled and "☑" or "☐"
                item_text = checkbox .. "  " .. item_text

                table.insert(menu_items, {
                    text = item_text,
                    prompt = prompt,  -- Store reference to prompt
                    callback = function()
                        -- Toggle enabled state (in every place it works in) and flip
                        -- the row's copy for instant refresh
                        self:setPromptEnabled(prompt.id, prompt.context, not prompt.enabled)
                        prompt.enabled = not prompt.enabled
                        self:_refreshActionManagerMenu()
                    end,
                    hold_callback = function()
                        self:showPromptDetails(prompt)
                    end,
                })
            end
        end
    end

    return menu_items
end

function PromptsManager:_refreshActionManagerMenu()
    if not self.prompts_menu then return end
    local menu_items = self:_buildActionManagerItems()
    self.prompts_menu:switchItemTable(_("Manage Actions"), menu_items, -1)
end

function PromptsManager:showPromptsMenu()
    if not self.prompts then
        self:loadPrompts()
    end
    local menu_items = self:_buildActionManagerItems()
    
    -- Create footer buttons
    local buttons = {
        {
            {
                text = _("Import"),
                enabled = false,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Import feature coming soon..."),
                    })
                end,
            },
            {
                text = _("Export"),
                enabled = false,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Export feature coming soon..."),
                    })
                end,
            },
            {
                text = _("Restore Defaults"),
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("This will remove the custom actions made in the app (custom_actions.lua is kept) and reset all action settings. Continue?"),
                        ok_callback = function()
                            if self.plugin.restoreDefaultPrompts then
                                self.plugin:restoreDefaultPrompts()
                            end
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        },
    }
    
    local self_ref = self
    self.prompts_menu = Menu:new{
        title = _("Manage Actions"),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:showMenuOptions()
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        is_borderless = true,
        is_popout = false,
        onMenuSelect = function(_, item)
            if item and item.callback then
                item.callback()
            end
        end,
        onMenuHold = function(_, item)
            if item and item.hold_callback then
                item.hold_callback()
            end
        end,
        close_callback = function()
            UIManager:close(self.prompts_menu)
        end,
        buttons_table = buttons,
    }

    UIManager:show(self.prompts_menu)
end

-- Hamburger menu options for Manage Actions
function PromptsManager:showMenuOptions()
    local self_ref = self
    local from = "prompts_menu"
    local buttons = self:_managerNavButtons(from)
    table.insert(buttons,
        {{ text = _("Reset custom actions"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            UIManager:show(ConfirmBox:new{
                text = _("Delete all custom actions?\n\nThis removes actions you created.\n\nBuilt-in actions and their edits are preserved."),
                ok_callback = function()
                    self_ref.plugin:resetCustomActions()
                    self_ref.plugin.action_service:loadActions()
                    self_ref:refreshMenu()
                end,
            })
        end }})
    table.insert(buttons,
        {{ text = _("Reset action edits"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            UIManager:show(ConfirmBox:new{
                text = _("Reset all action edits?\n\nThis reverts any changes you made to built-in actions and re-enables disabled actions.\n\nCustom actions are preserved."),
                ok_callback = function()
                    self_ref.plugin:resetActionEdits()
                    self_ref.plugin.action_service:loadActions()
                    self_ref:refreshMenu()
                end,
            })
        end }})
    table.insert(buttons,
        {{ text = _("Reset action menus…"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            self_ref:showResetMenusDialog()
        end }})
    self:_showAnchoredMenu(self.prompts_menu, buttons)
end

-- Sub-popup for resetting individual action menus
function PromptsManager:showResetMenusDialog()
    local self_ref = self
    local dialog
    dialog = ButtonDialog:new{
        title = _("Reset Action Menus"),
        buttons = {
            {{ text = _("Reset Highlight Menu"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset highlight menu actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetHighlightMenuActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Dictionary Popup"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset dictionary popup actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetDictionaryPopupActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Selection Menu"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset the selection menu's actions to defaults?\n\nThe menu then follows the Minimal Popup's actions again, with Translate first."),
                    ok_callback = function()
                        self_ref.plugin:resetSelectionMenuActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Quick Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset Quick Actions panel to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQuickActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset File Browser Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset file browser actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetFileBrowserActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset QA Utilities"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset QA panel utilities to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQaUtilities()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset QS Panel Items"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset QS panel items to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQsItems()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Input Dialog Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset input dialog actions to defaults for every input dialog but the general one?"),
                    ok_callback = function()
                        self_ref.plugin:resetInputDialogActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset All Menus"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset ALL action menu configurations?\n\nThis resets ordering and selection in all menus back to defaults.\n\nYour actions (custom and built-in) are preserved."),
                    ok_callback = function()
                        self_ref.plugin:resetActionMenus()
                        self_ref.plugin:resetQaUtilities()
                        self_ref.plugin:resetQsItems()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
        },
    }
    UIManager:show(dialog)
end

function PromptsManager:refreshMenu()
    -- Full reload: re-read prompts from action service and refresh in-place
    if self.prompts_menu then
        self:loadPrompts()
        local menu_items = self:_buildActionManagerItems()
        self.prompts_menu:switchItemTable(_("Manage Actions"), menu_items, -1)
    end
end

function PromptsManager:showPromptDetails(prompt)
    local features = self.plugin.settings:readSetting("features") or {}
    local Editor = actionEditor()
    local source_text
    if prompt.source == "builtin" then
        source_text = _("Built-in")
    elseif prompt.source == "config" then
        source_text = _("Custom (custom_actions.lua)")
    elseif prompt.source == "ui" then
        source_text = _("User-defined (UI)")
    else
        source_text = prompt.source or _("Unknown")
    end

    -- Determine behavior display text
    local behavior_text
    if prompt.behavior_override and prompt.behavior_override ~= "" then
        behavior_text = _("Custom: ") .. prompt.behavior_override
    elseif prompt.behavior_variant == "none" then
        behavior_text = _("None (disabled)")
    elseif prompt.behavior_variant then
        -- Look up the behavior name from built-ins
        local behavior = SystemPrompts.getBehaviorById(prompt.behavior_variant, features.custom_behaviors)
        if behavior then
            behavior_text = behavior.name
        else
            behavior_text = prompt.behavior_variant  -- Fallback to ID
        end
    else
        behavior_text = _("Global")
    end

    -- The editors' own words for the action's values
    local prompt_text = ActionFields.promptText(prompt)
    local temp_text = Editor.temperatureText(prompt)
    local thinking_text = Editor.reasoningText(prompt)
    local provider_text = prompt.provider or _("Global")
    local model_text = Editor.modelText(prompt, features)

    -- Build info text with organized sections
    -- Basic info
    local info_text = prompt.text

    -- Description (if available)
    if prompt.description and prompt.description ~= "" then
        info_text = info_text .. "\n\n" .. prompt.description
    end

    -- Note about open book requirement (shown prominently at top)
    -- Uses dynamic inference from flags, not just explicit requires_open_book
    if Actions.requiresOpenBook(prompt) then
        info_text = info_text .. "\n\n" .. _("(Only available when reading, not from file browser)")
    end

    info_text = info_text .. string.format(
        "\n\n%s: %s\n%s: %s\n%s: %s",
        _("Context"), Editor.contextName(prompt.context),
        _("Source"), source_text,
        _("Status"), prompt.enabled and _("Enabled") or _("Disabled")
    )

    if prompt.local_handler then
        -- Local handler actions bypass the chat pipeline — skip chat flags, AI
        -- settings and prompt sections. local_note lets an action say what it
        -- actually does (image_gen DOES make an API call — the generic line
        -- was misleading, device 2026-08-13)
        info_text = info_text .. "\n\n"
            .. (prompt.local_note or _("This is a local action: no AI call is made."))
        if prompt.id == "image_gen" or prompt.id == "image_words" then
            -- The REAL prompt template, rendered through the live builder with
            -- the current framing toggles — display can never drift from wire
            local ImageGenerator = require("koassistant.images.image_generator")
            local own_words = prompt.id == "image_words"
            info_text = info_text .. "\n\n" .. _("─── Image Prompt ───")
                .. "\n" .. (own_words and ImageGenerator.wordsTemplateText(features)
                    or ImageGenerator.promptTemplateText(features))
                .. "\n\n" .. (own_words and _("The lines about the book are there only when you ask from a book.")
                    or _("Book title/author and surrounding text are included only when available for the request."))
        end
    else
        -- Flags section (grouped together)
        info_text = info_text .. "\n\n" .. _("─── Flags ───")

        -- Skip language/domain
        local skip_lang_text = prompt.skip_language_instruction and _("Yes") or _("No")
        -- An action that names no domain takes the book's first, then the
        -- global one (buildUnifiedRequestConfig): never plain "Global" (B915)
        local domain_text
        if prompt.skip_domain or prompt.domain then
            domain_text = Editor.domainText(prompt, features)
        else
            domain_text = _("Follows the book's, then the global one")
        end
        info_text = info_text .. "\n" .. _("Skip Language") .. ": " .. skip_lang_text
        info_text = info_text .. "\n" .. _("Domain") .. ": " .. domain_text

        -- Per-book Background gate — shown resolved, so the read-through on Domain is
        -- visible rather than a surprise (book_background_plan.md §3)
        local background_text
        if prompt.skip_background == true then
            background_text = _("Never")
        elseif prompt.skip_background == false then
            background_text = _("Always")
        elseif prompt.skip_domain then
            background_text = _("No (follows Domain)")
        else
            background_text = _("Yes (follows Domain)")
        end
        info_text = info_text .. "\n" .. _("Book Background") .. ": " .. background_text

        -- Include book info (for highlight contexts)
        if Constants.contextIncludes(prompt.context, "highlight") then
            local book_context_text = prompt.include_book_context and _("Yes") or _("No")
            info_text = info_text .. "\n" .. _("Include Book Info") .. ": " .. book_context_text
        end
        -- Takes the Quick preset (R6, 2026-10-20); never an action that saves a result
        local quick_text
        if require("koassistant.request.run_options").isModelOnly(prompt) then
            quick_text = _("Never (it saves a result)")
        else
            quick_text = prompt.accept_quick_answer == true and _("Yes") or _("No")
        end
        info_text = info_text .. "\n" .. _("Takes the Quick preset") .. ": " .. quick_text
        -- What a tap on a passage's action takes of the text (B974, B202): it
        -- asks, or what the reader keeps for it (the action's long-press menu)
        local KeptSource = require("koassistant.ui.kept_source")
        if KeptSource.applies(prompt) then
            info_text = info_text .. "\n" .. _("Scope and source") .. ": " .. KeptSource.labelHere(self.plugin, prompt)
        end

        -- Book text extraction (for contexts that can run in reading mode)
        -- Note: Lightweight data (progress, highlights, annotations, stats) is always available
        if Editor.canReadBookText(prompt) then
            local book_text_status = prompt.use_book_text and _("Yes") or _("No")
            info_text = info_text .. "\n" .. _("Allow text extraction") .. ": " .. book_text_status
        end

        -- Web search override
        local web_search_text
        if prompt.enable_web_search == true then
            web_search_text = _("Always")
        elseif prompt.enable_web_search == false then
            web_search_text = _("Never")
        else
            -- (the order of the request's own layers: the chat's chip, the
            -- book's value, the global setting; B915: it read "Global")
            web_search_text = _("Follows the Web chip, then the book's setting, then the global one")
        end
        info_text = info_text .. "\n" .. _("Web Search") .. ": " .. web_search_text

        -- AI Settings section
        info_text = info_text .. "\n\n" .. _("─── AI Settings ───")
        info_text = info_text .. "\n" .. _("Temperature") .. ": " .. temp_text
        -- The action's own cap on the answer's length (a handler never sends
        -- more than the model takes: clampMaxTokens)
        local max_tokens = tonumber(prompt.max_tokens)
            or (type(prompt.api_params) == "table" and tonumber(prompt.api_params.max_tokens)) or nil
        if max_tokens then
            info_text = info_text .. "\n" .. _("Max tokens") .. ": "
                .. T(_("%1 (or the model's limit, if lower)"), max_tokens)
        end
        info_text = info_text .. "\n" .. _("Reasoning") .. ": " .. thinking_text
        info_text = info_text .. "\n" .. _("Provider/Model") .. ": " .. provider_text .. " / " .. model_text
        info_text = info_text .. "\n" .. _("AI Behavior") .. ": " .. behavior_text

        -- Prompt section (at the end since it's longest)
        info_text = info_text .. "\n\n" .. _("─── Action Prompt ───") .. "\n" .. (prompt_text or _("(None)"))

    end

    local buttons = {}

    -- Duplicate button (reused across source types)
    local duplicate_btn
    if self.plugin.action_service and not prompt.no_duplicate then
        duplicate_btn = {
            text = _("Duplicate"),
            callback = function()
                UIManager:close(self.details_dialog)
                self:duplicateAction(prompt)
            end,
        }
    end

    -- Top rows: Edit/Quick Edit + Duplicate (or Delete for UI-created)
    if prompt.source == "ui" then
        -- Row 1: [Quick Edit] [Duplicate]
        local row = {
            {
                text = _("Quick Edit"),
                callback = function()
                    if self.details_dialog then
                        UIManager:close(self.details_dialog)
                    end
                    self:showCustomQuickSettings(prompt)
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
    elseif prompt.source == "config" then
        -- Row 1: [Edit file] [Duplicate]
        local row = {
            {
                text = _("Edit file"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("This action is defined in custom_actions.lua.\nPlease edit that file directly to modify it."),
                    })
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
    elseif prompt.source == "builtin" and not prompt.local_handler then
        -- Row 1: [Edit Settings] [Duplicate]
        local row = {
            {
                text = _("Edit Settings"),
                callback = function()
                    if self.details_dialog then
                        UIManager:close(self.details_dialog)
                    end
                    self:showBuiltinSettingsEditor(prompt)
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
        -- Optional: [Reset to Default] row if overrides exist
        if prompt.has_override then
            table.insert(buttons, {
                {
                    text = _("Reset to Default"),
                    callback = function()
                        UIManager:show(ConfirmBox:new{
                            text = _("Reset this action to default settings?"),
                            ok_callback = function()
                                self:resetBuiltinOverride(prompt)
                                if self.details_dialog then
                                    UIManager:close(self.details_dialog)
                                end
                                self:refreshMenu()
                            end,
                        })
                    end,
                },
            })
        end
    elseif duplicate_btn then
        -- Other sources (e.g., builtin local_handler): just Duplicate
        table.insert(buttons, { duplicate_btn })
    end

    -- Collect menu/toggle buttons, then pair them 2 per row to save space
    local toggle_buttons = {}
    local is_highlight_context = Constants.contextIncludes(prompt.context, "highlight")
    local requires_input = prompt.id == "ask" or (prompt_text and prompt_text:find("{user_input}"))

    -- Highlight menu toggle (a button of one of the two lists alone has no
    -- place in the other)
    if is_highlight_context and not requires_input and not prompt.popup_only and self.plugin.action_service then
        local in_menu = self.plugin.action_service:isInHighlightMenu(prompt.id)
        table.insert(toggle_buttons, {
            text = in_menu and _("✓ Highlight Menu") or _("+ Highlight Menu"),
            callback = function()
                local now_in_menu = self.plugin.action_service:toggleHighlightMenuAction(prompt.id)
                UIManager:close(self.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = now_in_menu
                        and _("Added to highlight menu.\nTakes effect the next time the menu opens.")
                        or _("Removed from highlight menu.\nTakes effect the next time the menu opens."),
                    timeout = 3,
                })
            end,
        })
    end

    -- Dictionary popup toggle
    if is_highlight_context and not requires_input and not prompt.menu_only and self.plugin.action_service then
        local in_popup = self.plugin.action_service:isInDictionaryPopup(prompt.id)
        table.insert(toggle_buttons, {
            text = in_popup and _("✓ Dict. Popup") or _("+ Dict. Popup"),
            callback = function()
                local now_in_popup = self.plugin.action_service:toggleDictionaryPopupAction(prompt.id)
                UIManager:close(self.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = now_in_popup and _("Added to dictionary popup.") or _("Removed from dictionary popup."),
                    timeout = 2,
                })
            end,
        })
    end

    -- Quick Actions toggle (an action that works in a book)
    local is_book_eligible = Constants.contextIncludes(prompt.context, "book")
    if is_book_eligible and prompt.enabled and self.plugin.action_service then
        local in_quick_actions = self.plugin.action_service:isInQuickActions(prompt.id)
        table.insert(toggle_buttons, {
            text = in_quick_actions and _("✓ Quick Actions") or _("+ Quick Actions"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleQuickAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_quick_actions
                        and _("Removed from Quick Actions.")
                        or _("Added to Quick Actions."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Input Dialog toggle (book and highlight contexts)
    if self.plugin.action_service then
        local input_ctx = ActionService.getInputContextForAction(prompt)
        if input_ctx and prompt.enabled then
            local in_input = self.plugin.action_service:isInInput(input_ctx, prompt.id)
            table.insert(toggle_buttons, {
                text = in_input and _("✓ Input Dialog") or _("+ Input Dialog"),
                callback = function()
                    local self_ref = self
                    self.plugin.action_service:toggleInputAction(input_ctx, prompt.id)
                    UIManager:close(self_ref.details_dialog)
                    UIManager:show(InfoMessage:new{
                        text = in_input
                            and _("Removed from input dialog.")
                            or _("Added to input dialog."),
                        timeout = 2,
                    })
                    self_ref:refreshMenu()
                end,
            })
        end
    end

    -- General Input toggle (an action that works in a general chat)
    if Constants.contextIncludes(prompt.context, "general") and prompt.enabled and self.plugin.action_service then
        local in_general_menu = self.plugin.action_service:isInGeneralMenu(prompt.id)
        table.insert(toggle_buttons, {
            text = in_general_menu and _("✓ General Input") or _("+ General Input"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleGeneralMenuAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_general_menu
                        and _("Removed from general input dialog.")
                        or _("Added to general input dialog."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- File Browser toggle (book-context, non-reading actions)
    if is_book_eligible and prompt.enabled and not Actions.requiresOpenBook(prompt) and self.plugin.action_service then
        local in_file_browser = self.plugin.action_service:isInFileBrowser(prompt.id)
        table.insert(toggle_buttons, {
            text = in_file_browser and _("✓ File Browser") or _("+ File Browser"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleFileBrowserAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_file_browser
                        and _("Removed from file browser.")
                        or _("Added to file browser."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Gesture menu toggle (last among feature toggles)
    if self:isGestureCompatibleContext(prompt.context) and prompt.enabled then
        local in_gesture = self:isGestureEnabled(prompt)
        table.insert(toggle_buttons, {
            text = in_gesture and _("✓ Gesture Menu") or _("+ Gesture Menu"),
            callback = function()
                local self_ref = self
                self_ref:setGestureEnabled(prompt, not in_gesture)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_gesture
                        and _("Removed from gesture menu.\nRestart KOReader to apply.")
                        or _("Added to gesture menu.\nRestart KOReader to apply."),
                    timeout = 3,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Pair toggle buttons into rows of 2
    for i = 1, #toggle_buttons, 2 do
        if toggle_buttons[i + 1] then
            table.insert(buttons, { toggle_buttons[i], toggle_buttons[i + 1] })
        else
            table.insert(buttons, { toggle_buttons[i] })
        end
    end

    -- Delete button at the bottom for UI-created actions
    if prompt.source == "ui" then
        table.insert(buttons, {
            {
                text = _("Delete"),
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete this action?"),
                        ok_callback = function()
                            self:deletePrompt(prompt)
                            if self.details_dialog then
                                UIManager:close(self.details_dialog)
                            end
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        })
    end

    self.details_dialog = TextViewer:new{
        title = _("Action Details"),
        text = info_text,
        buttons_table = buttons,
        width = self.width * 0.9,
        height = self.height * 0.8,
    }
    UIManager:show(self.details_dialog)
end

-- Duplicate an action and save immediately as a new custom action
function PromptsManager:duplicateAction(action)
    local service = self.plugin.action_service
    if not service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
        })
        return
    end

    local record = service:createDuplicateAction(action)
    service:addUserAction(record)
    UIManager:show(InfoMessage:new{
        text = T(_("Created: %1"), record.text),
        timeout = 2,
    })

    -- Refresh in-place (preserves current page)
    self:refreshMenu()
end

-- ============================================================
-- The editors of an action (action_editor.lua)
-- ============================================================

--- A new action (nil), or an own one, in three steps.
function PromptsManager:showPromptEditor(action)
    return actionEditor().open(self, "wizard", action)
end

--- Quick Edit: an own action's settings on one screen.
function PromptsManager:showCustomQuickSettings(action)
    return actionEditor().open(self, "quick", action)
end

--- A built-in action's settings.
function PromptsManager:showBuiltinSettingsEditor(action)
    return actionEditor().open(self, "builtin", action)
end

--- A built-in as it ships: the reader's edits of it go.
function PromptsManager:resetBuiltinOverride(action)
    self.plugin.action_service:setBuiltinEdits(action, nil)
    UIManager:show(InfoMessage:new{
        text = _("Settings reset to default"),
    })
end

function PromptsManager:deletePrompt(prompt)
    if self.plugin.action_service and prompt.source == "ui" then
        -- The action tapped, by its id (B576): never the last one of that
        -- name, and the others keep their ids, so nothing of theirs moves
        local gone = prompt.id
        local removed, dropped = self.plugin.action_service:deleteUserAction(gone)
        if not removed then return end
        -- a bypass that pointed at it is cleared (B610): the fallback
        -- would run KOReader's dictionary or menu with a one-line notice
        local f = self.plugin.settings:readSetting("features") or {}
        local cleared = false
        for _idx, key in ipairs({ "dictionary_bypass_action", "highlight_bypass_action" }) do
            if f[key] == gone then
                f[key] = nil
                cleared = true
            end
        end
        if cleared then
            self.plugin.settings:saveSetting("features", f)
            self.plugin.settings:flush()
        end
        -- Its gestures go with it (B609): the gesture-menu entries
        -- (dropped above) and KOReader's own bindings to its dispatcher
        -- ids, which would otherwise read "Unknown item"
        local gestures = 0
        local GesturePicker = require("koassistant.ui.gesture_picker")
        for _idx, key in ipairs(dropped or {}) do
            local context = key:match("^([^:]+):")
            if context then
                gestures = gestures + GesturePicker.forget(self.plugin,
                    "koassistant_action_" .. context .. "_" .. gone)
            end
        end
        UIManager:show(InfoMessage:new{
            text = gestures > 0 and _("Action deleted, with its gestures.")
                or _("Action deleted successfully"),
        })
    end
end

-- Sorting menus should NOT auto-close on item tap.
-- KOReader's Menu:onMenuSelect() calls close_callback after each tap,
-- which is wrong for multi-toggle sorting managers. Override to skip that.
local function _sortingMenuOnSelect(this, item)
    if item.sub_item_table == nil then
        if item.select_enabled == false then return true end
        if item.select_enabled_func and not item.select_enabled_func() then return true end
        this:onMenuChoice(item)
    else
        item.table.title = this.title
        table.insert(this.item_table_stack, this.item_table)
        this:switchItemTable(item.text, item.sub_item_table)
    end
    return true
end

-- ============================================================
-- Shared anchored hamburger menu helpers
-- ============================================================

-- Show an anchored dropdown menu at the hamburger button of the given menu widget
function PromptsManager:_showAnchoredMenu(menu_widget, buttons)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    self._anchored_menu = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return menu_widget.title_bar.left_button.image.dimen, true
        end,
    }
    UIManager:show(self._anchored_menu)
end

-- Smooth cross-navigation: close anchored menu + current window, open target in nextTick.
-- A list of buttons opened from one of our windows has something to do when
-- the reader leaves the lists (`koa_leave`: the window shows its new row): the
-- next list of buttons takes it along (`hands_on`), any other list ends it here
function PromptsManager:_navigateToManager(from_field, show_fn, hands_on)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    local menu_to_close = self[from_field]
    self[from_field] = nil
    UIManager:nextTick(function()
        if menu_to_close then UIManager:close(menu_to_close) end
        local leave = menu_to_close and menu_to_close.koa_leave
        if leave and not hands_on then
            leave()
            leave = nil
        end
        show_fn(leave)
    end)
end

-- Build a single navigation button row for an anchored menu
function PromptsManager:_makeNavButton(text, from_field, show_fn, hands_on)
    return {
        { text = text, align = "left", callback = function()
            self:_navigateToManager(from_field, show_fn, hands_on)
        end },
    }
end

-- Full nav loop for the ordering managers' hamburgers (A7b): every manager
-- lists ALL the others, skipping itself via from_field — the QS/QA panel
-- managers used to be islands that only linked each other. Input Dialog
-- Actions joined the carousel in the A9 follow-up 2026-08-17 (maintainer:
-- it was gear-only): the row opens a small context chooser since the
-- managers themselves need a context argument.
function PromptsManager:_managerNavButtons(from)
    local self_ref = self
    -- Grouped by surface family (maintainer picks 2026-08-13): the action
    -- library | reader popups | our own windows (what the input window offers,
    -- its toolbar, the buttons under an answer) | the panels (QA Panel Actions
    -- IS the QA panel's action list, so it sits beside its utilities) | file
    -- browser. The empty {} rows render as ButtonTable's double-rule group
    -- breaks; " →" marks navigate-away rows. The CURRENT manager stays in its
    -- place, greyed and without the arrow — every hamburger shows the
    -- identical carousel, so row positions are memorizable. A trailing {}
    -- separates the carousel from the view-local rows (Reset etc.) that every
    -- call site appends.
    local destinations = {
        { group = 1, field = "prompts_menu", label = _("Manage Actions"), show = function() self_ref:showPromptsMenu() end },
        { group = 2, field = "highlight_menu_manager", label = _("Highlight Menu"), show = function() self_ref:showHighlightMenuManager() end },
        { group = 2, field = "dictionary_popup_menu", label = _("Dictionary Popup"), show = function() self_ref:showDictionaryPopupManager() end },
        { group = 2, field = "selection_menu_manager", label = _("Selection Menu"), show = function() self_ref:showSelectionMenuManager() end },
        { group = 3, label = _("Input Dialog Actions"), choose = function() self_ref:showInputActionsChooser({ anchor_field = from }) end },
        { group = 3, field = "toolbar_buttons_menu", label = _("Toolbar Buttons"), hands_on = true,
          show = function(leave) self_ref:showToolbarButtonsManager(leave) end },
        { group = 3, label = _("Window Buttons"), choose = function() self_ref:showWindowButtonsChooser({ anchor_field = from }) end },
        { group = 4, field = "quick_actions_menu", label = _("QA Panel Actions"), show = function() self_ref:showQuickActionsManager() end },
        { group = 4, field = "qa_utilities_menu", label = _("QA Panel Utilities"), show = function() self_ref:showQaUtilitiesManager() end },
        { group = 4, field = "qs_items_menu", label = _("QS Panel Items"), show = function() self_ref:showQsItemsManager() end },
        { group = 5, field = "file_browser_menu", label = _("File Browser Items"), show = function() self_ref:showFileBrowserActionsManager() end },
    }
    local buttons = {}
    local last_group
    for _idx, dest in ipairs(destinations) do
        if last_group and dest.group ~= last_group then
            table.insert(buttons, {})
        end
        last_group = dest.group
        if dest.choose then
            -- Input Dialog Actions and Window Buttons are FAMILIES, not one
            -- manager (rounds 2+3 2026-08-17): from EVERY carousel — their own
            -- managers' included — the row opens the family's chooser as a
            -- submenu anchored at the current manager's hamburger, and
            -- navigation happens only once one is picked (tap-outside leaves
            -- the host manager open; the old path closed the host first and
            -- left a centered chooser floating over nothing). The chooser
            -- greys the one that is open.
            table.insert(buttons, {
                { text = dest.label .. " →", align = "left", callback = dest.choose },
            })
        elseif dest.field == from then
            table.insert(buttons, {
                { text = dest.label, align = "left", enabled = false,
                  callback = function() end },
            })
        else
            table.insert(buttons, self:_makeNavButton(dest.label .. " →", from, dest.show, dest.hands_on))
        end
    end
    table.insert(buttons, {})
    return buttons
end

-- Confirm and execute a reset action, then reopen the manager via nextTick
function PromptsManager:_confirmAndReset(confirm_text, reset_fn, menu_field, reshow_fn)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    UIManager:show(ConfirmBox:new{
        text = confirm_text,
        ok_callback = function()
            reset_fn()
            local menu_to_close = self[menu_field]
            self[menu_field] = nil
            UIManager:nextTick(function()
                if menu_to_close then UIManager:close(menu_to_close) end
                reshow_fn()
            end)
        end,
    })
end

-- ============================================================
-- Highlight Menu Actions Manager
-- ============================================================

function PromptsManager:_buildHighlightMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllHighlightActionsWithMenuState()
    local menu_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in menu | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_menu then menu_count = menu_count + 1 end
        local prefix = item.in_menu and "✓ " or "  "
        local position = item.in_menu and string.format("[%d] ", item.menu_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_menu = item.in_menu,
            menu_position = item.menu_position,
            bold = (item.in_menu and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleHighlightMenuAction(action.id)
                UIManager:nextTick(function() self:_refreshHighlightMenu() end)
            end,
        })
    end
    return menu_items, menu_count
end

function PromptsManager:_refreshHighlightMenu(bold_id)
    if not self.highlight_menu_manager then return end
    local menu_items, menu_count = self:_buildHighlightMenuItems(bold_id)
    self.highlight_menu_manager:switchItemTable(
        T(_("Highlight Menu (%1 enabled)"), menu_count), menu_items, -1)
end

--- @param on_close function|nil  the screen it was opened from comes back
function PromptsManager:showHighlightMenuManager(on_close)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllHighlightActionsWithMenuState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No highlight actions available.") })
        return
    end

    local menu_items, menu_count = self:_buildHighlightMenuItems()
    local self_ref = self
    self.highlight_menu_manager = Menu:new{
        title = T(_("Highlight Menu (%1 enabled)"), menu_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "highlight_menu_manager"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset highlight menu actions to defaults?\n\nThis restores the default ordering and selection.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetHighlightMenuActions() end,
                        from, function() self_ref:showHighlightMenuManager(on_close) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.highlight_menu_manager, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        close_callback = on_close,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_menu then
                    self_ref:_refreshHighlightMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveHighlightMenuAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllHighlightActionsWithMenuState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_menu then
                                total = total + 1
                                if a.action.id == target_id then pos = a.menu_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshHighlightMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshHighlightMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshHighlightMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to add to highlight menu.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
    }
    self.highlight_menu_manager.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.highlight_menu_manager)
end

-- ============================================================
-- Selection Menu Actions Manager (B824): the action rows of the menu that
-- text selected inside a window gets. The highlight menu manager's shape,
-- with one row more: until the reader changes the list it follows the
-- Minimal Popup's actions (Translate first), and that row says so and takes
-- the list back to following.
-- ============================================================

function PromptsManager:_buildSelectionMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions, following = self.plugin.action_service:getAllHighlightActionsWithSelectionMenuState()
    local menu_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in menu | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })
    -- What the list follows (B904): the Minimal Popup's actions (as shipped),
    -- the highlight menu's, or neither row ticked: the menu's own list
    local function followRow(which, text)
        table.insert(menu_items, {
            text = (following == which and "✓ " or "  ") .. text,
            follow_row = which,
            callback = function()
                if following == which then
                    -- the same rows, as the reader's own list from here on
                    local list = self.plugin.action_service:getSelectionMenuActions()
                    self.plugin.action_service:setSelectionMenuActions(list)
                    self:_selectionMenuChanged()
                else
                    self:_followForSelectionMenu(which)
                end
            end,
        })
    end
    followRow("popup", _("Follow the Minimal Popup's actions"))
    followRow("highlight", _("Follow the highlight menu's actions"))

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_menu then menu_count = menu_count + 1 end
        local prefix = item.in_menu and "✓ " or "  "
        local position = item.in_menu and string.format("[%d] ", item.menu_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end
        -- "Chat/Action" is a row of the menu, no action: it opens the
        -- input window on the selection. Its tick is its own switch.
        local name = action.menu_row and _("Chat/Action")
            or (ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action))
        if action.menu_row then action.text = name end

        table.insert(menu_items, {
            text = prefix .. position .. name,
            action = action,
            in_menu = item.in_menu,
            menu_position = item.menu_position,
            bold = (item.in_menu and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleSelectionMenuAction(action.id)
                self:_selectionMenuChanged()
            end,
        })
    end
    return menu_items, menu_count
end

-- After a write: the plugin's configuration follows, the list is drawn again
function PromptsManager:_selectionMenuChanged(bold_id)
    if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
    UIManager:nextTick(function() self:_refreshSelectionMenu(bold_id) end)
end

-- A tap on a follow row that is not ticked (B904). Where the reader has a
-- list or an order of their own for this menu it goes, so it asks first;
-- from one followed list to the other with nothing of theirs to drop, it
-- switches at once.
function PromptsManager:_followForSelectionMenu(which)
    local service = self.plugin.action_service
    local features = self.plugin.settings:readSetting("features") or {}
    local _list, following = service:getSelectionMenuActions()
    if following and type(features.selection_menu_order) ~= "table" then
        service:setSelectionMenuFollows(which)
        self:_selectionMenuChanged()
        return
    end
    if which ~= "highlight" then return self:_followPopupForSelectionMenu() end
    local self_ref = self
    self:_confirmAndReset(
        _("Follow the highlight menu's actions?\n\nThe selection menu then offers the highlight menu's actions in its order, whatever that list holds. Your own selection and order for this menu are dropped."),
        function()
            service:setSelectionMenuFollows("highlight")
            if self_ref.plugin.updateConfigFromSettings then self_ref.plugin:updateConfigFromSettings() end
        end,
        "selection_menu_manager", function() self_ref:showSelectionMenuManager() end)
end

-- Back to following the Minimal Popup's actions: the reader's own list and
-- its order go, so it asks first
function PromptsManager:_followPopupForSelectionMenu()
    local self_ref = self
    self:_confirmAndReset(
        _("Follow the Minimal Popup's actions again?\n\nThe selection menu then offers Translate and the actions of the Minimal Popup's list, whatever that list holds. Your own selection and order for this menu are dropped."),
        function()
            self_ref.plugin.action_service:setSelectionMenuActions(nil)
            if self_ref.plugin.updateConfigFromSettings then self_ref.plugin:updateConfigFromSettings() end
        end,
        "selection_menu_manager", function() self_ref:showSelectionMenuManager() end)
end

function PromptsManager:_refreshSelectionMenu(bold_id)
    if not self.selection_menu_manager then return end
    local menu_items, menu_count = self:_buildSelectionMenuItems(bold_id)
    self.selection_menu_manager:switchItemTable(
        T(_("Selection Menu (%1 enabled)"), menu_count), menu_items, -1)
end

function PromptsManager:showSelectionMenuManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local menu_items, menu_count = self:_buildSelectionMenuItems()
    local self_ref = self
    self.selection_menu_manager = Menu:new{
        title = T(_("Selection Menu (%1 enabled)"), menu_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "selection_menu_manager"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_followPopupForSelectionMenu()
                end }})
            self_ref:_showAnchoredMenu(self_ref.selection_menu_manager, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if not menu_item then return end
            if menu_item.follow_row then
                UIManager:show(InfoMessage:new{
                    text = menu_item.follow_row == "highlight"
                        and _("While this is ticked, the selection menu offers the highlight menu's actions in its order, whatever that list holds. Left out: Switch model and the other buttons that are no actions, Generate Image and actions that need something typed. Look up in X-Ray keeps its own row in this menu. Moving a row keeps it ticked: the order is yours. Adding or removing an action makes the list this menu's own.")
                        or _("While this is ticked, the selection menu offers Translate and whatever the Minimal Popup's own list holds. Moving a row keeps it ticked: the order is yours. Adding or removing an action makes the list this menu's own."),
                })
                return
            end
            if not menu_item.action then return end
            if menu_item.in_menu then
                self_ref:_refreshSelectionMenu(menu_item.action.id)
                local service = self_ref.plugin.action_service
                local move_fn = function(id, dir)
                    service:moveSelectionMenuAction(id, dir)
                    if self_ref.plugin.updateConfigFromSettings then self_ref.plugin:updateConfigFromSettings() end
                end
                local function find_pos(target_id)
                    local total, pos = 0, nil
                    for _i, a in ipairs((service:getAllHighlightActionsWithSelectionMenuState())) do
                        if a.in_menu then
                            total = total + 1
                            if a.action.id == target_id then pos = a.menu_position end
                        end
                    end
                    return pos, total
                end
                local function reshow(moved_id)
                    self_ref:_refreshSelectionMenu(moved_id)
                    local pos, total = find_pos(moved_id)
                    if pos then
                        self_ref:showOrderItemOptions(moved_id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshSelectionMenu() end)
                    end
                end
                local pos, total = find_pos(menu_item.action.id)
                if pos then
                    self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                        move_fn, reshow, function() self_ref:_refreshSelectionMenu() end)
                end
            else
                if menu_item.action.menu_row then
                    UIManager:show(InfoMessage:new{
                        text = _("Chat/Action\n\nOpens the input window on the selected text: type a question or pick an action. The chat is saved with the book the window belongs to.\n\nTap to add it to the selection menu."),
                        timeout = 5,
                    })
                    return
                end
                UIManager:show(InfoMessage:new{
                    text = string.format("%s\n\nSource: %s\n\nTap to add to the selection menu.",
                        menu_item.action.text or menu_item.action.id,
                        menu_item.action.source or "builtin"),
                    timeout = 3,
                })
            end
        end,
    }
    UIManager:show(self.selection_menu_manager)
end

-- ============================================================
-- Quick Actions Panel Manager
-- ============================================================

function PromptsManager:_buildQuickActionsItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllBookActionsWithQuickActionsState()
    local quick_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in panel | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_quick_actions then quick_count = quick_count + 1 end
        local prefix = item.in_quick_actions and "✓ " or "  "
        local position = item.in_quick_actions and string.format("[%d] ", item.quick_actions_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_quick_actions = item.in_quick_actions,
            quick_actions_position = item.quick_actions_position,
            bold = (item.in_quick_actions and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleQuickAction(action.id)
                UIManager:nextTick(function() self:_refreshQuickActionsMenu() end)
            end,
        })
    end
    return menu_items, quick_count
end

function PromptsManager:_refreshQuickActionsMenu(bold_id)
    if not self.quick_actions_menu then return end
    local menu_items, quick_count = self:_buildQuickActionsItems(bold_id)
    self.quick_actions_menu:switchItemTable(
        T(_("QA Panel Actions (%1 enabled)"), quick_count), menu_items, -1)
end

function PromptsManager:showQuickActionsManager(on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllBookActionsWithQuickActionsState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No book actions available.") })
        return
    end

    local menu_items, quick_count = self:_buildQuickActionsItems()
    local self_ref = self
    self.quick_actions_menu = Menu:new{
        title = T(_("QA Panel Actions (%1 enabled)"), quick_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "quick_actions_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset Quick Actions panel?\n\nThis restores the default actions shown in the Quick Actions menu.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetQuickActions() end,
                        from, function() self_ref:showQuickActionsManager(on_close_callback) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.quick_actions_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_quick_actions then
                    self_ref:_refreshQuickActionsMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveQuickAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllBookActionsWithQuickActionsState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_quick_actions then
                                total = total + 1
                                if a.action.id == target_id then pos = a.quick_actions_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshQuickActionsMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshQuickActionsMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshQuickActionsMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to add to Quick Actions panel.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
        close_callback = on_close_callback,
    }
    self.quick_actions_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.quick_actions_menu)
end

-- ============================================================
-- QA Utilities Manager
-- ============================================================

function PromptsManager:_buildQaUtilitiesItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local order = self.plugin.action_service:getQaUtilitiesOrder()
    local enabled_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = visible | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for pos, util_id in ipairs(order) do
        local enabled = features["qa_show_" .. util_id]
        if enabled == nil then
            for _i, u in ipairs(Constants.QUICK_ACTION_UTILITIES) do
                if u.id == util_id then enabled = u.default; break end
            end
        end
        if enabled then enabled_count = enabled_count + 1 end

        local prefix = enabled and "✓ " or "  "
        local position = string.format("[%d] ", pos)
        local display_text = Constants.getQuickActionUtilityText(util_id, _) or util_id

        table.insert(menu_items, {
            text = prefix .. position .. display_text,
            util_id = util_id,
            position = pos,
            enabled = enabled,
            bold = (util_id == bold_id),
            callback = function()
                local f = self.plugin.settings:readSetting("features") or {}
                f["qa_show_" .. util_id] = not enabled
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                UIManager:nextTick(function() self:_refreshQaUtilitiesMenu() end)
            end,
        })
    end
    return menu_items, enabled_count
end

function PromptsManager:_refreshQaUtilitiesMenu(bold_id)
    if not self.qa_utilities_menu then return end
    local menu_items, enabled_count = self:_buildQaUtilitiesItems(bold_id)
    self.qa_utilities_menu:switchItemTable(
        T(_("QA Panel Utilities (%1 visible)"), enabled_count), menu_items, -1)
end

function PromptsManager:showQaUtilitiesManager(restore_page, on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local menu_items, enabled_count = self:_buildQaUtilitiesItems()
    local self_ref = self
    self.qa_utilities_menu = Menu:new{
        title = T(_("QA Panel Utilities (%1 visible)"), enabled_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "qa_utilities_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset QA panel utilities to defaults?\n\nThis restores the default order and visibility of utility buttons."),
                        function() self_ref.plugin:resetQaUtilities() end,
                        from, function() self_ref:showQaUtilitiesManager(nil, on_close_callback) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.qa_utilities_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.util_id then
                self_ref:_refreshQaUtilitiesMenu(menu_item.util_id)
                local move_fn = function(id, dir) self_ref.plugin.action_service:moveQaUtility(id, dir) end
                local function reshow(moved_id)
                    self_ref:_refreshQaUtilitiesMenu(moved_id)
                    local new_order = self_ref.plugin.action_service:getQaUtilitiesOrder()
                    for i, id in ipairs(new_order) do
                        if id == moved_id then
                            self_ref:showOrderItemOptions(moved_id, i, #new_order,
                                move_fn, reshow, function() self_ref:_refreshQaUtilitiesMenu() end)
                            break
                        end
                    end
                end
                local cur_order = self_ref.plugin.action_service:getQaUtilitiesOrder()
                self_ref:showOrderItemOptions(
                    menu_item.util_id, menu_item.position, #cur_order,
                    move_fn, reshow, function() self_ref:_refreshQaUtilitiesMenu() end)
            end
        end,
        close_callback = on_close_callback,
    }
    self.qa_utilities_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.qa_utilities_menu)
    if restore_page and restore_page > 1 then
        self.qa_utilities_menu:onGotoPage(restore_page)
    end
end

-- ============================================================
-- QS Items Manager
-- ============================================================

-- Build the item table for QS Items Manager.
-- bold_id: optional item_id to render bold (currently being moved).
function PromptsManager:_buildQsMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local order = self.plugin.action_service:getQsItemsOrder()

    local enabled_count = 0
    local menu_items = {}

    -- Help text item
    table.insert(menu_items, {
        text = _("✓ = visible | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for pos, item_id in ipairs(order) do
        local enabled = features["qs_show_" .. item_id]
        if enabled == nil then enabled = true end
        if enabled then enabled_count = enabled_count + 1 end

        local prefix = enabled and "✓ " or "  "
        local position = string.format("[%d] ", pos)
        local display_text = Constants.getQsItemText(item_id, _)
        local dynamic = Constants.QS_DYNAMIC_ITEMS[item_id]
        if dynamic then
            display_text = display_text .. " " .. _("(dynamic)")
        end

        table.insert(menu_items, {
            text = prefix .. position .. display_text,
            item_id = item_id,
            position = pos,
            enabled = enabled,
            bold = (item_id == bold_id),
            callback = function()
                -- Toggle visibility
                local f = self.plugin.settings:readSetting("features") or {}
                f["qs_show_" .. item_id] = not enabled
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function()
                    self:_refreshQsItemsMenu()
                end)
            end,
        })
    end

    return menu_items, enabled_count
end

-- Refresh the QS Items menu in-place (no close/reopen).
-- bold_id: optional item_id to render bold.
function PromptsManager:_refreshQsItemsMenu(bold_id)
    if not self.qs_items_menu then return end
    local menu_items, enabled_count = self:_buildQsMenuItems(bold_id)
    -- itemnumber=-1 preserves current page (bypasses page-setting logic)
    self.qs_items_menu:switchItemTable(
        T(_("QS Panel Items (%1 visible)"), enabled_count),
        menu_items, -1)
end

function PromptsManager:showQsItemsManager(restore_page, on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
        })
        return
    end

    local menu_items, enabled_count = self:_buildQsMenuItems()

    local self_ref = self
    self.qs_items_menu = Menu:new{
        title = T(_("QS Panel Items (%1 visible)"), enabled_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "qs_items_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset QS panel items to defaults?\n\nThis restores the default order and visibility of Quick Settings items."),
                        function() self_ref.plugin:resetQsItems() end,
                        from, function() self_ref:showQsItemsManager(nil, on_close_callback) end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.qs_items_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.item_id then
                -- Bold the held item immediately
                self_ref:_refreshQsItemsMenu(menu_item.item_id)
                local current_order = self_ref.plugin.action_service:getQsItemsOrder()
                local move_fn = function(id, direction) self_ref.plugin.action_service:moveQsItem(id, direction) end
                local function reshow(moved_id)
                    self_ref:_refreshQsItemsMenu(moved_id)
                    local new_order = self_ref.plugin.action_service:getQsItemsOrder()
                    for i, id in ipairs(new_order) do
                        if id == moved_id then
                            self_ref:showOrderItemOptions(moved_id, i, #new_order,
                                move_fn, reshow, function() self_ref:_refreshQsItemsMenu() end)
                            break
                        end
                    end
                end
                local dismiss_fn = function() self_ref:_refreshQsItemsMenu() end
                self_ref:showOrderItemOptions(
                    menu_item.item_id, menu_item.position, #current_order,
                    move_fn, reshow, dismiss_fn)
            end
        end,
        close_callback = on_close_callback,
    }
    self.qs_items_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.qs_items_menu)
    if restore_page and restore_page > 1 then
        self.qs_items_menu:onGotoPage(restore_page)
    end
end

-- Shared hold options for ordered items — persistent ↑/↓ arrows.
-- No title, shrinks to fit. Tap outside to dismiss (calls dismiss_fn).
-- reshow_fn(item_id): refreshes parent menu in-place and re-shows this dialog.
-- dismiss_fn: called when user taps outside to close (e.g. unbold item).
-- extra: a manager's own rows under the arrows ({ { text, callback } }; a
-- tap closes this dialog, then runs the row), e.g. the Anki columns' Rename.
function PromptsManager:showOrderItemOptions(item_id, index, total, move_fn, reshow_fn, dismiss_fn, extra)
    if total <= 1 then return end

    local at_top = index <= 1
    local at_bottom = index >= total
    local buttons = { {
        {
            text = "\u{2191}",
            enabled = not at_top,
            callback = function()
                move_fn(item_id, "up")
                UIManager:close(self.order_options_dialog)
                reshow_fn(item_id)
            end,
        },
        {
            text = "\u{2193}",
            enabled = not at_bottom,
            callback = function()
                move_fn(item_id, "down")
                UIManager:close(self.order_options_dialog)
                reshow_fn(item_id)
            end,
        },
    } }
    for _idx, row in ipairs(extra or {}) do
        buttons[#buttons + 1] = { {
            text = row.text,
            callback = function()
                UIManager:close(self.order_options_dialog)
                row.callback()
            end,
        } }
    end
    self.order_options_dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        tap_close_callback = dismiss_fn,
    }
    UIManager:show(self.order_options_dialog)
end

-- ============================================================
-- Anki Columns Manager (B789)
-- ============================================================

-- The columns of the file for Anki (koassistant/chat/anki_export.lua): which
-- ones are in the file, in which order and under which names, one setup for
-- all books. A list like the panels' own: a tap ticks, a hold moves, and here
-- also names. Not one of the action menus, so its ☰ has no carousel.
function PromptsManager:_ankiColumns()
    local features = self.plugin.settings:readSetting("features") or {}
    return require("koassistant.chat.anki_export").columns(features)
end

function PromptsManager:_saveAnkiColumns(columns)
    local f = self.plugin.settings:readSetting("features") or {}
    f.anki_columns = require("koassistant.chat.anki_export").storedColumns(columns)
    -- the three names of the setting before the list are in the list now
    f.anki_column_names = nil
    self.plugin.settings:saveSetting("features", f)
    self.plugin.settings:flush()
    if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
end

function PromptsManager:_buildAnkiColumnItems(bold_id)
    local AnkiExport = require("koassistant.chat.anki_export")
    local columns = self:_ankiColumns()
    local in_file = 0
    local menu_items = { {
        text = _("✓ = in the file | Tap = toggle | Hold = move, rename"),
        dim = true,
        callback = function() end,
    } }
    for pos, column in ipairs(columns) do
        local position = ""
        if column.on then
            in_file = in_file + 1
            position = string.format("[%d] ", in_file)
        end
        table.insert(menu_items, {
            text = (column.on and "✓ " or "  ") .. position .. column.name,
            -- what the column holds, whatever it is called
            mandatory = AnkiExport.holds(column.id),
            mandatory_dim = true,
            column_id = column.id,
            position = pos,
            bold = (column.id == bold_id),
            callback = function()
                local changed, why = AnkiExport.toggled(self:_ankiColumns(), column.id)
                if not changed then
                    if why == "last" then
                        UIManager:show(InfoMessage:new{ text = _("The file needs at least one column."), timeout = 3 })
                    end
                    return
                end
                self:_saveAnkiColumns(changed)
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function() self:_refreshAnkiColumnsMenu() end)
            end,
        })
    end
    return menu_items, in_file, #columns
end

function PromptsManager:_refreshAnkiColumnsMenu(bold_id)
    if not self.anki_columns_menu then return end
    local menu_items, in_file = self:_buildAnkiColumnItems(bold_id)
    self.anki_columns_menu:switchItemTable(T(_("Anki Columns (%1 in the file)"), in_file), menu_items, -1)
end

-- A column's name: the box, with the name refused in it when the file cannot carry it
function PromptsManager:_renameAnkiColumn(column_id)
    local AnkiExport = require("koassistant.chat.anki_export")
    local self_ref = self
    local current, own
    for i, id in ipairs(AnkiExport.IDS) do
        if id == column_id then own = AnkiExport.COLUMNS[i] end
    end
    for _idx, column in ipairs(self:_ankiColumns()) do
        if column.id == column_id then current = column.name end
    end
    if not (current and own) then return end
    local function save(name)
        local changed, why = AnkiExport.renamed(self_ref:_ankiColumns(), column_id, name)
        if not changed then
            UIManager:show(InfoMessage:new{
                text = why == "twice" and _("Another column has this name. Each column needs a name of its own.")
                    or _("A name cannot be empty or hold a quotation mark."),
                timeout = 4,
            })
            return false
        end
        self_ref:_saveAnkiColumns(changed)
        return true
    end
    local dialog
    dialog = InputDialog:new{
        title = T(_("Column Name: %1"), own),
        description = T(_("This column holds %1. Give it the name of your note type's field and Anki fills that field with no mapping."), AnkiExport.holds(column_id)),
        input = current,
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                    self_ref:_refreshAnkiColumnsMenu()
                end,
            },
            {
                text = _("Default"),
                callback = function()
                    if save(own) then
                        UIManager:close(dialog)
                        self_ref:_refreshAnkiColumnsMenu()
                    end
                end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    if save(dialog:getInputText()) then
                        UIManager:close(dialog)
                        self_ref:_refreshAnkiColumnsMenu()
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function PromptsManager:showAnkiColumnsManager(on_close_callback)
    local menu_items, in_file = self:_buildAnkiColumnItems()
    local self_ref = self
    self.anki_columns_menu = Menu:new{
        title = T(_("Anki Columns (%1 in the file)"), in_file),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:_showAnchoredMenu(self_ref.anki_columns_menu, {
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset the Anki columns to defaults?\n\nThis restores the columns' own names, their order, and which ones are in the file."),
                        function() self_ref:_saveAnkiColumns(require("koassistant.chat.anki_export").columns({})) end,
                        "anki_columns_menu", function() self_ref:showAnkiColumnsManager(on_close_callback) end)
                end }},
            })
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if not (menu_item and menu_item.column_id) then return end
            local AnkiExport = require("koassistant.chat.anki_export")
            self_ref:_refreshAnkiColumnsMenu(menu_item.column_id)
            local move_fn = function(id, direction)
                self_ref:_saveAnkiColumns(AnkiExport.moved(self_ref:_ankiColumns(), id, direction))
            end
            local dismiss_fn = function() self_ref:_refreshAnkiColumnsMenu() end
            local function options(id)
                local columns = self_ref:_ankiColumns()
                for i, column in ipairs(columns) do
                    if column.id == id then
                        self_ref:showOrderItemOptions(id, i, #columns, move_fn, function(moved_id)
                            self_ref:_refreshAnkiColumnsMenu(moved_id)
                            options(moved_id)
                        end, dismiss_fn, {
                            { text = _("Rename…"), callback = function() self_ref:_renameAnkiColumn(id) end },
                        })
                        break
                    end
                end
            end
            options(menu_item.column_id)
        end,
        close_callback = on_close_callback,
    }
    self.anki_columns_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.anki_columns_menu)
end

-- ============================================================
-- Button List Managers (B943, B744)
-- ============================================================

-- A list that picks which of a surface's buttons stand on it and in which
-- order, one setup for all books. A list like the Anki columns': a tap
-- ticks, a hold moves. What is not ticked is a row of that surface's More….
-- ONE manager for every such list (an X-Ray entry's page, a window's row),
-- each a spec:
--   field        where the open list is kept on this manager (self[field])
--   title(n)     the list's title with n buttons ticked
--   help, foot   the grey first and last line (a string, or a function for
--                words that follow one of the list's own dials)
--   all()        every id the list can hold: the order of the unticked ones
--   ids()        the ticked ids in their order
--   save(ids)    stores them
--   words(id)    a button's name, and what it is for
--   locked       { [id] = why }: a tap on that row says why and changes nothing
--   tail         { [id] = true }: the buttons that close the list as shipped
--                (More…, Close); a newly ticked button goes before them
--   reset_text   the question before Reset to defaults
--   reset()      stores the list as shipped
--   dials()      the list's own settings, as rows under the buttons:
--                { { text = ..., hint = ..., callback = function() end } };
--                a tap runs the callback, then the list is drawn again
--   carousel     true = its ☰ has the rows that lead to the other lists of
--                what stands where (_managerNavButtons)
--   list         for that menu: which of several lists on one field this is

-- The ticked ids after a tap on one button's row: a ticked button leaves
-- the list, any other becomes its last, or the last before the buttons that
-- close the list (`tail`), one of those excepted
local function buttonListToggled(ids, id, tail)
    local out, was_on = {}, false
    for _idx, v in ipairs(ids) do
        if v == id then was_on = true else out[#out + 1] = v end
    end
    if not was_on then
        local at = #out + 1
        if tail and not tail[id] then
            while at > 1 and tail[out[at - 1]] do at = at - 1 end
        end
        table.insert(out, at, id)
    end
    return out
end

-- Those ids with one moved a place up or down
local function buttonListMoved(ids, id, direction)
    local out = {}
    for i, v in ipairs(ids) do out[i] = v end
    for i, v in ipairs(out) do
        if v == id then
            local j = direction == "up" and i - 1 or i + 1
            if out[j] then out[i], out[j] = out[j], out[i] end
            break
        end
    end
    return out
end

-- A spec's words: its own string, or what its function says now
local function buttonListWords(value)
    if type(value) == "function" then return value() end
    return value
end

function PromptsManager:_buildButtonListItems(spec, bold_id)
    local ids = spec.ids()
    local place = {}
    for pos, id in ipairs(ids) do place[id] = pos end
    local menu_items = { {
        text = buttonListWords(spec.help),
        dim = true,
        callback = function() end,
    } }
    local function line(id)
        local name, holds = spec.words(id)
        table.insert(menu_items, {
            text = (place[id] and string.format("✓ [%d] ", place[id]) or "  ") .. name,
            mandatory = holds,
            mandatory_dim = true,
            button_id = id,
            bold = (id == bold_id),
            callback = function()
                local why = spec.locked and spec.locked[id]
                if why then
                    UIManager:show(InfoMessage:new{ text = why, timeout = 4 })
                    return
                end
                spec.save(buttonListToggled(spec.ids(), id, spec.tail))
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function() self:_refreshButtonList(spec) end)
            end,
        })
    end
    -- the ticked buttons in their order, then the others
    for _idx, id in ipairs(ids) do line(id) end
    for _idx, id in ipairs(spec.all()) do
        if not place[id] then line(id) end
    end
    for _idx, dial in ipairs(spec.dials and spec.dials() or {}) do
        table.insert(menu_items, {
            text = dial.text,
            mandatory = dial.hint,
            mandatory_dim = true,
            callback = function()
                dial.callback()
                UIManager:nextTick(function() self:_refreshButtonList(spec) end)
            end,
        })
    end
    table.insert(menu_items, {
        text = buttonListWords(spec.foot),
        dim = true,
        callback = function() end,
    })
    return menu_items, #ids
end

function PromptsManager:_refreshButtonList(spec, bold_id)
    if not self[spec.field] then return end
    local menu_items, ticked = self:_buildButtonListItems(spec, bold_id)
    self[spec.field]:switchItemTable(spec.title(ticked), menu_items, -1)
end

function PromptsManager:showButtonListManager(spec, on_close_callback)
    local menu_items, ticked = self:_buildButtonListItems(spec)
    local self_ref = self
    self[spec.field] = Menu:new{
        title = spec.title(ticked),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local rows = spec.carousel and self_ref:_managerNavButtons(spec.field) or {}
            table.insert(rows, {{ text = _("Reset to defaults"), align = "left", callback = function()
                self_ref:_confirmAndReset(spec.reset_text, spec.reset, spec.field,
                    function() self_ref:showButtonListManager(spec, on_close_callback) end)
            end }})
            self_ref:_showAnchoredMenu(self_ref[spec.field], rows)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if not (menu_item and menu_item.button_id) then return end
            local function options(id)
                local ids = spec.ids()
                for i, v in ipairs(ids) do
                    if v == id then
                        self_ref:showOrderItemOptions(id, i, #ids, function(moved, direction)
                            spec.save(buttonListMoved(spec.ids(), moved, direction))
                        end, function(moved_id)
                            self_ref:_refreshButtonList(spec, moved_id)
                            options(moved_id)
                        end, function() self_ref:_refreshButtonList(spec) end)
                        break
                    end
                end
            end
            -- (a button that is not ticked has no place to move from, and
            -- one alone has nowhere to move)
            local ids = spec.ids()
            local ticked_now = false
            for _idx, v in ipairs(ids) do
                if v == menu_item.button_id then ticked_now = true end
            end
            if not ticked_now or #ids < 2 then return end
            self_ref:_refreshButtonList(spec, menu_item.button_id)
            options(menu_item.button_id)
        end,
        close_callback = on_close_callback,
        koa_leave = on_close_callback,
        koa_list = spec.list,
    }
    self[spec.field].onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self[spec.field])
end

-- Stores some of the reader's settings ({ [key] = value }) and hands them to
-- the running plugin. A cleared one is `false`: a key that is taken out of the
-- settings stays in the running plugin
function PromptsManager:_saveFeatures(values)
    local f = self.plugin.settings:readSetting("features") or {}
    for key, value in pairs(values) do f[key] = value end
    self.plugin.settings:saveSetting("features", f)
    self.plugin.settings:flush()
    if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
end

function PromptsManager:_saveFeature(key, value)
    self:_saveFeatures({ [key] = value })
end

-- A button's name on an X-Ray entry's page, and what it is for
local function entryButtonWords(id)
    if id == "connections" then return _("Connections"), _("who and what it is tied to") end
    if id == "appearances" then return _("Appearances"), _("chapter by chapter") end
    if id == "history" then return _("History"), _("the entry at each checkpoint") end
    if id == "chat" then return _("Chat about this"), _("ask about the entry") end
    if id == "wiki" then return _("AI Wiki"), _("a longer article") end
    if id == "illustrate" then return _("Illustrate"), _("a picture of the entry") end
    if id == "pictures" then return _("Pictures"), _("the pictures that show it") end
    if id == "highlights" then return _("Your highlights"), _("where you marked the name") end
    if id == "group" then return "→ " .. _("Group"), _("in the group's other books") end
    return tostring(id), ""
end

-- The buttons on an X-Ray entry's page (B943; Constants.xrayEntryButtons)
function PromptsManager:showEntryButtonsManager(on_close_callback)
    local self_ref = self
    self:showButtonListManager({
        field = "entry_buttons_menu",
        carousel = true,
        title = function(n) return T(_("Entry Page Buttons (%1 on the page)"), n) end,
        help = _("✓ = on the page | Tap = toggle | Hold = move | ☰ = navigate"),
        foot = _("What is not ticked is under More… on the page"),
        all = function() return Constants.XRAY_ENTRY_BUTTON_IDS end,
        ids = function()
            return Constants.xrayEntryButtons(self_ref.plugin.settings:readSetting("features") or {})
        end,
        save = function(ids) self_ref:_saveFeature("xray_entry_buttons", ids) end,
        words = entryButtonWords,
        reset_text = _("Reset the entry page's buttons to defaults?\n\nThis restores which buttons are on the page and their order."),
        reset = function() self_ref:_saveFeature("xray_entry_buttons", Constants.xrayEntryButtons({})) end,
    }, on_close_callback)
end

-- The buttons on a window's row (B744; koassistant/ui/window_buttons.lua):
-- the reader's picks stand on the row, as many as fit, and the rest are rows
-- of the window's More…. The list's own dials: Button Rows, one setting for
-- every window that knows a second row, Button Icons, one for all of them, and
-- for a window that goes without a row as shipped (the Minimal Popup) the
-- switch that gives it one.
-- @param list_name string a key of WindowButtons.LISTS
function PromptsManager:showWindowButtonsManager(list_name, on_close_callback)
    local WindowButtons = require("koassistant.ui.window_buttons")
    local list = WindowButtons.LISTS[list_name]
    local self_ref = self
    local function features() return self_ref.plugin.settings:readSetting("features") or {} end
    local function two() return WindowButtons.rowCount(features(), list_name) == 2 end
    local function icons() return WindowButtons.icons(features()) end
    -- The ticked buttons, and which of them a window shows on its row now:
    -- measured on the last such window (nil before one was built), so that a
    -- pick with no room says so on its line. `had` = the buttons that window
    -- has: a ticked one it lacks (Edit, seen from a recap) is not short of room
    local ticked, shown, had = {}, nil, nil
    local function read()
        local f = features()
        local ids = WindowButtons.picked(list_name, f)
        ticked = {}
        for _idx, id in ipairs(ids) do ticked[id] = true end
        shown, had = WindowButtons.onRow(list_name, f)
        return ids
    end
    self:showButtonListManager({
        field = "window_buttons_menu",
        list = list_name,
        carousel = true,
        title = function(n)
            if not shown then return T(_("%1 (%2 ticked)"), WindowButtons.listName(list_name), n) end
            local on_row = 0
            for id in pairs(ticked) do
                if shown[id] then on_row = on_row + 1 end
            end
            return T(two() and _("%1 (%2 on the rows)") or _("%1 (%2 on the row)"),
                WindowButtons.listName(list_name), on_row)
        end,
        help = function()
            return two() and _("✓ = on the rows | Tap = toggle | Hold = move | ☰ = navigate")
                or _("✓ = on the row | Tap = toggle | Hold = move | ☰ = navigate")
        end,
        foot = _("What is not ticked, or does not fit, is under More…"),
        all = function() return WindowButtons.listIds(list_name) end,
        ids = read,
        save = function(ids) self_ref:_saveFeature(list.key, ids) end,
        words = function(id)
            local name, what = WindowButtons.words(id)
            if shown and ticked[id] and had[id] and not shown[id] then
                what = WindowButtons.IN_GEAR[id] and _("no room: in the gear") or _("no room: under More…")
            end
            return WindowButtons.withIcon(id, name, icons()), what
        end,
        locked = { [WindowButtons.MORE] = _("More… stays: it holds every button that is not on the row.") },
        tail = { [WindowButtons.MORE] = true, close = true },
        reset_text = T(_("Reset %1 to defaults?\n\nThis restores which buttons are on the row and their order."),
            WindowButtons.listName(list_name)),
        -- (false, not the shipped list: as shipped follows Button Rows)
        reset = function() self_ref:_saveFeature(list.key, false) end,
        dials = function()
            local out = {}
            if list.shipped_two then
                out[1] = {
                    text = T(_("Button Rows: %1"), two() and _("Two") or _("One")),
                    hint = _("tap to change"),
                    callback = function() self_ref:_saveFeature("window_button_rows", two() and 1 or 2) end,
                }
            end
            if list.switch then
                local on = features()[list.switch] == true
                out[#out + 1] = {
                    text = T(_("Buttons in the Popup: %1"), on and _("On") or _("Off")),
                    hint = _("tap to change"),
                    callback = function() self_ref:_saveFeature(list.switch, not on) end,
                }
            end
            out[#out + 1] = {
                text = T(_("Button Icons: %1"), icons() and _("On") or _("Off")),
                hint = _("tap to change"),
                callback = function() self_ref:_saveFeature("window_button_icons", not icons()) end,
            }
            return out
        end,
    }, on_close_callback)
end

-- Which window's buttons, for the carousel: the lists above, and the X-Ray
-- entry page's. A submenu of the list it was opened from, whose own row is
-- greyed.
-- @param opts table { anchor_field = the list that is open }
function PromptsManager:showWindowButtonsChooser(opts)
    local WindowButtons = require("koassistant.ui.window_buttons")
    local self_ref = self
    local from = opts.anchor_field
    local host = self[from]
    local open_now = from == "entry_buttons_menu" and "entry" or from == "window_buttons_menu" and host.koa_list
    if self._anchored_menu then
        UIManager:close(self._anchored_menu)
        self._anchored_menu = nil
    end
    local chooser
    local rows = {}
    local function row(name, label, show)
        rows[#rows + 1] = { {
            text = label,
            align = "left",
            enabled = name ~= open_now,
            callback = function()
                UIManager:close(chooser)
                self_ref:_navigateToManager(from, show, true)
            end,
        } }
    end
    for _idx, name in ipairs(WindowButtons.ORDER) do
        row(name, WindowButtons.listName(name), function(leave) self_ref:showWindowButtonsManager(name, leave) end)
    end
    row("entry", _("Entry Page Buttons"), function(leave) self_ref:showEntryButtonsManager(leave) end)
    chooser = ButtonDialog:new{
        title = _("Window buttons for..."),
        buttons = rows,
        shrink_unneeded_width = true,
        anchor = function() return host.title_bar.left_button.image.dimen, true end,
    }
    UIManager:show(chooser)
end

-- A toolbar button's name, and what it is for
local function toolbarButtonWords(id)
    if id == "domain" then return _("Domain"), _("a field of knowledge") end
    if id == "web_search" then return _("Web search"), _("look things up online") end
    if id == "book_tools" then return _("Text search"), _("look things up in the text") end
    if id == "quick" then return _("Quick controls"), _("short and fast answers") end
    if id == "scope" then return _("Scope & context"), _("the text that goes along") end
    if id == "attach" then return _("Attach"), _("a notebook, a chat, a file…") end
    if id == "spoiler" then return _("Spoiler protection"), _("nothing past your page") end
    if id == Constants.TOOLBAR_SEND then return _("Send"), _("sends what you typed") end
    return tostring(id), ""
end

-- The toolbar's buttons (B744): the row under the box where the reader types,
-- the session chips and Send (Constants.resolveSessionChips). A list of its own
-- kind: a toolbar has no More…, so what is not ticked is not shown. The box a
-- reply is typed in has the same order (ChatGPTViewer.replyRows).
-- @param not_here table|nil { [id] = true }: the chips the window this list was
--   opened from has no use for, which their lines say
function PromptsManager:showToolbarButtonsManager(on_close_callback, not_here)
    local self_ref = self
    local function features() return self_ref.plugin.settings:readSetting("features") or {} end
    self:showButtonListManager({
        field = "toolbar_buttons_menu",
        carousel = true,
        title = function(n) return T(_("Toolbar Buttons (%1 shown)"), n) end,
        help = _("✓ = shown | Tap = toggle | Hold = move | ☰ = navigate"),
        foot = _("The Reply box has the same order, Send on the same side"),
        all = Constants.toolbarIds,
        ids = function()
            local f = features()
            return Constants.resolveSessionChips(f.session_chips, f._dismissed_session_chips)
        end,
        -- (the chips that are off are kept too: one that is in neither list is new
        -- to the reader and is shown)
        save = function(ids)
            local shown, off = {}, {}
            for _idx, id in ipairs(ids) do shown[id] = true end
            for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do
                if not shown[id] then off[#off + 1] = id end
            end
            self_ref:_saveFeatures({ session_chips = ids, _dismissed_session_chips = off })
        end,
        words = function(id)
            local name, what = toolbarButtonWords(id)
            local sign = Constants.SESSION_CHIP_SIGNS[id]
            if sign then name = Constants.getEmojiText(sign, name, features().enable_emoji_icons == true) end
            if not_here and not_here[id] then what = _("not in this window") end
            return name, what
        end,
        locked = { [Constants.TOOLBAR_SEND] = _("Send stays: it sends what you typed. Hold it to move it.") },
        tail = { [Constants.TOOLBAR_SEND] = true },
        reset_text = _("Reset the toolbar's buttons to defaults?\n\nThis restores which buttons are shown and their order."),
        reset = function() self_ref:_saveFeatures({ session_chips = false, _dismissed_session_chips = {} }) end,
    }, on_close_callback)
end

-- ============================================================
-- File Browser Actions Manager
-- ============================================================

-- The long-press popup's utility buttons (File Browser Items round,
-- 2026-08-13), in POPUP ORDER — the manager mirrors what the reader sees.
-- Each row toggles its features.* boolean (default true, read `~= false`) —
-- the SAME keys the Menus & Buttons ▸ File browser toggles write, so both
-- surfaces stay in sync by construction. `dynamic` = the button also has a
-- content condition (chats/artifacts exist), marked "(dynamic)" in the row;
-- Notebook is dynamic only while its require-existing modifier is on.
local FB_UTILITY_ITEMS = {
    { key = "show_chat_action_in_file_browser", label = function() return _("Chat/Action") end },
    { key = "show_notebook_in_file_browser", label = function() return _("Notebook") end,
      dynamic = function(f) return f.notebook_button_require_existing ~= false end },
    { key = "show_chat_history_in_file_browser", label = function() return _("Chat History") end,
      dynamic = function() return true end },
    { key = "show_artifacts_in_file_browser", label = function() return _("View Artifacts") end,
      dynamic = function() return true end },
    { key = "show_book_hub_in_file_browser",
      label = function() return require("koassistant.books.book_page").pageName() end },
    { key = "show_book_settings_in_file_browser", label = function() return _("Book Settings") end },
    -- (its popup is a folder's, not a book's)
    { key = "show_folder_buttons_in_file_browser", label = function() return _("Buttons for folders") end },
}

function PromptsManager:_buildFileBrowserItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllBookActionsWithFileBrowserState()
    local fb_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = shown | Tap = toggle | Hold = move (actions) | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    -- Utility buttons first — popup order (they precede the actions there too)
    for _idx, u in ipairs(FB_UTILITY_ITEMS) do
        local enabled_now = features[u.key] ~= false
        local text = (enabled_now and "✓ " or "  ") .. u.label()
        if u.dynamic and u.dynamic(features) then
            text = text .. " " .. _("(dynamic)")
        end
        table.insert(menu_items, {
            text = text,
            callback = function()
                local f = self.plugin.settings:readSetting("features") or {}
                -- off = explicit false; on = key absent (default true) — the
                -- schema toggles read the same path either way
                if f[u.key] == false then f[u.key] = nil else f[u.key] = false end
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                if self.plugin.updateConfigFromSettings then self.plugin:updateConfigFromSettings() end
                UIManager:nextTick(function() self:_refreshFileBrowserMenu() end)
            end,
        })
    end

    table.insert(menu_items, {
        text = _("Actions:"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_file_browser then fb_count = fb_count + 1 end
        local prefix = item.in_file_browser and "✓ " or "  "
        local position = item.in_file_browser and string.format("[%d] ", item.file_browser_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_file_browser = item.in_file_browser,
            file_browser_position = item.file_browser_position,
            bold = (item.in_file_browser and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleFileBrowserAction(action.id)
                UIManager:nextTick(function() self:_refreshFileBrowserMenu() end)
            end,
        })
    end
    return menu_items, fb_count
end

function PromptsManager:_refreshFileBrowserMenu(bold_id)
    if not self.file_browser_menu then return end
    local menu_items, fb_count = self:_buildFileBrowserItems(bold_id)
    self.file_browser_menu:switchItemTable(
        T(_("File Browser Items (%1 actions pinned)"), fb_count), menu_items, -1)
end

function PromptsManager:showFileBrowserActionsManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllBookActionsWithFileBrowserState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No eligible book actions available.") })
        return
    end

    local menu_items, fb_count = self:_buildFileBrowserItems()
    local self_ref = self
    self.file_browser_menu = Menu:new{
        title = T(_("File Browser Items (%1 actions pinned)"), fb_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "file_browser_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset file browser actions to defaults?\n\nThis restores the default actions pinned to the file browser.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetFileBrowserActions() end,
                        from, function() self_ref:showFileBrowserActionsManager() end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.file_browser_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_file_browser then
                    self_ref:_refreshFileBrowserMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveFileBrowserAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllBookActionsWithFileBrowserState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_file_browser then
                                total = total + 1
                                if a.action.id == target_id then pos = a.file_browser_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshFileBrowserMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshFileBrowserMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshFileBrowserMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to pin to file browser.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
    }
    UIManager:show(self.file_browser_menu)
end

-- ============================================================
-- Dictionary Popup Actions Manager
-- ============================================================

function PromptsManager:_buildDictionaryPopupItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local all_actions = self.plugin.action_service:getAllHighlightActionsWithPopupState()
    local popup_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = in popup | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_popup then popup_count = popup_count + 1 end
        local prefix = item.in_popup and "✓ " or "  "
        local position = item.in_popup and string.format("[%d] ", item.popup_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_popup = item.in_popup,
            popup_position = item.popup_position,
            bold = (item.in_popup and action.id == bold_id),
            callback = function()
                self.plugin.action_service:toggleDictionaryPopupAction(action.id)
                UIManager:nextTick(function() self:_refreshDictionaryPopupMenu() end)
            end,
        })
    end
    return menu_items, popup_count
end

function PromptsManager:_refreshDictionaryPopupMenu(bold_id)
    if not self.dictionary_popup_menu then return end
    local menu_items, popup_count = self:_buildDictionaryPopupItems(bold_id)
    self.dictionary_popup_menu:switchItemTable(
        T(_("Dictionary Popup (%1 enabled)"), popup_count), menu_items, -1)
end

function PromptsManager:showDictionaryPopupManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllHighlightActionsWithPopupState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No highlight actions available.") })
        return
    end

    local menu_items, popup_count = self:_buildDictionaryPopupItems()
    local self_ref = self
    self.dictionary_popup_menu = Menu:new{
        title = T(_("Dictionary Popup (%1 enabled)"), popup_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "dictionary_popup_menu"
            local buttons = self_ref:_managerNavButtons(from)
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset dictionary popup actions to defaults?\n\nThis restores the default ordering and selection.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetDictionaryPopupActions() end,
                        from, function() self_ref:showDictionaryPopupManager() end)
                end }})
            self_ref:_showAnchoredMenu(self_ref.dictionary_popup_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if menu_item.in_popup then
                    self_ref:_refreshDictionaryPopupMenu(menu_item.action.id)
                    local move_fn = function(id, dir) self_ref.plugin.action_service:moveDictionaryPopupAction(id, dir) end
                    local function find_pos(target_id)
                        local all = self_ref.plugin.action_service:getAllHighlightActionsWithPopupState()
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_popup then
                                total = total + 1
                                if a.action.id == target_id then pos = a.popup_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshDictionaryPopupMenu(moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshDictionaryPopupMenu() end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshDictionaryPopupMenu() end)
                    end
                else
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to add to dictionary popup.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                end
            end
        end,
    }
    UIManager:show(self.dictionary_popup_menu)
end

-- ============================================================
-- Input Dialog Actions Manager (Generic for all 4 input contexts)
-- ============================================================

local INPUT_CONTEXT_TITLES = {
    general = _("General Input Actions"),
    book = _("Book Input Actions"),
    -- "Closed Book" over "File Browser" (round 4 2026-08-17): names the
    -- SITUATION (book not open) rather than the surface, and stops colliding
    -- with the File Browser Items manager (the long-press menu)
    book_filebrowser = _("Closed Book Input Actions"),
    highlight = _("Highlight Input Actions"),
    xray_chat = _("X-Ray Chat Actions"),
    library = _("Library Input Actions"),
}

-- Display order for the context chooser. Keep in sync with action_service's
-- INPUT_CONTEXTS (+ the special-cased general): the library context has now
-- been forgotten TWICE by hand-listed context enumerations (see the
-- forEachInputContext comment there) — when adding a context, this list and
-- the titles table above are the only two spots here.
local INPUT_CONTEXT_ORDER = { "book", "book_filebrowser", "highlight", "xray_chat", "library", "general" }

-- Context chooser for the manager carousel (A9 follow-up 2026-08-17): the
-- input managers need a context argument, so the carousel row lands here
-- first. The gear inside each input dialog still jumps straight to its own
-- context's manager. With opts.anchor_field (rounds 2+3: EVERY carousel
-- caller passes its own manager field) it behaves as a submenu of that
-- manager: anchored at its hamburger, host left open until a pick, current
-- context greyed when the host IS an input manager, and the pick swaps
-- managers via _navigateToManager. Without opts (the Settings action row)
-- it shows centered — there is no manager to anchor to there.
function PromptsManager:showInputActionsChooser(opts)
    opts = opts or {}
    local self_ref = self
    local anchor_field = opts.anchor_field
    local host_menu = anchor_field and self[anchor_field] or nil
    local current_ctx = anchor_field == "input_actions_menu" and self._input_actions_ctx or nil
    if self._anchored_menu then
        UIManager:close(self._anchored_menu)
        self._anchored_menu = nil
    end
    local rows = {}
    for _idx, ctx_name in ipairs(INPUT_CONTEXT_ORDER) do
        if ctx_name == current_ctx then
            table.insert(rows, {{
                text = INPUT_CONTEXT_TITLES[ctx_name],
                align = "left", enabled = false,
                callback = function() end,
            }})
        else
            table.insert(rows, {{
                text = INPUT_CONTEXT_TITLES[ctx_name],
                align = "left",
                callback = function()
                    UIManager:close(self_ref._input_ctx_chooser)
                    self_ref._input_ctx_chooser = nil
                    if anchor_field then
                        self_ref:_navigateToManager(anchor_field, function()
                            self_ref:showInputActionsManager(ctx_name)
                        end)
                    else
                        self_ref:showInputActionsManager(ctx_name)
                    end
                end,
            }})
        end
    end
    local dialog_spec = {
        title = _("Input dialog actions for..."),
        buttons = rows,
    }
    if host_menu and host_menu.title_bar and host_menu.title_bar.left_button then
        dialog_spec.shrink_unneeded_width = true
        dialog_spec.anchor = function()
            return host_menu.title_bar.left_button.image.dimen, true
        end
    end
    self._input_ctx_chooser = ButtonDialog:new(dialog_spec)
    UIManager:show(self._input_ctx_chooser)
end

function PromptsManager:_buildInputActionsItems(ctx_name, bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local marks = ActionService.listIndicatorOpts(self.plugin, features)
    local as = self.plugin.action_service
    local is_general = ctx_name == "general"
    local all_actions
    if is_general then
        -- General context uses dedicated general menu API
        local raw = as:getAllGeneralActionsWithMenuState()
        all_actions = {}
        for _idx, item in ipairs(raw) do
            table.insert(all_actions, {
                action = item.action,
                in_input = item.in_menu,
                input_position = item.menu_position,
            })
        end
    else
        all_actions = as:getAllActionsWithInputState(ctx_name)
    end
    local input_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = shown | Tap = toggle | Hold = move | ☰ = menu"),
        dim = true,
        callback = function() end,
    })

    for _idx, item in ipairs(all_actions) do
        local action = item.action
        if item.in_input then input_count = input_count + 1 end
        local prefix = item.in_input and "✓ " or "  "
        local position = item.in_input and string.format("[%d] ", item.input_position) or ""
        local source_indicator = ""
        if action.source == "ui" then source_indicator = " ★"
        elseif action.source == "config" then source_indicator = " ◆" end

        table.insert(menu_items, {
            text = prefix .. position .. ActionService.getActionDisplayText(action, features, marks) .. source_indicator .. dynamicSuffix(action),
            action = action,
            in_input = item.in_input,
            input_position = item.input_position,
            bold = (item.in_input and action.id == bold_id),
            callback = function()
                if is_general then
                    as:toggleGeneralMenuAction(action.id)
                else
                    as:toggleInputAction(ctx_name, action.id)
                end
                UIManager:nextTick(function() self:_refreshInputActionsMenu(ctx_name) end)
            end,
        })
    end
    return menu_items, input_count
end

function PromptsManager:_refreshInputActionsMenu(ctx_name, bold_id)
    if not self.input_actions_menu then return end
    local menu_items, input_count = self:_buildInputActionsItems(ctx_name, bold_id)
    local title = INPUT_CONTEXT_TITLES[ctx_name] or _("Input Actions")
    self.input_actions_menu:switchItemTable(
        T(_("%1 (%2 shown)"), title, input_count), menu_items, -1)
end

function PromptsManager:showInputActionsManager(ctx_name, on_close_callback)
    if not self.plugin or not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
            timeout = 2,
        })
        return
    end

    local is_general = ctx_name == "general"
    -- Which context this manager instance is showing — the carousel's
    -- submenu chooser reads it to dot the current row (round 2 2026-08-17)
    self._input_actions_ctx = ctx_name
    local menu_items, input_count = self:_buildInputActionsItems(ctx_name)
    local self_ref = self
    local title = INPUT_CONTEXT_TITLES[ctx_name] or _("Input Actions")
    local as = self.plugin.action_service

    -- Reset handler differs for general (clears dismissed list) vs other (resetInputActions)
    local reset_callback = function()
        if is_general then
            self_ref.plugin.settings:delSetting("general_menu_actions")
            self_ref.plugin.settings:delSetting("_dismissed_general_menu_actions")
            self_ref.plugin.settings:flush()
        else
            as:resetInputActions(ctx_name)
        end
        self_ref:_refreshInputActionsMenu(ctx_name)
    end

    self.input_actions_menu = Menu:new{
        title = T(_("%1 (%2 shown)"), title, input_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local buttons = self_ref:_managerNavButtons("input_actions_menu")
            table.insert(buttons,
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
                    UIManager:show(ConfirmBox:new{
                        text = _("Reset input actions to defaults?\n\nThis restores the default ordering and selection."),
                        ok_callback = reset_callback,
                    })
                end }})
            self_ref:_showAnchoredMenu(self_ref.input_actions_menu, buttons)
        end,
        item_table = menu_items,
        onScreenResize = FullPage.onScreenResize,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        close_callback = on_close_callback,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.action then
                if not menu_item.in_input or is_general then
                    -- Not in input list, or general context (no reordering) — show info
                    UIManager:show(InfoMessage:new{
                        text = string.format("%s\n\nSource: %s\n\nTap to toggle.",
                            menu_item.action.text or menu_item.action.id,
                            menu_item.action.source or "builtin"),
                        timeout = 3,
                    })
                else
                    -- Non-general: hold to reorder
                    self_ref:_refreshInputActionsMenu(ctx_name, menu_item.action.id)
                    local move_fn = function(id, dir) as:moveInputAction(ctx_name, id, dir) end
                    local function find_pos(target_id)
                        local all = as:getAllActionsWithInputState(ctx_name)
                        local total, pos = 0, nil
                        for _i, a in ipairs(all) do
                            if a.in_input then
                                total = total + 1
                                if a.action.id == target_id then pos = a.input_position end
                            end
                        end
                        return pos, total
                    end
                    local function reshow(moved_id)
                        self_ref:_refreshInputActionsMenu(ctx_name, moved_id)
                        local pos, total = find_pos(moved_id)
                        if pos then
                            self_ref:showOrderItemOptions(moved_id, pos, total,
                                move_fn, reshow, function() self_ref:_refreshInputActionsMenu(ctx_name) end)
                        end
                    end
                    local pos, total = find_pos(menu_item.action.id)
                    if pos then
                        self_ref:showOrderItemOptions(menu_item.action.id, pos, total,
                            move_fn, reshow, function() self_ref:_refreshInputActionsMenu(ctx_name) end)
                    end
                end
            end
        end,
    }
    self.input_actions_menu.onMenuSelect = _sortingMenuOnSelect
    UIManager:show(self.input_actions_menu)
end

return PromptsManager