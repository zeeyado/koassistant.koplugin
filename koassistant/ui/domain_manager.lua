local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local logger = require("koassistant.core.logger")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local TextViewer = require("ui/widget/textviewer")
local UIConstants = require("koassistant.ui.constants")
local DomainLoader = require("koassistant.prompts.domain_loader")
local ConfigHelper = require("koassistant.core.config_helper")

local DomainManager = {}

function DomainManager:new(plugin)
    local o = {
        plugin = plugin,
        width = UIConstants.DIALOG_WIDTH(),
        height = UIConstants.DIALOG_HEIGHT(),
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

-- Get custom domains array from settings
function DomainManager:getCustomDomains()
    local features = self.plugin.settings:readSetting("features") or {}
    return features.custom_domains or {}
end

-- Save custom domains array to settings
function DomainManager:saveCustomDomains(custom_domains)
    local features = self.plugin.settings:readSetting("features") or {}
    features.custom_domains = custom_domains
    self.plugin.settings:saveSetting("features", features)
    self.plugin.settings:flush()
end

-- Generate a unique ID for a new custom domain
function DomainManager:generateDomainId()
    -- a counter that only grows (ConfigHelper.reserveNextId; the sweep of
    -- 2026-11-06): a deleted id is never given to a new domain
    local features = self.plugin.settings:readSetting("features") or {}
    local n = ConfigHelper.reserveNextId(features, features.custom_domains, "custom_domain_next_id")
    features.custom_domain_next_id = n + 1
    self.plugin.settings:saveSetting("features", features)
    return "custom_" .. n
end

-- The ids in the list stay reserved after a delete
function DomainManager:reserveIds()
    local features = self.plugin.settings:readSetting("features") or {}
    ConfigHelper.reserveNextId(features, features.custom_domains, "custom_domain_next_id")
    self.plugin.settings:saveSetting("features", features)
end

-- Add a new custom domain
function DomainManager:addCustomDomain(name, context)
    local custom = self:getCustomDomains()
    local id = self:generateDomainId()
    table.insert(custom, {
        id = id,
        name = name,
        context = context,
    })
    self:saveCustomDomains(custom)
    return id
end

-- Update an existing custom domain
function DomainManager:updateCustomDomain(id, name, context)
    local custom = self:getCustomDomains()
    for i, d in ipairs(custom) do
        if d.id == id then
            custom[i].name = name
            custom[i].context = context
            self:saveCustomDomains(custom)
            return true
        end
    end
    return false
end

-- Delete a custom domain
function DomainManager:deleteCustomDomain(id)
    self:reserveIds()
    local custom = self:getCustomDomains()
    for i, d in ipairs(custom) do
        if d.id == id then
            table.remove(custom, i)
            self:saveCustomDomains(custom)
            -- If deleted domain was selected, clear selection
            local features = self.plugin.settings:readSetting("features") or {}
            if features.selected_domain == id then
                features.selected_domain = nil
                self.plugin.settings:saveSetting("features", features)
                self.plugin.settings:flush()
            end
            return true
        end
    end
    return false
end

-- Delete every custom domain
function DomainManager:deleteAllCustomDomains()
    self:reserveIds()
    local custom = self:getCustomDomains()
    self:saveCustomDomains({})
    -- If a deleted domain was selected, clear selection (as deleteCustomDomain does)
    local features = self.plugin.settings:readSetting("features") or {}
    for _idx, d in ipairs(custom) do
        if features.selected_domain == d.id then
            features.selected_domain = nil
            self.plugin.settings:saveSetting("features", features)
            self.plugin.settings:flush()
            break
        end
    end
end

function DomainManager:show()
    self:showDomainMenu()
end

function DomainManager:showDomainMenu()
    local menu_items = {}
    local custom_domains = self:getCustomDomains()

    -- Add help text at the top
    table.insert(menu_items, {
        text = _("Hold for details • Select a domain in the Domain & Research picker"),
        dim = true,
        enabled = false,
    })

    -- Add "Create New" button
    table.insert(menu_items, {
        text = _("+ Create New Domain"),
        callback = function()
            self:showDomainEditor(nil)
        end,
    })

    -- Get all domains sorted
    local all_domains = DomainLoader.getSortedDomains(custom_domains)

    if #all_domains == 0 then
        table.insert(menu_items, {
            text = _("No domains available"),
            dim = true,
            enabled = false,
        })
        table.insert(menu_items, {
            text = _("Create custom domains here or add .md/.txt files to the domains/ folder"),
            dim = true,
            enabled = false,
        })
    else
        -- Group by source: builtin first, then folder, then UI
        local current_source = nil

        for _idx, domain in ipairs(all_domains) do
            -- Add section header when source changes
            if domain.source ~= current_source then
                current_source = domain.source
                local header_text
                if current_source == "builtin" then
                    header_text = _("BUILT-IN")
                elseif current_source == "folder" then
                    header_text = _("FROM DOMAINS/ FOLDER")
                elseif current_source == "ui" then
                    header_text = _("CUSTOM (UI-CREATED)")
                end
                if header_text then
                    table.insert(menu_items, {
                        text = "▶ " .. header_text,
                        enabled = false,
                        dim = false,
                        bold = true,
                    })
                end
            end

            -- Build item text with preview
            local preview = domain.context:sub(1, 50):gsub("\n", " ")
            if #domain.context > 50 then
                preview = preview .. "..."
            end

            local item_text = domain.display_name

            table.insert(menu_items, {
                text = item_text,
                domain = domain,
                -- No tap callback - domains are selected per-chat
                callback = function()
                    -- Show hint about how domains work
                    UIManager:show(InfoMessage:new{
                        text = _("Select a domain in the Domain & Research picker, globally or per book.\n\nHold to view details or edit."),
                        timeout = 2,
                    })
                end,
                hold_callback = function()
                    self:showDomainDetails(domain)
                end,
            })
        end
    end

    local self_ref = self
    self.domain_menu = Menu:new{
        title = _("Manage Domains"),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:_showMenuOptions()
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
            UIManager:close(self.domain_menu)
            -- the Settings menu under the page, its rows drawn again
            -- (AskGPT:showDomainManager)
            if self.on_close then self.on_close() end
        end,
    }

    UIManager:show(self.domain_menu)
end

function DomainManager:_showMenuOptions()
    local self_ref = self
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    self._anchored_menu = ButtonDialog:new{
        buttons = {
            {{ text = _("Manage Behaviors"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                local menu_to_close = self_ref.domain_menu
                self_ref.domain_menu = nil
                UIManager:nextTick(function()
                    if menu_to_close then UIManager:close(menu_to_close) end
                    local BehaviorManager = require("koassistant.ui.behavior_manager")
                    local bm = BehaviorManager:new(self_ref.plugin)
                    bm.on_close = self_ref.on_close
                    bm:show()
                end)
            end }},
            {{ text = _("About Domains"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                UIManager:show(InfoMessage:new{
                    text = _("Domains provide specialized knowledge context to the AI.\n\nUnlike behaviors (which set communication style), domains give the AI expertise in specific subject areas.\n\nA domain is selected globally or per book, like a project you switch between."),
                })
            end }},
            {{ text = _("Delete all custom"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                local custom = self_ref:getCustomDomains()
                if #custom == 0 then
                    UIManager:show(InfoMessage:new{
                        text = _("No custom domains to delete"),
                        timeout = 1,
                    })
                    return
                end
                UIManager:show(ConfirmBox:new{
                    text = T(_("Delete all %1 custom domains?"), #custom),
                    ok_callback = function()
                        self_ref:deleteAllCustomDomains()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
        },
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.domain_menu.title_bar.left_button.image.dimen, true
        end,
    }
    UIManager:show(self._anchored_menu)
end

function DomainManager:refreshMenu()
    if self.domain_menu then
        local current_page = self.domain_menu.page
        UIManager:close(self.domain_menu)
        UIManager:nextTick(function()
            self:show()
            if self.domain_menu and current_page and current_page > 1 then
                self.domain_menu:onGotoPage(current_page)
            end
        end)
    end
end

function DomainManager:showDomainDetails(domain)
    local source_text
    if domain.source == "builtin" then
        source_text = _("Built-in")
    elseif domain.source == "folder" then
        source_text = _("File (domains/ folder)")
    elseif domain.source == "ui" then
        source_text = _("Custom (UI-created)")
    else
        source_text = domain.source or _("Unknown")
    end

    -- Calculate approximate token count
    local token_estimate = math.ceil(#domain.context / 4)

    -- Build info text
    local info_parts = {
        domain.display_name,
        "",
        _("Source") .. ": " .. source_text,
    }

    -- Add metadata if available (from file-based domains)
    local metadata = domain.metadata
    if metadata then
        if metadata.notes then
            table.insert(info_parts, _("Notes") .. ": " .. metadata.notes)
        end
    end

    table.insert(info_parts, _("Size") .. ": ~" .. token_estimate .. " tokens")
    table.insert(info_parts, "")
    table.insert(info_parts, _("Content") .. ":")
    table.insert(info_parts, domain.context)

    local info_text = table.concat(info_parts, "\n")

    local buttons = {}

    if domain.source == "ui" then
        -- UI-created: Edit, Delete, Duplicate
        table.insert(buttons, {
            {
                text = _("Edit"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showDomainEditor(domain)
                end,
            },
            {
                text = _("Delete"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Delete '%1'?"), domain.name),
                        ok_callback = function()
                            self:deleteCustomDomain(domain.id)
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        })
        table.insert(buttons, {
            {
                text = _("Duplicate"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:addCustomDomain(
                        domain.name .. " (copy)",
                        domain.context
                    )
                    self:refreshMenu()
                    UIManager:show(InfoMessage:new{
                        text = _("Domain duplicated"),
                        timeout = 1,
                    })
                end,
            },
        })
    elseif domain.source == "folder" then
        -- Folder: View only, show file path info
        table.insert(buttons, {
            {
                text = _("About File-Based Domains"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = string.format(
                            _("This domain is loaded from a file in:\n\n%s\n\nTo edit, modify the file directly."),
                            DomainLoader.getFolderPath()
                        ),
                    })
                end,
            },
        })
        table.insert(buttons, {
            {
                text = _("Use as Template"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showDomainEditor(nil, domain.context, domain.name .. " (copy)")
                end,
            },
        })
    elseif domain.source == "builtin" then
        -- Built-in: View only, can use as template
        table.insert(buttons, {
            {
                text = _("Use as Template"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showDomainEditor(nil, domain.context, domain.name .. " (custom)")
                end,
            },
        })
    end

    -- Add Close button
    table.insert(buttons, {
        {
            text = _("Close"),
            callback = function()
                UIManager:close(self.details_dialog)
            end,
        },
    })

    self.details_dialog = TextViewer:new{
        title = _("Domain Details"),
        text = info_text,
        width = self.width,
        height = self.height,
        onScreenResize = FullPage.onTextScreenResize,
        buttons_table = buttons,
    }

    UIManager:show(self.details_dialog)
end

-- Show domain editor dialog
-- @param domain: Existing domain to edit (nil for new)
-- @param template_context: Optional context to pre-fill (for "Use as Template")
-- @param template_name: Optional name to pre-fill
function DomainManager:showDomainEditor(domain, template_context, template_name)
    local is_new = (domain == nil)
    -- a template picked while editing fills the editor (the sweep of 2026-11-06)
    local initial_name = template_name or (domain and domain.name) or ""
    local initial_context = template_context or (domain and domain.context) or ""

    -- Step 1: Name input
    local name_dialog
    name_dialog = InputDialog:new{
        title = is_new and _("New Domain - Name") or _("Edit Domain - Name"),
        input = initial_name,
        input_hint = _("Enter domain name..."),
        description = _("Give this domain a descriptive name (e.g., 'Research', 'Creative Writing', 'Philosophy')."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(name_dialog)
                        self:refreshMenu()
                    end,
                },
                {
                    text = _("Use Template..."),
                    callback = function()
                        local current_name = name_dialog:getInputText()
                        UIManager:close(name_dialog)
                        self:showTemplateSelector(function(selected_context, selected_name)
                            -- Reopen editor with template
                            local use_name = current_name ~= "" and current_name or (selected_name and selected_name .. " (custom)")
                            self:showDomainEditor(domain, selected_context, use_name)
                        end)
                    end,
                },
                {
                    text = _("Next"),
                    is_enter_default = true,
                    callback = function()
                        local name = name_dialog:getInputText()
                        if name == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Please enter a name"),
                                timeout = 2,
                            })
                            return
                        end
                        UIManager:close(name_dialog)
                        -- Step 2: Context editor
                        self:showDomainContextEditor(domain, name, initial_context)
                    end,
                },
            },
        },
    }

    UIManager:show(name_dialog)
end

-- Step 2: Full-screen text editor for domain context
function DomainManager:showDomainContextEditor(domain, name, initial_context)
    local is_new = (domain == nil)

    local context_dialog
    context_dialog = InputDialog:new{
        title = is_new and _("New Domain - Context") or _("Edit Domain - Context"),
        input = initial_context,
        input_hint = _("Enter domain knowledge context..."),
        description = T(_("Name: %1\n\nDescribe the knowledge area, terminology, and how the AI should approach topics in this domain."), name),
        input_type = "text",
        allow_newline = true,
        fullscreen = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(context_dialog)
                        self:refreshMenu()
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local context = context_dialog:getInputText()
                        if context == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Please enter domain context"),
                                timeout = 2,
                            })
                            return
                        end

                        UIManager:close(context_dialog)

                        if is_new then
                            self:addCustomDomain(name, context)
                            UIManager:show(InfoMessage:new{
                                text = T(_("Created: %1"), name),
                                timeout = 1,
                            })
                        else
                            self:updateCustomDomain(domain.id, name, context)
                            UIManager:show(InfoMessage:new{
                                text = T(_("Updated: %1"), name),
                                timeout = 1,
                            })
                        end

                        self:refreshMenu()
                    end,
                },
            },
        },
    }

    UIManager:show(context_dialog)
end

-- Show template selector dialog
function DomainManager:showTemplateSelector(callback)
    local custom_domains = self:getCustomDomains()
    local all_domains = DomainLoader.getSortedDomains(custom_domains)

    local buttons = {}

    -- "Start blank" option
    table.insert(buttons, {
        {
            text = _("Start Blank"),
            callback = function()
                UIManager:close(self.template_dialog)
                callback("", nil)
            end,
        },
    })

    if #all_domains == 0 then
        table.insert(buttons, {
            {
                text = _("(No existing domains to use as template)"),
                enabled = false,
            },
        })
    else
        -- Add all domains as template options
        for _idx, domain in ipairs(all_domains) do
            local source_indicator = ""
            if domain.source == "ui" then
                source_indicator = " (custom)"
            end

            table.insert(buttons, {
                {
                    text = domain.name .. source_indicator,
                    callback = function()
                        UIManager:close(self.template_dialog)
                        callback(domain.context, domain.name)
                    end,
                },
            })
        end
    end

    -- Add cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.template_dialog)
            end,
        },
    })

    self.template_dialog = ButtonDialog:new{
        title = _("Use as Template"),
        buttons = buttons,
    }

    UIManager:show(self.template_dialog)
end

return DomainManager
