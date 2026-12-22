local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local Screen = Device.screen
local _ = require("koassistant.core.gettext")
local InputDialog = require("ui/widget/inputdialog")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local MessageHistory = require("koassistant.request.message_history")
local GptQuery = require("koassistant.request.gpt_query")
local queryChatGPT = GptQuery.query
local isStreamingInProgress = GptQuery.isStreamingInProgress
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ConfigHelper = require("koassistant.core.config_helper")
local Constants = require("koassistant.core.constants")
local logger = require("koassistant.core.logger")

-- Helper function for string formatting with translations
local T = require("ffi/util").template

-- A chat's title as a list shows it: a chat started from a window says which
-- kind of window, and a chat about an X-Ray entry that it is one, before its
-- title ("Footnote · ...", "X-Ray · ...": B824). The title on record is
-- untouched. A list of one kind alone (the X-Ray browser's X-Ray chats)
-- shows no label: its own title says it.
local function listTitle(chat, fallback, only_kind)
    local title = chat.title or fallback
    if only_kind and only_kind == chat.launched_from then return title end
    local label = require("koassistant.ui.window_chat").listLabel(chat.launched_from)
    return label and (label .. " \u{00B7} " .. title) or title
end

local ChatHistoryDialog = {
    -- Track currently open dialogs to ensure proper cleanup
    current_menu = nil,
    current_chat_viewer = nil,
    current_options_dialog = nil,
}

-- Helper to safely close a widget
local function safeClose(widget)
    if widget then
        UIManager:close(widget)
    end
end

-- Helper to close all tracked dialogs
function ChatHistoryDialog:closeAllDialogs()
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil
    safeClose(self.current_menu)
    self.current_menu = nil
    safeClose(self.current_chat_viewer)
    self.current_chat_viewer = nil
end

function ChatHistoryDialog:showChatListMenuOptions(ui, document, chat_history_manager, config, nav_context)
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog
    local buttons = {
        {{ text = _("Delete all chats for this book"), align = "left", callback = function()
            safeClose(dialog)
            self_ref.current_options_dialog = nil
            UIManager:show(ConfirmBox:new{
                text = T(_("Delete all chats for \"%1\"?\n\nThis action cannot be undone."), document.title),
                ok_text = _("Delete"),
                ok_callback = function()
                    local deleted_count = chat_history_manager:deleteAllChatsForDocument(document.path)
                    UIManager:show(InfoMessage:new{
                        text = T(_("Deleted %1 chat(s)"), deleted_count),
                        timeout = 2,
                    })
                    -- Close the chat list menu and go back to document list
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                end,
            })
        end }},
    }

    -- every full page's menu ends with the way to the settings (IconMenu)
    require("koassistant.ui.icon_menu").withSettings(buttons, ui and ui.koassistant, function() safeClose(dialog) end)
    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.current_menu.title_bar.left_button.image.dimen, true
        end,
    }
    self.current_options_dialog = dialog
    UIManager:show(dialog)
end

function ChatHistoryDialog:showDocumentMenuOptions(ui, chat_history_manager, config)
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    -- Uniform browser carousel (maintainer 2026-08-13): same three rows in the
    -- same order in every browser hamburger, the grayed "● " row = current;
    -- second group = chat history's own views; the empty {} rows are
    -- ButtonTable's double-rule group breaks; " →" = leaves this view
    local buttons = {
        {{ text = "● " .. _("Chat History"), align = "left", enabled = false,
           callback = function() end }},
        {{ text = _("Notebooks") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showNotebookBrowser() end
        end }},
        {{ text = _("Artifacts") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showArtifactBrowser() end
        end }},
        {},
        {{ text = _("View by Domain") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
        end }},
        {{ text = _("View by Tag") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatsByTagBrowser(ui, chat_history_manager, config)
        end }},
        {},
        {{ text = _("Delete all chats"), align = "left", callback = function()
            safeClose(dialog)
            self_ref.current_options_dialog = nil
            UIManager:show(ConfirmBox:new{
                text = _("Delete all saved chats?\n\nThis action cannot be undone."),
                ok_text = _("Delete"),
                ok_callback = function()
                    local total_deleted, docs_deleted = chat_history_manager:deleteAllChats()
                    UIManager:show(InfoMessage:new{
                        text = T(_("Deleted %1 chat(s) from %2 book(s)"), total_deleted, docs_deleted),
                        timeout = 2,
                    })
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    -- Refresh shows empty state or returns to caller
                    self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
                end,
            })
        end }},
    }

    -- every full page's menu ends with the way to the settings (IconMenu)
    require("koassistant.ui.icon_menu").withSettings(buttons, ui and ui.koassistant, function() safeClose(dialog) end)
    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.current_menu.title_bar.left_button.image.dimen, true
        end,
    }
    self.current_options_dialog = dialog
    UIManager:show(dialog)
end

-- Show navigation options when in Domain browser
function ChatHistoryDialog:showDomainBrowserMenuOptions(ui, chat_history_manager, config)
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    -- Uniform browser carousel + chat-views group; current view = grayed "● "
    -- (Chat History → returns to the main list)
    local buttons = {
        {{ text = _("Chat History") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        end }},
        {{ text = _("Notebooks") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showNotebookBrowser() end
        end }},
        {{ text = _("Artifacts") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showArtifactBrowser() end
        end }},
        {},
        {{ text = "● " .. _("View by Domain"), align = "left", enabled = false,
           callback = function() end }},
        {{ text = _("View by Tag") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatsByTagBrowser(ui, chat_history_manager, config)
        end }},
    }

    -- every full page's menu ends with the way to the settings (IconMenu)
    require("koassistant.ui.icon_menu").withSettings(buttons, ui and ui.koassistant, function() safeClose(dialog) end)
    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.current_menu.title_bar.left_button.image.dimen, true
        end,
    }
    self.current_options_dialog = dialog
    UIManager:show(dialog)
end

-- Show navigation options when in Tag browser
function ChatHistoryDialog:showTagBrowserMenuOptions(ui, chat_history_manager, config)
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    -- Uniform browser carousel + chat-views group; current view = grayed "● "
    -- (Chat History → returns to the main list)
    local buttons = {
        {{ text = _("Chat History") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        end }},
        {{ text = _("Notebooks") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showNotebookBrowser() end
        end }},
        {{ text = _("Artifacts") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showArtifactBrowser() end
        end }},
        {},
        {{ text = _("View by Domain") .. " →", align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
        end }},
        {{ text = "● " .. _("View by Tag"), align = "left", enabled = false,
           callback = function() end }},
    }

    -- every full page's menu ends with the way to the settings (IconMenu)
    require("koassistant.ui.icon_menu").withSettings(buttons, ui and ui.koassistant, function() safeClose(dialog) end)
    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.current_menu.title_bar.left_button.image.dimen, true
        end,
    }
    self.current_options_dialog = dialog
    UIManager:show(dialog)
end

-- Show chats grouped by domain
function ChatHistoryDialog:showChatsByDomainBrowser(ui, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Get chats grouped by domain
    local chats_by_domain = chat_history_manager:getChatsByDomain()

    -- Domain names by id: the merged lookup (built-ins, the domains/ folder and
    -- the domains made in Manage Domains), as every other surface names a domain
    local DomainLoader = require("koassistant.prompts.domain_loader")
    local custom_domains = config and config.features and config.features.custom_domains or {}
    local all_domains = DomainLoader.getAllDomains(custom_domains)

    -- Build menu items for each domain that has chats
    local menu_items = {}
    local self_ref = self

    -- Get sorted list of domain keys (with chats)
    local domain_keys = {}
    for domain_key, chats in pairs(chats_by_domain) do
        if #chats > 0 then
            table.insert(domain_keys, domain_key)
        end
    end

    -- Sort: domains first (alphabetically by name), then "untagged" at the end
    table.sort(domain_keys, function(a, b)
        if a == "untagged" then return false end
        if b == "untagged" then return true end
        local name_a = all_domains[a] and all_domains[a].name or a
        local name_b = all_domains[b] and all_domains[b].name or b
        return name_a < name_b
    end)

    if #domain_keys == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No saved chats found"),
            timeout = 2,
        })
        return
    end

    for i, domain_key in ipairs(domain_keys) do
        local chats = chats_by_domain[domain_key]
        local chat_count = #chats

        -- Get display name
        local display_name
        if domain_key == "untagged" then
            display_name = _("Untagged")
        elseif all_domains[domain_key] then
            display_name = all_domains[domain_key].name
        else
            display_name = domain_key
        end

        -- Get most recent chat date for this domain
        local most_recent = chats[1] and chats[1].chat and chats[1].chat.timestamp or 0
        local date_str = most_recent > 0 and os.date("%Y-%m-%d", most_recent) or ""

        local right_text = tostring(chat_count) .. " " .. (chat_count == 1 and _("chat") or _("chats")) .. " • " .. date_str

        table.insert(menu_items, {
            text = display_name,
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Target function handles closing current_menu
                self_ref:showChatsForDomain(ui, domain_key, chats, all_domains, chat_history_manager, config)
            end
        })
    end

    local Menu = require("ui/widget/menu")
    local domain_menu = Menu:new{
        title = _("Chat History by Domain"),
        title_bar_left_icon = "appbar.menu",
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        onLeftButtonTap = function()
            self_ref:showDomainBrowserMenuOptions(ui, chat_history_manager, config)
        end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        item_table = menu_items,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    domain_menu.close_callback = function()
        if self_ref.current_menu == domain_menu then
            self_ref.current_menu = nil
        end
    end

    self.current_menu = domain_menu
    UIManager:show(domain_menu)
end

-- Show chats for a specific domain
function ChatHistoryDialog:showChatsForDomain(ui, domain_key, chats, all_domains, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Get display name
    local domain_name
    if domain_key == "untagged" then
        domain_name = _("Untagged")
    elseif all_domains[domain_key] then
        domain_name = all_domains[domain_key].name
    else
        domain_name = domain_key
    end

    local menu_items = {}
    local self_ref = self

    for idx, chat_entry in ipairs(chats) do
        local chat = chat_entry.chat
        local document_path = chat_entry.document_path

        local title = listTitle(chat, _("Untitled Chat"))
        local date_str = chat.timestamp and os.date("%Y-%m-%d", chat.timestamp) or ""
        local msg_count = chat.messages and #chat.messages or 0

        -- Show book info if available
        local book_info = ""
        if chat.book_title then
            book_info = chat.book_title
            if chat.book_author and chat.book_author ~= "" then
                book_info = book_info .. " • " .. chat.book_author
            end
        elseif document_path == "__GENERAL_CHATS__" then
            book_info = _("General Chat")
        elseif document_path == "__LIBRARY_CHATS__" then
            book_info = _("Library Chat")
        end

        local right_text = date_str .. " • " .. msg_count .. " " .. (msg_count == 1 and _("msg") or _("msgs"))

        table.insert(menu_items, {
            text = title,
            info = book_info ~= "" and book_info or nil,
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Build a document object for compatibility with existing functions
                local doc = {
                    path = document_path,
                    title = chat.book_title
                        or (document_path == "__GENERAL_CHATS__" and _("General AI Chats"))
                        or (document_path == "__LIBRARY_CHATS__" and _("Library Chats"))
                        or domain_name,
                    author = chat.book_author,
                }
                self_ref:showChatOptions(ui, document_path, chat, chat_history_manager, config, doc, nil, function()
                    -- Refresh domain chats list (re-fetch to get updated star state)
                    local fresh_chats = chat_history_manager:getChatsByDomain()
                    local domain_chats = fresh_chats[domain_key] or {}
                    self_ref:showChatsForDomain(ui, domain_key, domain_chats, all_domains, chat_history_manager, config)
                end)
            end
        })
    end

    local Menu = require("ui/widget/menu")
    local chat_menu
    chat_menu = Menu:new{
        title = domain_name .. " (" .. #chats .. ")",
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = function()
            safeClose(chat_menu)
            self_ref.current_menu = nil
            self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
        end,
        close_callback = function()
            if self_ref.current_menu == chat_menu then
                self_ref.current_menu = nil
            end
        end,
    }

    -- Enable return button
    chat_menu.paths = chat_menu.paths or {}
    table.insert(chat_menu.paths, true)
    if chat_menu.page_return_arrow then
        chat_menu.page_return_arrow:show()
        chat_menu.page_return_arrow:enableDisable(true)
    end

    self.current_menu = chat_menu
    UIManager:show(chat_menu)
end

function ChatHistoryDialog:showChatHistoryBrowser(ui, current_document_path, chat_history_manager, config, nav_context)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Initialize navigation context if not provided
    nav_context = nav_context or {
        level = "documents",
        came_from_document = current_document_path ~= nil,
        initial_document = current_document_path
    }

    -- Get all documents that have chats
    local documents = chat_history_manager:getAllDocumentsUnified(ui)

    if #documents == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No saved chats found"),
            timeout = 2,
        })
        return
    end

    -- Check if we should directly show chats for the current document
    if current_document_path then
        for idx, doc in ipairs(documents) do
            if doc.path == current_document_path then
                self:showChatsForDocument(ui, doc, chat_history_manager, config, nav_context)
                return
            end
        end
    end

    -- Create menu items for each document
    local menu_items = {}
    local self_ref = self  -- Capture self for callbacks

    -- Add virtual "Starred" folder at top if any starred chats exist.
    -- Fix S (2026-08-17): documents carry `starred` (index-driven for books,
    -- single store parse for General/Library) — summing them replaces the old
    -- every-sidecar re-parse.
    local starred_count
    starred_count = 0
    for _idx, d in ipairs(documents) do
        starred_count = starred_count + (d.starred or 0)
    end
    if starred_count > 0 then
        local enable_emoji_starred = config and config.features and config.features.enable_emoji_icons == true
        table.insert(menu_items, {
            text = Constants.getEmojiText("\u{2B50}", _("Starred"), enable_emoji_starred),
            mandatory = tostring(starred_count) .. " " .. (starred_count == 1 and _("chat") or _("chats")),
            mandatory_dim = true,
            help_text = _("Chats you've marked as favorites"),
            callback = function()
                if self_ref.current_menu then
                    nav_context.documents_page = self_ref.current_menu.page
                end
                self_ref:showStarredChats(ui, chat_history_manager, config, nav_context)
            end,
        })
    end

    logger.dbg("Chat history: Creating menu items for " .. #documents .. " documents")

    for doc_idx, doc in ipairs(documents) do
        logger.dbg("Chat history: Document - title: " .. (doc.title or "nil") .. ", author: " .. (doc.author or "nil"))

        -- Fix S (2026-08-17): count and timestamp come from the documents
        -- array (index-backed) — no per-row sidecar/store parse. v1 documents
        -- don't carry counts, so they keep the old read.
        local chat_count = doc.count
        local latest_timestamp = doc.last_modified or 0
        if not chat_count then
            local chats = chat_history_manager:getChatsUnified(ui, doc.path)
            chat_count = #chats
            latest_timestamp = 0
            for chat_idx, chat in ipairs(chats) do
                if chat.timestamp and chat.timestamp > latest_timestamp then
                    latest_timestamp = chat.timestamp
                end
            end
        end

        local date_str = latest_timestamp > 0 and os.date("%Y-%m-%d", latest_timestamp) or _("Unknown")

        local display_text = doc.title
        if doc.author and doc.author ~= "" then
            display_text = display_text .. " • " .. doc.author
        end

        -- Emoji icons gated behind enable_emoji_icons setting (default off for device compatibility)
        local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
        if doc.path == "__GENERAL_CHATS__" then
            display_text = Constants.getEmojiText("💬", display_text, enable_emoji)
        elseif doc.path == "__LIBRARY_CHATS__" then
            display_text = Constants.getEmojiText("📚", display_text, enable_emoji)
        else
            display_text = Constants.getEmojiText("📖", display_text, enable_emoji)
        end

        local right_text = tostring(chat_count) .. " " .. (chat_count == 1 and _("chat") or _("chats")) .. " • " .. date_str

        -- Capture doc in closure
        local captured_doc = doc

        -- Determine help text based on document type
        local help_text
        if doc.path == "__GENERAL_CHATS__" then
            help_text = _("AI conversations without book context")
        elseif doc.path == "__LIBRARY_CHATS__" then
            help_text = _("Comparisons and analyses across multiple books")
        else
            help_text = doc.path
        end

        table.insert(menu_items, {
            text = display_text,
            mandatory = right_text,
            mandatory_dim = true,
            help_text = help_text,
            callback = function()
                logger.dbg("Document selected: " .. captured_doc.title)
                -- Save document list page for back navigation
                if self_ref.current_menu then
                    nav_context.documents_page = self_ref.current_menu.page
                end
                -- Target function handles closing current_menu
                self_ref:showChatsForDocument(ui, captured_doc, chat_history_manager, config, nav_context)
            end,
            -- Hold options (Delete All Chats…) are destructive — suppressed
            -- while picking a chat to attach
            hold_callback = not nav_context.select_mode and function()
                self_ref:showDocumentHoldOptions(ui, captured_doc, chat_history_manager, config, nav_context)
            end or nil,
        })
    end

    local document_menu = Menu:new{
        -- Select mode (attach_plan.md v1): same browser, tap selects-and-returns.
        -- The left options menu is hidden there — its domain/tag sub-browsers
        -- don't thread nav_context, so they can't select.
        title = nav_context.select_mode and _("Select chat to attach") or _("Chat History"),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        title_bar_left_icon = not nav_context.select_mode and "appbar.menu" or nil,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        onLeftButtonTap = function()
            self_ref:showDocumentMenuOptions(ui, chat_history_manager, config)
        end,
        -- Override onMenuSelect to prevent close_callback from firing on item tap.
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
    }
    -- close_callback: only fires from onCloseAllMenus (back/X button),
    -- NOT from item tap (we override onMenuSelect above).
    document_menu.close_callback = function()
        if self_ref.current_menu == document_menu then
            self_ref.current_menu = nil
        end
    end

    self.current_menu = document_menu
    logger.dbg("KOAssistant: Set current_menu to document_menu " .. tostring(document_menu))
    UIManager:show(document_menu)

    -- Restore page from navigation context (e.g., returning from chat list)
    if nav_context.documents_page and nav_context.documents_page > 1 then
        document_menu:onGotoPage(nav_context.documents_page)
    end
end

function ChatHistoryDialog:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    nav_context = nav_context or {}
    nav_context.level = "chats"
    nav_context.current_document = document

    local chats = chat_history_manager:getChatsUnified(ui, document.path)

    -- Launch-tag filter (device round 2026-08-15): the X-Ray browser's
    -- "X-Ray chats" row opens this list narrowed to chats launched from
    -- entity pages; everything else (tap → options → resume, holds) is the
    -- normal book-chat surface. The hamburger is suppressed while filtered —
    -- its rows (delete all, export all) act on ALL the book's chats.
    if nav_context.filter_launched_from then
        local filtered = {}
        for _idx, c in ipairs(chats) do
            if c.launched_from == nav_context.filter_launched_from then
                table.insert(filtered, c)
            end
        end
        chats = filtered
    end

    if #chats == 0 then
        UIManager:show(InfoMessage:new{
            text = nav_context.filter_launched_from
                and _("No matching chats found for this document")
                or _("No saved chats found for this document"),
            timeout = 2,
        })
        return
    end

    local menu_items = {}
    local self_ref = self

    for i, chat in ipairs(chats) do
        logger.dbg("Chat " .. i .. " ID: " .. (chat.id or "unknown") .. " - " .. (chat.title or "Untitled"))

        local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
        local title = listTitle(chat, "Untitled", nav_context.filter_launched_from)
        local model = chat.model or "Unknown"
        -- Shorten model name for display (strip date suffix)
        local short_model = model:gsub("%-20%d%d%d%d%d%d$", "")
        local msg_count = #(chat.messages or {})

        local preview = ""
        for msg_idx, msg in ipairs(chat.messages or {}) do
            if msg.role == "user" and not msg.is_context then
                local content = msg.content or ""
                preview = content:sub(1, 30)
                if #content > 30 then
                    preview = preview .. "..."
                end
                break
            end
        end

        -- Capture chat in closure
        local captured_chat = chat
        -- Add star prefix for starred chats
        local star_prefix = chat.starred and "\u{2605} " or ""
        -- Add chat emoji to level 2 items
        local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
        local chat_display = Constants.getEmojiText("\u{1F4AC}", star_prefix .. title .. " \u{00B7} " .. date_str, enable_emoji)

        table.insert(menu_items, {
            text = chat_display,
            -- Compact format: "model • count" (no "messages" text)
            mandatory = short_model .. " • " .. msg_count,
            mandatory_dim = true,
            help_text = preview,
            callback = function()
                -- Select mode (attach_plan.md v1): tap selects-and-returns instead
                -- of opening chat options. Build first — a refusal keeps the picker
                -- open. Special stores (General/Library) carry no book title.
                if nav_context.select_mode then
                    local A = require("koassistant.request.attachments")
                    local is_special = document.path == "__GENERAL_CHATS__"
                        or document.path == "__LIBRARY_CHATS__"
                    local entry, err = A.makeChat(captured_chat,
                        not is_special and document.title or nil)
                    if not entry then
                        UIManager:show(InfoMessage:new{ text = err })
                        return
                    end
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    nav_context.select_mode.on_select(entry)
                    return
                end
                logger.dbg("Chat selected: " .. (captured_chat.id or "unknown") .. " - " .. (captured_chat.title or "Untitled"))
                self_ref:showChatOptions(ui, document.path, captured_chat, chat_history_manager, config, document, nav_context, function()
                    self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                end)
            end,
        })
    end

    local chat_menu
    chat_menu = Menu:new{
        title = nav_context.select_mode
            and T(_("Select chat to attach: %1"), document.title)
            or nav_context.list_title
            or T(_("Chats: %1"), document.title),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        -- Select mode: the options menu carries destructive rows (delete all)
        -- — hidden while picking, back-arrow still navigates. Same while a
        -- launch-tag filter narrows the list (those rows act on ALL chats)
        title_bar_left_icon = (not nav_context.select_mode
            and not nav_context.filter_launched_from) and "appbar.menu" or nil,
        items_per_page = 8,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        align_baselines = false,
        with_dots = false,
        onLeftButtonTap = function()
            self_ref:showChatListMenuOptions(ui, document, chat_history_manager, config, nav_context)
        end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = function()
            safeClose(chat_menu)
            self_ref.current_menu = nil
            -- Launched from a book-scoped surface (book page round 2026-08-09):
            -- level-up returns to the LAUNCHER sitting underneath (it closes us
            -- and stops), not to the all-documents list — the book page is the
            -- level above this list in that cycle. Other entries keep the
            -- documents list as their up level.
            if nav_context and nav_context.close_on_up then return end
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
        end,
        close_callback = function()
            if self_ref.current_menu == chat_menu then
                self_ref.current_menu = nil
            end
        end,
    }

    -- Enable the return button by populating paths table
    -- This must be done after creation but before showing
    chat_menu.paths = chat_menu.paths or {}
    table.insert(chat_menu.paths, true)

    -- Force the return button to be visible and enabled
    -- The button starts hidden and disabled by default in Menu:init()
    -- We need to both show() it and enableDisable(true) after setting paths
    if chat_menu.page_return_arrow then
        chat_menu.page_return_arrow:show()
        chat_menu.page_return_arrow:enableDisable(true)
        logger.dbg("Chat history: Return arrow button shown and enabled")
    else
        logger.warn("Chat history: page_return_arrow not found")
    end

    self.current_menu = chat_menu
    logger.dbg("KOAssistant: Set current_menu to " .. tostring(chat_menu))
    UIManager:show(chat_menu)
end

--- Hold options for level 1 document items
function ChatHistoryDialog:showDocumentHoldOptions(ui, doc, chat_history_manager, config, nav_context)
    local self_ref = self
    local dialog
    local buttons = {}

    -- "Open Book" only for real book documents
    if doc.path ~= "__GENERAL_CHATS__" and doc.path ~= "__LIBRARY_CHATS__" then
        table.insert(buttons, {
            {
                text = _("Open Book"),
                callback = function()
                    safeClose(dialog)
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    local ReaderUI = require("apps/reader/readerui")
                    ReaderUI:showReader(doc.path)
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Delete All Chats"),
            callback = function()
                safeClose(dialog)
                UIManager:show(ConfirmBox:new{
                    text = T(_("Delete all chats for \"%1\"?\n\nThis action cannot be undone."), doc.title),
                    ok_text = _("Delete"),
                    ok_callback = function()
                        local deleted_count = chat_history_manager:deleteAllChatsForDocument(doc.path)
                        UIManager:show(InfoMessage:new{
                            text = T(_("Deleted %1 chat(s)"), deleted_count),
                            timeout = 2,
                        })
                        safeClose(self_ref.current_menu)
                        self_ref.current_menu = nil
                        self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                    end,
                })
            end,
        },
    })

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                safeClose(dialog)
            end,
        },
    })

    dialog = ButtonDialog:new{
        title = doc.title,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- Hold options for level 2 chat items (book documents only — "Open Book")
function ChatHistoryDialog:showChatOptions(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
    local Notification = require("ui/widget/notification")
    logger.dbg("KOAssistant: showChatOptions - self.current_menu = " .. tostring(self.current_menu))
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil

    if not chat or not chat.id then
        UIManager:show(InfoMessage:new{
            text = _("Error: Cannot load chat data."),
            timeout = 2,
        })
        return
    end

    -- IMPORTANT: Always reload chat from disk to get the latest version
    -- This prevents using stale cached data if the chat was modified elsewhere
    local fresh_chat = chat_history_manager:getChatById(document_path, chat.id)
    if fresh_chat then
        logger.dbg("ChatHistoryDialog: Reloaded fresh chat data for id: " .. chat.id)
        chat = fresh_chat
    else
        logger.warn("ChatHistoryDialog: Could not reload chat, using cached version")
    end

    local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
    local model = chat.model or "Unknown"
    local msg_count = #(chat.messages or {})

    local detailed_title = (chat.title or _("Untitled Chat")) .. "\n" ..
        _("Date:") .. " " .. date_str .. "\n" ..
        _("Model:") .. " " .. model .. "\n" ..
        _("Messages:") .. " " .. tostring(msg_count)

    local self_ref = self
    local dialog
    -- Capture the current menu reference NOW, before any callbacks run
    -- This ensures we can close it later even if self.current_menu changes
    local menu_to_close = self.current_menu

    -- Format tags for display
    local tags_display = ""
    if chat.tags and #chat.tags > 0 then
        local tag_strs = {}
        for _idx, t in ipairs(chat.tags) do
            table.insert(tag_strs, "#" .. t)
        end
        tags_display = table.concat(tag_strs, " ")
    end

    local buttons = {
        {
            {
                text = _("Continue Chat"),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    self_ref:continueChat(ui, document_path, chat, chat_history_manager, config, on_list_changed)
                end,
            },
            {
                text = _("Rename"),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    self_ref:showRenameDialog(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
                end,
            },
        },
        {
            {
                text = _("Tags") .. (tags_display ~= "" and ": " .. tags_display or ""),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    self_ref:showTagsManager(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
                end,
            },
            {
                text = _("Export"),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    self_ref:showExportOptions(document_path, chat.id, chat_history_manager, config)
                end,
            },
        },
    }

    -- Add Star / Pin row
    table.insert(buttons, {
        {
            text = chat.starred and _("Unstar") or _("Star"),
            callback = function()
                safeClose(dialog)
                self_ref.current_options_dialog = nil
                if chat.starred then
                    chat_history_manager:unstarChat(document_path, chat.id)
                    UIManager:show(Notification:new{
                        text = _("Chat unstarred"),
                        timeout = 2,
                    })
                else
                    chat_history_manager:starChat(document_path, chat.id)
                    UIManager:show(Notification:new{
                        text = _("Chat starred"),
                        timeout = 2,
                    })
                end
                -- Refresh chat list to update star indicator
                if on_list_changed then
                    on_list_changed()
                elseif document then
                    self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                end
            end,
        },
        {
            text_func = function()
                -- Check if last response is already pinned
                local PinnedManager = require("koassistant.artifacts.pinned_manager")
                local last_response = ""
                if chat.messages then
                    for i = #chat.messages, 1, -1 do
                        if chat.messages[i].role == "assistant" and chat.messages[i].content then
                            last_response = chat.messages[i].content
                            break
                        end
                    end
                end
                if last_response ~= "" then
                    local pinned = PinnedManager.getPinnedForDocument(document_path)
                    for _pidx, pin in ipairs(pinned) do
                        local pin_result = pin.result or ""
                        if pin_result:sub(-1) == "\n" then pin_result = pin_result:sub(1, -2) end
                        if pin_result == last_response then
                            return _("Unpin from Artifacts")
                        end
                    end
                end
                return _("Pin Last Response as Artifact")
            end,
            callback = function()
                safeClose(dialog)
                self_ref.current_options_dialog = nil
                -- Get last AI response and its preceding user prompt
                local last_response, last_prompt = "", ""
                if chat.messages then
                    for i = #chat.messages, 1, -1 do
                        if chat.messages[i].role == "assistant" and chat.messages[i].content and last_response == "" then
                            last_response = chat.messages[i].content
                            for j = i - 1, 1, -1 do
                                if chat.messages[j].role == "user" and not chat.messages[j].is_context then
                                    last_prompt = chat.messages[j].content or ""
                                    break
                                end
                            end
                            break
                        end
                    end
                end
                if last_response == "" then
                    UIManager:show(Notification:new{
                        text = _("No response to pin"),
                        timeout = 2,
                    })
                    return
                end
                local PinnedManager = require("koassistant.artifacts.pinned_manager")
                -- Check if already pinned
                local existing_pin_id = nil
                local pinned = PinnedManager.getPinnedForDocument(document_path)
                for _pidx, pin in ipairs(pinned) do
                    local pin_result = pin.result or ""
                    if pin_result:sub(-1) == "\n" then pin_result = pin_result:sub(1, -2) end
                    if pin_result == last_response then
                        existing_pin_id = pin.id
                        break
                    end
                end
                if existing_pin_id then
                    if PinnedManager.removePin(document_path, existing_pin_id) then
                        UIManager:show(Notification:new{
                            text = _("Unpinned from Artifacts"),
                            timeout = 2,
                        })
                    end
                else
                    -- Show naming dialog before pinning
                    local default_name = chat.title or chat.prompt_action or ""
                    local pin_name_dialog
                    pin_name_dialog = InputDialog:new{
                        title = _("Pin as Artifact"),
                        input = default_name,
                        input_hint = _("Enter a name for this artifact"),
                        input_type = "text",
                        allow_newline = false,
                        buttons = {{
                            {
                                text = _("Cancel"),
                                id = "close",
                                callback = function()
                                    UIManager:close(pin_name_dialog)
                                end,
                            },
                            {
                                text = _("Pin"),
                                is_enter_default = true,
                                callback = function()
                                    local name = pin_name_dialog:getInputText()
                                    UIManager:close(pin_name_dialog)
                                    if name and name ~= "" then
                                        name = name:sub(1, 80)
                                    else
                                        name = default_name ~= "" and default_name or _("Chat")
                                    end
                                    local entry = {
                                        id = PinnedManager.generateId(),
                                        name = name,
                                        action_id = chat.prompt_action or "chat",
                                        action_text = chat.prompt_action or _("Chat"),
                                        result = last_response,
                                        user_prompt = last_prompt,
                                        timestamp = os.time(),
                                        model = chat.model or "",
                                        provider = chat.provider,
                                        chat_id = chat.id,
                                        used_book_text = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_book_text,
                                        used_highlights = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_highlights,
                                        used_annotations = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_annotations,
                                        used_notebook = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_notebook,
                                        context_type = document_path == "__LIBRARY_CHATS__" and "library"
                                                       or (document_path == "__GENERAL_CHATS__" and "general" or "book"),
                                        book_title = chat.book_title,
                                        book_author = chat.book_author,
                                        document_path = document_path,
                                    }
                                    if PinnedManager.addPin(document_path, entry) then
                                        UIManager:show(Notification:new{
                                            text = _("Pinned to Artifacts"),
                                            timeout = 2,
                                        })
                                    else
                                        UIManager:show(Notification:new{
                                            text = _("Failed to pin"),
                                            timeout = 2,
                                        })
                                    end
                                end,
                            },
                        }},
                    }
                    UIManager:show(pin_name_dialog)
                    pin_name_dialog:onShowKeyboard()
                end
            end,
        },
    })

    -- Add "Open Book" row for book documents (not general/library)
    local is_book = document_path ~= "__GENERAL_CHATS__" and document_path ~= "__LIBRARY_CHATS__"
    if is_book then
        table.insert(buttons, {
            {
                text = _("Open Book"),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    local ReaderUI = require("apps/reader/readerui")
                    ReaderUI:showReader(document_path)
                end,
            },
            {
                text = _("Delete Chat"),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    self_ref:confirmDeleteWithClose(ui, document_path, chat.id, chat_history_manager, config, document, nav_context, menu_to_close, on_list_changed)
                end,
            },
        })
    else
        table.insert(buttons, {
            {
                text = _("Delete Chat"),
                callback = function()
                    safeClose(dialog)
                    self_ref.current_options_dialog = nil
                    self_ref:confirmDeleteWithClose(ui, document_path, chat.id, chat_history_manager, config, document, nav_context, menu_to_close, on_list_changed)
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Close"),
            callback = function()
                safeClose(dialog)
                self_ref.current_options_dialog = nil
            end,
        },
    })

    dialog = ButtonDialog:new{
        title = detailed_title,
        buttons = buttons,
    }

    self.current_options_dialog = dialog
    UIManager:show(dialog)
end

function ChatHistoryDialog:showRenameDialog(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
    local self_ref = self
    local rename_dialog

    rename_dialog = InputDialog:new{
        title = _("Rename Chat"),
        input = chat.title or _("Untitled Chat"),
        buttons = {
            {
                {
                    text = _("Close"),
                    id = "close",
                    callback = function()
                        UIManager:close(rename_dialog)
                    end,
                },
                {
                    text = _("Rename"),
                    callback = function()
                        local new_title = rename_dialog:getInputText()
                        UIManager:close(rename_dialog)

                        local success = chat_history_manager:renameChat(document_path, chat.id, new_title)

                        if success then
                            UIManager:show(InfoMessage:new{
                                text = _("Chat renamed successfully"),
                                timeout = 2,
                            })
                            -- Refresh the chat list
                            if on_list_changed then
                                on_list_changed()
                            elseif document then
                                self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                            end
                        else
                            UIManager:show(InfoMessage:new{
                                text = _("Failed to rename chat"),
                                timeout = 2,
                            })
                        end
                    end,
                },
            },
        },
    }

    UIManager:show(rename_dialog)
end

function ChatHistoryDialog:showTagsManager(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
    local self_ref = self
    local tags_dialog = nil  -- Track current dialog for proper closing

    -- Function to show the tags menu
    local function showTagsMenu()
        -- Close previous dialog if exists
        if tags_dialog then
            UIManager:close(tags_dialog)
            tags_dialog = nil
        end

        -- Reload chat to get latest tags
        local fresh_chat = chat_history_manager:getChatById(document_path, chat.id)
        if fresh_chat then
            chat = fresh_chat
        end

        local current_tags = chat.tags or {}
        local all_tags = chat_history_manager:getAllTags()

        local buttons = {}

        -- Show current tags with remove option
        if #current_tags > 0 then
            table.insert(buttons, {
                {
                    text = _("Current tags:"),
                    enabled = false,
                },
            })

            for ti, tag in ipairs(current_tags) do
                table.insert(buttons, {
                    {
                        text = "#" .. tag .. " ✕",
                        callback = function()
                            chat_history_manager:removeTagFromChat(document_path, chat.id, tag)
                            UIManager:show(InfoMessage:new{
                                text = T(_("Removed tag: %1"), tag),
                                timeout = 1,
                            })
                            UIManager:scheduleIn(0.3, showTagsMenu)
                        end,
                    },
                })
            end

            table.insert(buttons, {
                {
                    text = "────────────────────",
                    enabled = false,
                },
            })
        end

        -- Show existing tags that aren't on this chat (for quick add)
        local available_tags = {}
        for ti, tag in ipairs(all_tags) do
            local already_has = false
            for ci, current in ipairs(current_tags) do
                if current == tag then
                    already_has = true
                    break
                end
            end
            if not already_has then
                table.insert(available_tags, tag)
            end
        end

        if #available_tags > 0 then
            table.insert(buttons, {
                {
                    text = _("Add existing tag:"),
                    enabled = false,
                },
            })

            -- Show up to 5 existing tags for quick add
            local shown_tags = 0
            for ai, tag in ipairs(available_tags) do
                if shown_tags >= 5 then break end
                table.insert(buttons, {
                    {
                        text = "#" .. tag,
                        callback = function()
                            chat_history_manager:addTagToChat(document_path, chat.id, tag)
                            UIManager:show(InfoMessage:new{
                                text = T(_("Added tag: %1"), tag),
                                timeout = 1,
                            })
                            UIManager:scheduleIn(0.3, showTagsMenu)
                        end,
                    },
                })
                shown_tags = shown_tags + 1
            end

            table.insert(buttons, {
                {
                    text = "────────────────────",
                    enabled = false,
                },
            })
        end

        -- Add new tag button
        table.insert(buttons, {
            {
                text = _("+ Add new tag"),
                callback = function()
                    local tag_dialog
                    tag_dialog = InputDialog:new{
                        title = _("New Tag"),
                        input_hint = _("Enter tag name"),
                        buttons = {
                            {
                                {
                                    text = _("Close"),
                                    id = "close",
                                    callback = function()
                                        UIManager:close(tag_dialog)
                                        showTagsMenu()
                                    end,
                                },
                                {
                                    text = _("Add"),
                                    is_enter_default = true,
                                    callback = function()
                                        local new_tag = tag_dialog:getInputText()
                                        UIManager:close(tag_dialog)
                                        if new_tag and new_tag ~= "" then
                                            -- Remove # if user typed it
                                            new_tag = new_tag:gsub("^#", "")
                                            new_tag = new_tag:match("^%s*(.-)%s*$")  -- trim
                                            if new_tag ~= "" then
                                                chat_history_manager:addTagToChat(document_path, chat.id, new_tag)
                                                UIManager:show(InfoMessage:new{
                                                    text = T(_("Added tag: %1"), new_tag),
                                                    timeout = 1,
                                                })
                                            end
                                        end
                                        UIManager:scheduleIn(0.3, showTagsMenu)
                                    end,
                                },
                            },
                        },
                    }
                    UIManager:show(tag_dialog)
                    tag_dialog:onShowKeyboard()
                end,
            },
        })

        -- Done button
        table.insert(buttons, {
            {
                text = _("Done"),
                callback = function()
                    -- Close the tags dialog
                    if tags_dialog then
                        UIManager:close(tags_dialog)
                        tags_dialog = nil
                    end
                    -- Go back to chat options with refreshed chat data
                    self_ref:showChatOptions(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
                end,
            },
        })

        tags_dialog = ButtonDialog:new{
            title = _("Manage Tags"),
            buttons = buttons,
        }
        self_ref.current_options_dialog = tags_dialog
        UIManager:show(tags_dialog)
    end

    showTagsMenu()
end

-- Show tags menu for use from chat viewer (simpler version without nav context)
function ChatHistoryDialog:showTagsMenuForChat(document_path, chat_id, chat_history_manager)
    local self_ref = self
    local tags_dialog = nil  -- Track current dialog for proper closing

    local function showTagsMenu()
        -- Close previous dialog if exists
        if tags_dialog then
            UIManager:close(tags_dialog)
            tags_dialog = nil
        end

        -- Get fresh chat data
        local chat = chat_history_manager:getChatById(document_path, chat_id)
        if not chat then
            UIManager:show(InfoMessage:new{
                text = _("Chat not found"),
                timeout = 2,
            })
            return
        end

        local current_tags = chat.tags or {}
        local all_tags = chat_history_manager:getAllTags()

        local buttons = {}

        -- Show current tags with remove option
        if #current_tags > 0 then
            table.insert(buttons, {
                {
                    text = _("Current tags:"),
                    enabled = false,
                },
            })

            for _idx, tag in ipairs(current_tags) do
                table.insert(buttons, {
                    {
                        text = "#" .. tag .. " ✕",
                        callback = function()
                            chat_history_manager:removeTagFromChat(document_path, chat_id, tag)
                            UIManager:show(InfoMessage:new{
                                text = T(_("Removed tag: %1"), tag),
                                timeout = 1,
                            })
                            UIManager:scheduleIn(0.3, showTagsMenu)
                        end,
                    },
                })
            end

            table.insert(buttons, {
                {
                    text = "────────────────────",
                    enabled = false,
                },
            })
        end

        -- Show existing tags that aren't on this chat (for quick add)
        local available_tags = {}
        for _idx, tag in ipairs(all_tags) do
            local already_has = false
            for _j, current in ipairs(current_tags) do
                if current == tag then
                    already_has = true
                    break
                end
            end
            if not already_has then
                table.insert(available_tags, tag)
            end
        end

        if #available_tags > 0 then
            table.insert(buttons, {
                {
                    text = _("Add existing tag:"),
                    enabled = false,
                },
            })

            -- Show up to 5 existing tags for quick add
            local shown_tags = 0
            for _idx, tag in ipairs(available_tags) do
                if shown_tags >= 5 then break end
                table.insert(buttons, {
                    {
                        text = "#" .. tag,
                        callback = function()
                            chat_history_manager:addTagToChat(document_path, chat_id, tag)
                            UIManager:show(InfoMessage:new{
                                text = T(_("Added tag: %1"), tag),
                                timeout = 1,
                            })
                            UIManager:scheduleIn(0.3, showTagsMenu)
                        end,
                    },
                })
                shown_tags = shown_tags + 1
            end

            table.insert(buttons, {
                {
                    text = "────────────────────",
                    enabled = false,
                },
            })
        end

        -- Add new tag button
        table.insert(buttons, {
            {
                text = _("+ Add new tag"),
                callback = function()
                    local tag_input
                    tag_input = InputDialog:new{
                        title = _("New Tag"),
                        input_hint = _("Enter tag name"),
                        buttons = {
                            {
                                {
                                    text = _("Cancel"),
                                    id = "close",
                                    callback = function()
                                        UIManager:close(tag_input)
                                        showTagsMenu()
                                    end,
                                },
                                {
                                    text = _("Add"),
                                    is_enter_default = true,
                                    callback = function()
                                        local new_tag = tag_input:getInputText()
                                        UIManager:close(tag_input)
                                        if new_tag and new_tag ~= "" then
                                            -- Remove # if user typed it
                                            new_tag = new_tag:gsub("^#", "")
                                            new_tag = new_tag:match("^%s*(.-)%s*$")  -- trim
                                            if new_tag ~= "" then
                                                chat_history_manager:addTagToChat(document_path, chat_id, new_tag)
                                                UIManager:show(InfoMessage:new{
                                                    text = T(_("Added tag: %1"), new_tag),
                                                    timeout = 1,
                                                })
                                            end
                                        end
                                        UIManager:scheduleIn(0.3, showTagsMenu)
                                    end,
                                },
                            },
                        },
                    }
                    UIManager:show(tag_input)
                    tag_input:onShowKeyboard()
                end,
            },
        })

        -- Done button
        table.insert(buttons, {
            {
                text = _("Done"),
                callback = function()
                    if tags_dialog then
                        UIManager:close(tags_dialog)
                        tags_dialog = nil
                    end
                end,
            },
        })

        tags_dialog = ButtonDialog:new{
            title = _("Manage Tags"),
            buttons = buttons,
        }
        UIManager:show(tags_dialog)
    end

    showTagsMenu()
end

function ChatHistoryDialog:continueChat(ui, document_path, chat, chat_history_manager, config, on_list_changed)
    if not chat or not chat.id then
        UIManager:show(InfoMessage:new{
            text = _("Error: Cannot load chat data."),
            timeout = 2,
        })
        return
    end

    -- IMPORTANT: Always reload chat from disk to ensure we have the latest version
    -- This is critical to prevent data loss from stale cached data
    local fresh_chat = chat_history_manager:getChatById(document_path, chat.id)
    if fresh_chat then
        logger.dbg("continueChat: Using fresh chat data with " .. #(fresh_chat.messages or {}) .. " messages")
        chat = fresh_chat
    else
        logger.warn("continueChat: Could not reload chat from disk, using provided data")
    end

    -- Track this as the last opened chat
    chat_history_manager:setLastOpenedChat(document_path, chat.id)

    -- Close any existing chat viewer
    safeClose(self.current_chat_viewer)
    self.current_chat_viewer = nil

    config = config or {}
    config.features = config.features or {}
    -- Shared-table hygiene: clear per-chat Send transients that persist on the
    -- shared module-level configuration (underscore keys survive disk sync) —
    -- the resumed chat's OWN state is restored from chat.control_state below
    -- (chats saved without it follow the globals/posture, the old behavior). A
    -- stale _tools_active would silently override the tools posture both ways here;
    -- a stale _spoiler_free_active would clamp/unclamp the tool reading scope with
    -- ANOTHER chat's chip (C4 revised: resumed chats carry no session pin — the
    -- live turn-level nudge and the tool clamp re-resolve research/book/global at
    -- each send); a stale _spoiler_live would drag another chat's ELIGIBILITY onto
    -- this one (its own comes back from control_state / the book-chat default).
    config.features._tools_active = nil
    config.features._spoiler_free_active = nil
    config.features._spoiler_live = nil
    config.features._web_search_active = nil
    config.features._chat_view_mode = nil
    -- Stale X-Ray-chat marker from a prior freeform send would mislabel this
    -- chat's reply Tools toggle "N/A (X-Ray)" AND silently suppress tools in
    -- shouldUse — resumed chats are never X-Ray chats.
    config.features._xray_chat_active = nil
    -- Quick controls (controls_parity_plan.md §10): resumed chats follow the global
    -- settings too — clear the dispatch consumables and any lingering chip state.
    config.features._quick_answer_active = nil
    config.features._reasoning_override_active = nil
    config.features._model_override_active = nil
    config.features._session_quick_answer = nil
    config.features._session_reasoning = nil
    config.features._session_model = nil
    config.features._session_language = nil

    -- Private per-resume copy (parity §8c): the passed config is usually the
    -- shared module table, and reply-time Quick overrides (model/reasoning —
    -- applyQuickReplyOverrides) mutate the chat's config at dispatch. The
    -- clears above ran on the SHARED table on purpose (that hygiene predates
    -- this copy); everything below — including all reply closures — captures
    -- the private copy, so this chat can never mutate the module config.
    do
        local src = config
        config = {}
        for k, v in pairs(src) do
            if type(v) ~= "table" then
                config[k] = v
            else
                config[k] = {}
                for k2, v2 in pairs(v) do config[k][k2] = v2 end
            end
        end
        config.features._quick_reply_private = true
        -- A resumed chat keeps its saved id as its conversation id (B285 / #107)
        config.conversation_id = chat.id
        -- The chat's book, for its notebook save and its selection tools: on
        -- the private copy alone. Written on the passed table (the plugin's
        -- shared one) it stayed there, and every artifact window opened later
        -- took it for its own book (the shared-state map, 2026-11-12)
        config.document_path = document_path
    end

    -- Reactivate the chat's saved control state (parity §8c persistence,
    -- maintainer 2026-07-20: resume should REACTIVATE the chat's controls,
    -- not lock them). Restored onto the private copy as ordinary session
    -- state: the reply ⚡/Web/Tools controls can still change everything, and
    -- applyQuickReplyOverrides applies model/reasoning at reply dispatch. A
    -- vanished provider/key fails politely at send (established pattern).
    -- Chats saved before this feature have no control_state → globals, as before.
    local cs = chat.control_state
    if cs then
        if cs.quick_answer ~= nil then
            config.features._session_quick_answer = cs.quick_answer
        end
        if cs.reasoning and cs.reasoning.force then
            config.features._session_reasoning = { force = cs.reasoning.force }
        end
        if cs.model and cs.model.provider then
            config.features._session_model = {
                provider = cs.model.provider, model = cs.model.model,
            }
        end
        -- The AI response language picked for the chat (B893)
        if type(cs.language) == "string" and cs.language ~= "" then
            config.features._session_language = cs.language
        end
        if cs.web_search ~= nil then
            config.enable_web_search = cs.web_search
        end
        if cs.tools ~= nil then
            config.features._tools_active = cs.tools
        end
        -- Spoiler protection (C4 revised — live turn-level): restore ELIGIBILITY
        -- only; posture and position resolve fresh at every send in
        -- BookToolRunner.queryWith. An explicit false (artifact chat) restores as
        -- false — the legacy fallback below must not overwrite it. The old
        -- cs.spoiler_free value (one-day C4 v1) is deliberately ignored.
        -- SENTINEL GUARD (device log 2026-08-12, "live spoiler line appended —
        -- book: ?"): general/library chats must NEVER restore eligible — chats
        -- saved while the sentinel bug below was live carry a poisoned
        -- spoiler_live=true, so the guard sits on the restore, not just the
        -- default.
        if cs.spoiler_live ~= nil then
            config.features._spoiler_live = cs.spoiler_live == true
                and document_path ~= "__GENERAL_CHATS__"
                and document_path ~= "__LIBRARY_CHATS__"
        end
        -- Per-chat view mode: a tapped MD/TXT persists with the chat
        -- (2026-08-12); showChatViewer applies it via render_markdown_override
        if cs.render_markdown ~= nil then
            config.features._chat_view_mode = cs.render_markdown == true
        end
    end
    -- C4 revised, legacy saves (no control_state, or one without the field): book
    -- chats default to ELIGIBLE — protection must not fail open on a protected
    -- book; a pre-revision artifact chat may regain the line on resume (accepted,
    -- noted in the plan). document_path is the book-chat marker here — but the
    -- GENERAL/LIBRARY store SENTINELS are truthy document_paths too, and this
    -- default marked general chats eligible (THE 2026-08-12 device-log leak:
    -- "live spoiler line appended — progress: none book: ?" in a general chat).
    if config.features._spoiler_live == nil and document_path
            and document_path ~= "__GENERAL_CHATS__"
            and document_path ~= "__LIBRARY_CHATS__" then
        config.features._spoiler_live = true
    end

    -- Restore system prompt metadata for debug display (if available from saved chat)
    if chat.system_metadata then
        config.system = chat.system_metadata
    end

    -- Mini-bake (injection_gating_audit): a resumed chat never passes through
    -- buildUnifiedRequestConfig, so without this its replies reach the wire with
    -- api_params = nil — no reasoning resolution at all (a thinking-by-default
    -- model silently ignores the user's Minimal stance) and no default
    -- temperature. Same layering as the bake minus the action layer; reply-time
    -- ⚡ picks re-resolve on top via applyQuickReplyOverrides (it stashes and
    -- restores this baseline, and no-ops when the chat carries no picks). The
    -- saved system prompt (system_metadata above) is deliberately kept.
    do
        local ModelConstraints = require("koassistant.request.model_constraints")
        local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
        config.api_params = {}
        if config.features.default_temperature then
            config.api_params.temperature = config.features.default_temperature
        end
        local bake_provider = config.provider or config.default_provider or "anthropic"
        -- One model id per request (audit B3): the shared resolver, the same one
        -- the size guards and the dispatch use (covers custom providers too,
        -- which Defaults.ProviderDefaults never did).
        local bake_model = ModelConstraints.dispatchModel({
            provider = bake_provider, model = config.model, features = config.features })
        bake_model = require("koassistant.request.model_lists").retiredReplacement(bake_provider, bake_model)
            or bake_model
        local sr = config.features._session_reasoning
        if sr and sr.follow then sr = nil end
        local decision = ModelConstraints.resolveReasoning(bake_provider, bake_model, {
            global_stance = ReasoningPrefs.getStance(config.features),
            model_pref = ReasoningPrefs.getModelPref(config.features, bake_provider, bake_model),
            session_override = sr
                or ((config.features._session_quick_answer == true
                    and config.features.quick_preset_reasoning_off ~= false)
                    and { force = "off" } or nil),
        })
        config.api_params._reasoning = decision
        ModelConstraints.applyReasoningParams(bake_provider, config.api_params, decision)
    end

    -- Build chat_metadata for restoring cache/truncation notices
    local chat_metadata = nil
    if chat.used_cache or chat.book_text_truncated or chat.unavailable_data
            or chat.launched_from or chat.action_id then
        chat_metadata = {
            used_cache = chat.used_cache,
            cached_progress = chat.cached_progress,
            cache_action_id = chat.cache_action_id,
            book_text_truncated = chat.book_text_truncated,
            book_text_coverage_start = chat.book_text_coverage_start,
            book_text_coverage_end = chat.book_text_coverage_end,
            unavailable_data = chat.unavailable_data,
            -- Launch tag survives resume → re-save round-trips
            launched_from = chat.launched_from,
            -- and so does the action that started the chat
            action_id = chat.action_id,
        }
    end

    local history
    local ok, err = pcall(function()
        history = MessageHistory:fromSavedMessages(chat.messages, chat.model, chat.id, chat.prompt_action, chat.launch_context, chat_metadata)
    end)

    if ok and history then
        history.created_at = chat.timestamp
    end

    if not ok or not history then
        logger.warn("Failed to load message history: " .. (err or "unknown error"))
        UIManager:show(InfoMessage:new{
            text = _("Error: Failed to load chat messages."),
            timeout = 2,
        })
        return
    end

    local self_ref = self

    -- Get stored highlighted text for display toggle (available for chats saved after this feature)
    local chat_highlighted_text = chat.original_highlighted_text or ""

    -- The provider this chat's stored context has gone to with the reader's
    -- knowledge: the one that answered it when it was saved (chat.provider),
    -- then whichever answers a reply made here. A reply that goes to another
    -- one is asked first (B806: a model picked in the chat window).
    local answered_provider
    -- A chat reopened from the history is judged at its FIRST REPLY, never
    -- when it is opened (opening it sends nothing): until a reply has passed
    -- the question, the next one is checked by the resume's whole rule
    -- (DataAccess.beforeReply, spec.resumed).
    local resume_pending = true

    -- addMessage now accepts an optional callback for async streaming
    -- @param message string: The user's message
    -- @param is_context boolean: Whether this is a context message (hidden from display)
    -- @param on_complete function: Optional callback(success, answer, error) for streaming
    -- @param send_cfg table: what this one send goes out with (default: the chat's config)
    -- @return answer string (non-streaming) or nil (streaming - result via callback)
    local function addMessage(message, is_context, on_complete, send_cfg)
        send_cfg = send_cfg or config
        if not message or message == "" then
            logger.warn("KOAssistant: addMessage called with empty message")
            if on_complete then on_complete(false, nil, "Empty message") end
            return nil
        end

        logger.dbg("KOAssistant: Adding user message to history, length: " .. #message)
        history:addUserMessage(message, is_context)

        -- Use callback pattern for streaming support
        logger.dbg("KOAssistant: Calling queryChatGPT with " .. #history:getMessages() .. " messages")
        -- Pass plugin settings so GUI-entered API keys take priority over apikeys.lua.
        -- Without settings, getApiKey() skips the GUI keys and falls back to apikeys.lua,
        -- which can return an unfilled sample placeholder (e.g. YOUR_DEEPSEEK_API_KEY) and
        -- produce a provider 401 ("****_KEY is invalid"). See issue #82.
        local plugin = ui and ui.koassistant
        -- Only enable book tools when the currently open document matches this chat's book.
        -- A continued chat opened from the file browser may run against a different (or no) ui.document.
        local tool_ui = (ui and ui.document and ui.document.file == document_path) and ui or nil
        local answer_result = BookToolRunner.queryWith(queryChatGPT,
            require("koassistant.ui.data_access").sendableMessages(history:getMessages(), config.features),
            send_cfg, function(success, answer, err, reasoning, web_search_used)
            logger.dbg("KOAssistant: queryChatGPT callback - success: " .. tostring(success) .. ", answer length: " .. tostring(answer and #answer or 0) .. ", err: " .. tostring(err))
            -- Only save if we got a non-empty answer
            if success and answer and answer ~= "" then
                -- Reasoning only passed for non-streaming responses when model actually used it
                history:addAssistantMessage(answer, history:getModel() or (config and config.model), reasoning, ConfigHelper:buildDebugInfo(send_cfg), web_search_used)
                answered_provider = config.provider or config.default_provider or answered_provider

                -- Auto-save continued chats
                if config.features.auto_save_all_chats ~= false or config.features.auto_save_chats ~= false then
                    -- Reload fresh metadata from disk to pick up any
                    -- changes made via the tag/rename/star UI during this session
                    local fresh = chat_history_manager:getChatById(document_path, chat.id)
                    local save_tags = (fresh and fresh.tags) or chat.tags or {}
                    local save_title = (fresh and fresh.title) or chat.title
                    local save_starred = fresh and fresh.starred

                    local save_ok
                    -- Check storage version and route to appropriate method
                    -- v2: DocSettings-based storage
                    local chat_data = {
                        id = chat.id,
                        title = save_title,
                        document_path = document_path,
                        timestamp = os.time(),
                        messages = history:getMessages(),
                        model = history:getModel(),
                        metadata = {id = chat.id},
                        book_title = chat.book_title,
                        book_author = chat.book_author,
                        prompt_action = history.prompt_action,
                        action_id = chat.action_id or history.action_id,
                        launch_context = chat.launch_context,
                        -- where the chat was started (an X-Ray entry, a saved
                        -- result): the store replaces the record whole, and
                        -- without it a continued chat left the X-Ray chats row (B822)
                        launched_from = chat.launched_from or history.launched_from,
                        domain = chat.domain,
                        tags = save_tags,
                        starred = save_starred,
                        original_highlighted_text = chat.original_highlighted_text,
                        -- Preserve system prompt metadata for debug display
                        system_metadata = chat.system_metadata,
                        -- Per-chat control state, captured LIVE from the resumed
                        -- config (reflects reply-time changes — parity §8c)
                        control_state = chat_history_manager.captureControlState(config),
                        -- Preserve cache continuation info
                        used_cache = chat.used_cache,
                        cached_progress = chat.cached_progress,
                        cache_action_id = chat.cache_action_id,
                        -- Preserve book text truncation info
                        book_text_truncated = chat.book_text_truncated,
                        book_text_coverage_start = chat.book_text_coverage_start,
                        book_text_coverage_end = chat.book_text_coverage_end,
                        -- Preserve unavailable data info
                        unavailable_data = chat.unavailable_data,
                        -- the kinds the context carried, and the provider the chat goes to now (B395 slice 5)
                        data_kinds = chat.data_kinds,
                        provider = config.provider or config.default_provider or chat.provider,
                    }

                    if document_path == "__GENERAL_CHATS__" then
                        save_ok = chat_history_manager:saveGeneralChat(chat_data)
                    elseif document_path == "__LIBRARY_CHATS__" then
                        -- saveChatToDocSettings rejects the library sentinel; without this
                        -- branch every resumed-library-chat save was silently lost (audit C1)
                        save_ok = chat_history_manager:saveLibraryChat(chat_data)
                    else
                        save_ok = chat_history_manager:saveChatToDocSettings(ui, chat_data)
                    end

                    if not save_ok then
                        logger.warn("KOAssistant: Failed to save updated chat")
                    end
                end
            elseif success and (not answer or answer == "") then
                -- Streaming returned success but empty content - treat as error
                logger.warn("KOAssistant: Got success but empty answer, treating as error")
                success = false
                err = err or _("No response received from AI")
            end
            if not success then
                -- Cancelled/failed: roll the unanswered question back out of the
                -- history so it can't ride into the next request.
                history:removeLastUserMessage()
            end
            -- Call the completion callback
            if on_complete then on_complete(success, answer, err) end
        end, plugin, tool_ui)

        -- For non-streaming, return the result directly
        if not isStreamingInProgress(answer_result) then
            return answer_result
        end
        return nil -- Streaming will update via callback
    end

    local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
    local msg_count = #(chat.messages or {})
    local model = chat.model or "AI"
    -- Shorten model name for display
    local short_model = model:gsub("%-20%d%d%d%d%d%d$", "")

    -- Compact title: "Title • date • model • count"
    local detailed_title = (chat.title or _("Untitled")) .. " • " ..
                          date_str .. " • " ..
                          short_model .. " • " ..
                          tostring(msg_count)

    local function showLoadingDialog()
        local loading = InfoMessage:new{
            text = _("Loading..."),
            timeout = 0.1
        }
        UIManager:show(loading)
    end

    -- Pin/Star helpers (closures shared by callbacks and state checkers)
    local function getLastResponseAndPrompt()
        local msgs = history:getMessages()
        if not msgs then return "", "" end
        local last_response, last_prompt = "", ""
        for i = #msgs, 1, -1 do
            if msgs[i].role == "assistant" and msgs[i].content and last_response == "" then
                last_response = msgs[i].content
                for j = i - 1, 1, -1 do
                    if msgs[j].role == "user" and not msgs[j].is_context then
                        last_prompt = msgs[j].content or ""
                        break
                    end
                end
                break
            end
        end
        return last_response, last_prompt
    end

    local function getPinState()
        local last_response = getLastResponseAndPrompt()
        if last_response == "" then return false, nil end
        local ok_pm, PinnedManager = pcall(require, "koassistant.artifacts.pinned_manager")
        if not ok_pm or not PinnedManager then return false, nil end
        local pinned = PinnedManager.getPinnedForDocument(document_path)
        for _idx, pin in ipairs(pinned) do
            -- Strip trailing newline from loaded content (writeLongString legacy)
            local pin_result = pin.result or ""
            if pin_result:sub(-1) == "\n" then
                pin_result = pin_result:sub(1, -2)
            end
            if pin_result == last_response then
                return true, pin.id
            end
        end
        return false, nil
    end

    local function getStarState()
        if not history.chat_id then return false end
        local fresh = chat_history_manager:getChatById(document_path, history.chat_id)
        return fresh and fresh.starred == true or false
    end

    -- Function to create and show the chat viewer
    -- state param for rotation: the viewer's captureState()
    -- session_web_search param: preserved session web search override (nil/true/false)
    local function showChatViewer(content_text, state, session_web_search, session_tools, render_mode)
        -- Always close existing viewer first
        safeClose(self_ref.current_chat_viewer)
        self_ref.current_chat_viewer = nil

        -- Note: launch context is now included in createResultText() via history.launch_context
        local display_text = content_text or (state and state.text) or history:createResultText(chat_highlighted_text, config)

        -- Per-chat view mode (device round 2026-08-12 — the RESUMED-chat reply
        -- path was the surface the override chain missed): reply recreations
        -- pass the tapped mode via render_mode, rotation restores it from the
        -- captured state, and the chat's SAVED mode (control_state, restored
        -- into _chat_view_mode by continueChat) covers the initial open; nil =
        -- follow the global default. Values can be legitimately FALSE, so no
        -- `or` chains here.
        local mode_override = render_mode
        if mode_override == nil and config and config.features
                and config.features._chat_view_mode ~= nil then
            mode_override = config.features._chat_view_mode
        end
        if state and state.render_markdown ~= nil then
            mode_override = state.render_markdown
        end

        -- Default ON since 2026-08-12 (matches the automatic reply landing)
        local scroll_setting_enabled = not (config and config.features and config.features.scroll_to_last_message == false)
        -- Only scroll to last question if there are multiple responses (not for single-turn chats)
        local has_multiple_turns = history and history.getAssistantTurnCount and history:getAssistantTurnCount() > 1
        local viewer = ChatGPTViewer:new{
            title = detailed_title,
            text = display_text,
            -- Show last exchange on initial open if setting enabled AND there are multiple turns
            scroll_to_last_question = state == nil and scroll_setting_enabled and has_multiple_turns,
            scroll_to_bottom = state == nil and not (scroll_setting_enabled and has_multiple_turns),
            render_markdown_override = mode_override,
            configuration = config,
            original_history = history,
            original_highlighted_text = chat_highlighted_text,
            session_web_search_override = session_web_search,  -- Preserve session override
            session_tools_override = session_tools,  -- Preserve session override (parity slice (b))
            _plugin = ui and ui.koassistant,  -- For text selection dictionary lookup
            _ui = ui,  -- For text selection dictionary lookup
            settings_callback = function(path, value)
                local plugin = ui and ui.koassistant
                if not plugin then
                    local top_widget = UIManager:getTopmostVisibleWidget()
                    if top_widget and top_widget.ui and top_widget.ui.koassistant then
                        plugin = top_widget.ui.koassistant
                    end
                end

                if plugin and plugin.settings then
                    local parts = {}
                    for part in path:gmatch("[^.]+") do
                        table.insert(parts, part)
                    end

                    if #parts == 1 then
                        plugin.settings:saveSetting(parts[1], value)
                    elseif #parts == 2 then
                        local group = plugin.settings:readSetting(parts[1]) or {}
                        group[parts[2]] = value
                        plugin.settings:saveSetting(parts[1], group)
                    end
                    plugin.settings:flush()

                    if config and config.features and parts[1] == "features" and parts[2] == "show_debug_in_chat" then
                        config.features.show_debug_in_chat = value
                    end
                end
            end,
            update_debug_callback = function(show_debug)
                if history and history.show_debug_in_chat ~= nil then
                    history.show_debug_in_chat = show_debug
                end
            end,
            -- (without: as in the dialogs module's reply)
            onAskQuestion = function(self_viewer, question, access_ok, without)
                -- Store session overrides before viewer is closed
                local viewer_web_search = self_viewer.session_web_search_override
                local viewer_tools = self_viewer.session_tools_override
                -- Tapped view mode rides the reply like the other session state
                local viewer_mode = self_viewer.render_markdown

                -- Reply-time Quick overrides (parity §8c): config here is the
                -- private per-resume copy (see continueChat) — apply directly,
                -- BEFORE the explicit Web/Tools toggles below so those win.
                -- No-op when no ⚡/menu pick was made on this chat.
                require("koassistant.ui.dialogs").applyQuickReplyOverrides(config, ui and ui.koassistant)

                -- The first reply of a reopened chat, and any reply that goes to
                -- another provider than the one that answered this chat last,
                -- is asked first (B395 slice 5, B806): what the chat was given
                -- is about to go out again. Cancel keeps the typed reply.
                if not access_ok and require("koassistant.ui.data_access").beforeReply(ui and ui.koassistant, {
                        history = {
                            data_kinds = chat.data_kinds,
                            provider = answered_provider or chat.provider,
                            getMessages = function() return history:getMessages() end,
                        },
                        features = config.features,
                        provider = config.provider or config.default_provider,
                        path = (document_path ~= "__GENERAL_CHATS__" and document_path ~= "__LIBRARY_CHATS__")
                            and document_path or nil,
                        ui = ui,
                        resumed = resume_pending,
                        on_cancel = function() self_viewer.reply_draft = question end,
                    }, function() self_viewer.onAskQuestion(self_viewer, question, true) end) then
                    return
                end
                -- (this reply goes out with the reader's yes, or needed none)
                resume_pending = false

                -- Apply session web search override if set on the viewer
                if viewer_web_search ~= nil then
                    config.enable_web_search = viewer_web_search
                end
                -- Apply session tools override (Reply-dialog Tools toggle —
                -- parity slice (b)): read at dispatch by BookToolRunner.shouldUse
                if viewer_tools ~= nil then
                    config.features = config.features or {}
                    config.features._tools_active = viewer_tools
                end

                local D = require("koassistant.ui.dialogs")
                local send_cfg = without and D.withoutExtras(config, without) or config

                showLoadingDialog()

                UIManager:nextTick(function()
                    -- Use callback pattern for streaming support
                    local function onResponseComplete(success, answer, err)
                        if success and answer then
                            local new_content = history:createResultText(chat_highlighted_text, config)
                            showChatViewer(new_content, nil, viewer_web_search, viewer_tools, viewer_mode)
                        else
                            local tool_ui = (ui and ui.document and ui.document.file == document_path) and ui or nil
                            D.showReplyError(function()
                                return self_ref.current_chat_viewer or self_viewer
                            end, question, err, D.retryOffer(send_cfg, tool_ui), function(window, dropped)
                                window.onAskQuestion(window, question, true, dropped or without)
                            end)
                        end
                    end

                    -- Attach chip on replies (parity slice (b)) — RESUMED-chat path:
                    -- staged attachments ride as their own is_context message BEFORE the
                    -- reply turn, then the module list clears (a resumed reply has no
                    -- fresh-dialog-open to clear it). Mirrors the fresh-chat onAskQuestion
                    -- in dialogs; without this, a continued chat injected nothing and the
                    -- chip kept showing the stale attachment. Inline require (module boundary).
                    do
                        local A = require("koassistant.request.attachments")
                        -- The notebook's consent, again, for the provider this reply
                        -- goes to: the reply overrides above can re-point it (B396 b)
                        local attach_msg = A.buildMessage(A.forProvider(A.getList(),
                            config.features, config.provider or config.default_provider, ui))
                        if attach_msg then
                            history:addUserMessage(attach_msg, true)
                            A.clear()
                        end
                    end

                    local answer = addMessage(question, false, onResponseComplete, send_cfg)

                    -- For non-streaming, the answer is returned directly and callback was already called
                    -- For streaming, answer is nil and callback will be called when stream completes
                end)
            end,
            save_callback = function()
                if config.features.auto_save_all_chats ~= false then
                    UIManager:show(InfoMessage:new{
                        text = _("Auto-save is enabled in settings"),
                        timeout = 2,
                    })
                elseif config.features.auto_save_chats ~= false then
                    UIManager:show(InfoMessage:new{
                        text = _("Continued chats are automatically saved"),
                        timeout = 2,
                    })
                else
                    -- Reload fresh metadata from disk to pick up any
                    -- changes made via the tag/rename/star UI during this session
                    local fresh = chat_history_manager:getChatById(document_path, chat.id)
                    local save_tags = (fresh and fresh.tags) or chat.tags or {}
                    local save_title = (fresh and fresh.title) or chat.title
                    local save_starred = fresh and fresh.starred

                    local save_ok
                    -- Check storage version and route to appropriate method
                    -- v2: DocSettings-based storage
                    local chat_data = {
                        id = chat.id,
                        title = save_title,
                        document_path = document_path,
                        timestamp = os.time(),
                        messages = history:getMessages(),
                        model = history:getModel(),
                        metadata = {id = chat.id},
                        book_title = chat.book_title,
                        book_author = chat.book_author,
                        prompt_action = history.prompt_action,
                        action_id = chat.action_id or history.action_id,
                        launch_context = chat.launch_context,
                        -- where the chat was started (an X-Ray entry, a saved
                        -- result): the store replaces the record whole, and
                        -- without it a continued chat left the X-Ray chats row (B822)
                        launched_from = chat.launched_from or history.launched_from,
                        domain = chat.domain,
                        tags = save_tags,
                        starred = save_starred,
                        original_highlighted_text = chat.original_highlighted_text,
                        -- Preserve system prompt metadata for debug display
                        system_metadata = chat.system_metadata,
                        -- Per-chat control state, captured LIVE from the resumed
                        -- config (reflects reply-time changes — parity §8c)
                        control_state = chat_history_manager.captureControlState(config),
                        -- Preserve cache continuation info
                        used_cache = chat.used_cache,
                        cached_progress = chat.cached_progress,
                        cache_action_id = chat.cache_action_id,
                        -- Preserve book text truncation info
                        book_text_truncated = chat.book_text_truncated,
                        book_text_coverage_start = chat.book_text_coverage_start,
                        book_text_coverage_end = chat.book_text_coverage_end,
                        -- Preserve unavailable data info
                        unavailable_data = chat.unavailable_data,
                        -- the kinds the context carried, and the provider the chat goes to now (B395 slice 5)
                        data_kinds = chat.data_kinds,
                        provider = config.provider or config.default_provider or chat.provider,
                    }

                    if document_path == "__GENERAL_CHATS__" then
                        save_ok = chat_history_manager:saveGeneralChat(chat_data)
                    elseif document_path == "__LIBRARY_CHATS__" then
                        -- saveChatToDocSettings rejects the library sentinel; without this
                        -- branch every resumed-library-chat save was silently lost (audit C1)
                        save_ok = chat_history_manager:saveLibraryChat(chat_data)
                    else
                        save_ok = chat_history_manager:saveChatToDocSettings(ui, chat_data)
                    end

                    UIManager:show(InfoMessage:new{
                        text = save_ok and _("Chat saved") or _("Failed to save chat"),
                        timeout = 2,
                    })
                end
            end,
            export_callback = function()
                -- Copy chat using user's export settings
                local features = config and config.features or {}
                local content = features.copy_content or "full"
                local style = features.export_style or "markdown"

                -- Helper to perform the copy
                local function doCopy(selected_content)
                    local text = chat_history_manager:exportChat(document_path, chat.id, selected_content, style)
                    if text then
                        Device.input.setClipboardText(text)
                        local Notification = require("ui/widget/notification")
                        UIManager:show(Notification:new{
                            text = _("Chat copied to clipboard"),
                            timeout = 2,
                        })
                    end
                end

                if content == "ask" then
                    -- Show content picker dialog
                    local content_dialog
                    local options = {
                        { value = "full", label = Constants.contentLabel("full") },
                        { value = "qa", label = Constants.contentLabel("qa") },
                        { value = "response", label = _("Last response only") },
                        { value = "everything", label = _("Everything (debug)") },
                    }

                    local buttons = {}
                    for _idx, opt in ipairs(options) do
                        table.insert(buttons, {
                            {
                                text = opt.label,
                                callback = function()
                                    UIManager:close(content_dialog)
                                    doCopy(opt.value)
                                end,
                            },
                        })
                    end
                    table.insert(buttons, {
                        {
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(content_dialog)
                            end,
                        },
                    })

                    content_dialog = ButtonDialog:new{
                        title = _("Copy Content"),
                        buttons = buttons,
                    }
                    UIManager:show(content_dialog)
                else
                    doCopy(content)
                end
            end,
            tag_callback = function()
                -- Show tag management dialog for this chat
                self_ref:showTagsMenuForChat(document_path, chat.id, chat_history_manager)
            end,
            get_pin_state = getPinState,
            get_star_state = getStarState,
            pin_callback = function()
                local Notification = require("ui/widget/notification")
                local last_response, last_prompt = getLastResponseAndPrompt()
                if last_response == "" then
                    UIManager:show(Notification:new{
                        text = _("No response to pin"),
                        timeout = 2,
                    })
                    return
                end

                local PinnedManager = require("koassistant.artifacts.pinned_manager")
                local is_pinned, existing_pin_id = getPinState()

                if is_pinned then
                    if PinnedManager.removePin(document_path, existing_pin_id) then
                        UIManager:show(Notification:new{
                            text = _("Unpinned from Artifacts"),
                            timeout = 2,
                        })
                    end
                else
                    -- Show naming dialog before pinning
                    local default_name = history:getPinTitle() or ""
                    local pin_name_dialog
                    pin_name_dialog = InputDialog:new{
                        title = _("Pin as Artifact"),
                        input = default_name,
                        input_hint = _("Enter a name for this artifact"),
                        input_type = "text",
                        allow_newline = false,
                        buttons = {{
                            {
                                text = _("Cancel"),
                                id = "close",
                                callback = function()
                                    UIManager:close(pin_name_dialog)
                                end,
                            },
                            {
                                text = _("Pin"),
                                is_enter_default = true,
                                callback = function()
                                    local name = pin_name_dialog:getInputText()
                                    UIManager:close(pin_name_dialog)
                                    if name and name ~= "" then
                                        name = name:sub(1, 80)
                                    else
                                        name = default_name ~= "" and default_name or _("Chat")
                                    end
                                    local entry = {
                                        id = PinnedManager.generateId(),
                                        name = name,
                                        action_id = history.prompt_action or "chat",
                                        action_text = history.prompt_action or _("Chat"),
                                        result = last_response,
                                        user_prompt = last_prompt,
                                        timestamp = os.time(),
                                        model = history:getModel() or "",
                                        provider = config.provider or config.default_provider or chat.provider,
                                        chat_id = chat.id or history.chat_id or history.conversation_id,
                                        used_book_text = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_book_text,
                                        used_highlights = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_highlights,
                                        used_annotations = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_annotations,
                                        used_notebook = require("koassistant.ui.data_access").stampsFromKinds(chat.data_kinds).used_notebook,
                                        context_type = document_path == "__GENERAL_CHATS__" and "general"
                                            or (document_path == "__LIBRARY_CHATS__" and "library" or "book"),
                                        book_title = chat.book_title,
                                        book_author = chat.book_author,
                                        document_path = document_path,
                                    }
                                    if PinnedManager.addPin(document_path, entry) then
                                        UIManager:show(Notification:new{
                                            text = _("Pinned to Artifacts"),
                                            timeout = 2,
                                        })
                                    else
                                        UIManager:show(Notification:new{
                                            text = _("Failed to pin"),
                                            timeout = 2,
                                        })
                                    end
                                end,
                            },
                        }},
                    }
                    UIManager:show(pin_name_dialog)
                    pin_name_dialog:onShowKeyboard()
                end
            end,
            star_callback = function()
                local Notification = require("ui/widget/notification")
                local is_starred = getStarState()
                if is_starred then
                    chat_history_manager:unstarChat(document_path, history.chat_id)
                    UIManager:show(Notification:new{
                        text = _("Chat unstarred"),
                        timeout = 2,
                    })
                else
                    chat_history_manager:starChat(document_path, history.chat_id)
                    UIManager:show(Notification:new{
                        text = _("Chat starred"),
                        timeout = 2,
                    })
                end
            end,
            close_callback = function()
                self_ref.current_chat_viewer = nil
                -- Refresh parent chat list (updates star prefix, message counts, etc.)
                if on_list_changed then
                    on_list_changed()
                end
            end,
            -- Add rotation support by providing a recreation function
            _recreate_func = function(captured_state)
                -- Simply recreate by calling showChatViewer with state
                -- This preserves all the same callbacks and settings through closure
                showChatViewer(nil, captured_state)
            end,
            -- where the reader was before a rotation or a size toggle (the
            -- viewer lands there before its first paint)
            _initial_place = state and state.place or nil,
            -- what is typed and not sent, a failed reply's question included
            reply_draft = state and state.reply_draft or nil,
        }

        self_ref.current_chat_viewer = viewer
        UIManager:show(viewer)
    end

    -- Opening a saved chat sends nothing and asks nothing. What the chat was
    -- given follows the book's values when it is about to go out again: at
    -- the first reply (the reply send above: a kind that is Never now is
    -- refused there, with the choice to go on without the stored context;
    -- toward another provider than the one that answered, the kinds still on
    -- Ask are asked once). B395 slice 5, moved from here 2026-12-04.
    showChatViewer()
end

function ChatHistoryDialog:showExportOptions(document_path, chat_id, chat_history_manager, config)
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil

    local self_ref = self
    local features = config and config.features or {}

    -- Get history-specific content setting, fall back to asking
    local content_setting = features.history_copy_content or "ask"
    if content_setting == "global" then
        content_setting = features.copy_content or "full"
    end

    -- Get style setting
    local style = features.export_style or "markdown"

    -- Get chat data for filename (book title, chat title, timestamp)
    local chat = chat_history_manager:getChatById(document_path, chat_id)
    local book_title = chat and chat.book_title or nil
    local chat_title = chat and chat.title or nil  -- User-editable title
    local chat_timestamp = chat and chat.timestamp or nil  -- the last save time (rewritten on every save)

    -- Determine chat type for subfolder routing
    local chat_type = "book"
    if document_path == "__GENERAL_CHATS__" then
        chat_type = "general"
    elseif document_path == "__LIBRARY_CHATS__" then
        chat_type = "library"
    end

    -- Helper to perform the copy
    local function doCopy(selected_content)
        local text = chat_history_manager:exportChat(document_path, chat_id, selected_content, style)
        if text then
            Device.input.setClipboardText(text)
            UIManager:show(InfoMessage:new{
                text = _("Chat copied to clipboard"),
                timeout = 2,
            })
        end
    end

    -- Helper to perform save to file
    local function doSave(selected_content, target_dir, skip_book_title)
        local Export = require("koassistant.chat.export")
        local text = chat_history_manager:exportChat(document_path, chat_id, selected_content, style)
        if not text then
            UIManager:show(InfoMessage:new{
                text = _("Failed to generate export content"),
                timeout = 2,
            })
            return
        end

        local extension = (style == "markdown") and "md" or "txt"
        local filename = Export.getFilename(book_title, chat_title, chat_timestamp, extension, skip_book_title)
        local filepath = target_dir .. "/" .. filename

        local success, err = Export.saveToFile(text, filepath)
        if success then
            UIManager:show(InfoMessage:new{
                text = T(_("Saved to:\n%1"), filepath),
                timeout = 4,
            })
        else
            UIManager:show(InfoMessage:new{
                text = T(_("Failed to save: %1"), err or "Unknown error"),
                timeout = 3,
            })
        end
    end

    -- Show action selection dialog (Copy vs Save)
    local function showActionDialog(selected_content)
        local action_dialog
        local Export = require("koassistant.chat.export")

        -- Get directory setting
        local dir_option = features.export_save_directory or "exports_folder"

        local buttons = {
            {
                {
                    text = _("Copy to Clipboard"),
                    callback = function()
                        UIManager:close(action_dialog)
                        self_ref.current_options_dialog = nil
                        doCopy(selected_content)
                    end,
                },
            },
            {
                {
                    text = _("Save to File"),
                    callback = function()
                        UIManager:close(action_dialog)
                        self_ref.current_options_dialog = nil

                        if dir_option == "ask" then
                            -- Show PathChooser
                            local PathChooser = require("ui/widget/pathchooser")
                            local DataStorage = require("datastorage")
                            -- Use KOReader's fallback chain: home_dir setting → Device.home_dir → DataStorage
                            local start_path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
                            local path_chooser = PathChooser:new{
                                title = _("Select Export Directory"),
                                path = start_path,
                                select_directory = true,
                                select_file = false,
                                onConfirm = function(path)
                                    doSave(selected_content, path, false)  -- User-chosen path, don't skip book title
                                end,
                            }
                            UIManager:show(path_chooser)
                        else
                            -- Use configured directory
                            local target_dir, dir_err, skip_book_title = Export.getDirectory(features, document_path, chat_type)
                            if not target_dir then
                                UIManager:show(InfoMessage:new{
                                    text = T(_("Invalid export directory: %1"), dir_err or "Unknown error"),
                                    timeout = 3,
                                })
                                return
                            end
                            doSave(selected_content, target_dir, skip_book_title)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(action_dialog)
                        self_ref.current_options_dialog = nil
                    end,
                },
            },
        }

        action_dialog = ButtonDialog:new{
            title = _("Export Chat"),
            buttons = buttons,
        }
        self_ref.current_options_dialog = action_dialog
        UIManager:show(action_dialog)
    end

    if content_setting == "ask" then
        -- Show content picker dialog first
        local content_dialog
        local options = {
            { value = "full", label = Constants.contentLabel("full") },
            { value = "qa", label = Constants.contentLabel("qa") },
            { value = "response", label = _("Last response only") },
            { value = "everything", label = _("Everything (debug)") },
        }

        local buttons = {}
        for _idx, opt in ipairs(options) do
            table.insert(buttons, {
                {
                    text = opt.label,
                    callback = function()
                        UIManager:close(content_dialog)
                        self_ref.current_options_dialog = nil
                        -- Show action dialog with selected content
                        showActionDialog(opt.value)
                    end,
                },
            })
        end
        table.insert(buttons, {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(content_dialog)
                    self_ref.current_options_dialog = nil
                end,
            },
        })

        content_dialog = ButtonDialog:new{
            title = _("Export Content"),
            buttons = buttons,
        }
        self_ref.current_options_dialog = content_dialog
        UIManager:show(content_dialog)
    else
        -- Content is predetermined, show action dialog directly
        showActionDialog(content_setting)
    end
end

-- Simple delete confirmation - menu is already closed before this is called
function ChatHistoryDialog:confirmDeleteSimple(ui, document_path, chat_id, chat_history_manager, config, document, nav_context, on_list_changed)
    local self_ref = self

    UIManager:show(ConfirmBox:new{
        text = _("Are you sure you want to delete this chat?"),
        ok_text = _("Delete"),
        ok_callback = function()
            local success = chat_history_manager:deleteChat(document_path, chat_id)

            if success then
                UIManager:show(InfoMessage:new{
                    text = _("Chat deleted"),
                    timeout = 2,
                })

                if on_list_changed then
                    on_list_changed()
                else
                    -- Check if there are any chats left for this document
                    local remaining_chats = chat_history_manager:getChatsUnified(ui, document.path)
                    if #remaining_chats == 0 then
                        -- No chats left, go back to document list
                        self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                    else
                        -- Still have chats, reload the chat list
                        self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                    end
                end
            else
                UIManager:show(InfoMessage:new{
                    text = _("Failed to delete chat"),
                    timeout = 2,
                })
            end
        end,
    })
end

-- Delete confirmation that closes menu only on confirm (not on cancel)
function ChatHistoryDialog:confirmDeleteWithClose(ui, document_path, chat_id, chat_history_manager, config, document, nav_context, menu_to_close, on_list_changed)
    local self_ref = self

    UIManager:show(ConfirmBox:new{
        text = _("Are you sure you want to delete this chat?"),
        ok_text = _("Delete"),
        ok_callback = function()
            -- Delete the chat first
            local success = chat_history_manager:deleteChat(document_path, chat_id)

            if success then
                -- Show info message
                UIManager:show(InfoMessage:new{
                    text = _("Chat deleted"),
                    timeout = 2,
                })

                if on_list_changed then
                    on_list_changed()
                else
                    -- Close the menu AFTER delete succeeds
                    safeClose(menu_to_close)
                    self_ref.current_menu = nil

                    -- Check if there are any chats left for this document
                    local remaining_chats = chat_history_manager:getChatsUnified(ui, document.path)
                    if #remaining_chats == 0 then
                        -- No chats left, go back to document list
                        self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                    else
                        -- Still have chats, reload the chat list
                        self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                    end
                end
            else
                UIManager:show(InfoMessage:new{
                    text = _("Failed to delete chat"),
                    timeout = 2,
                })
            end
        end,
        -- On cancel, menu stays open - nothing to do
    })
end

-- Legacy confirmDelete for backwards compatibility
function ChatHistoryDialog:confirmDelete(ui, document_path, chat_id, chat_history_manager, config, document, nav_context)
    -- Close current menu first if it exists
    if self.current_menu then
        UIManager:close(self.current_menu)
        self.current_menu = nil
    end
    self:confirmDeleteSimple(ui, document_path, chat_id, chat_history_manager, config, document, nav_context)
end

-- Show all starred chats across all contexts
function ChatHistoryDialog:showStarredChats(ui, chat_history_manager, config, nav_context)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    local starred = chat_history_manager:getStarredChats()
    if #starred == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No starred chats."),
            timeout = 2,
        })
        return
    end

    local self_ref = self
    local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
    local menu_items = {}

    for _idx, item in ipairs(starred) do
        local chat = item.chat
        local doc_path = item.document_path
        local captured_chat = chat
        local captured_path = doc_path

        local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
        local title = listTitle(chat, "Untitled")
        local short_model = (chat.model or ""):gsub("%-20%d%d%d%d%d%d$", "")

        -- Show book context info
        local context_label = ""
        if doc_path == "__GENERAL_CHATS__" then
            context_label = _("General")
        elseif doc_path == "__LIBRARY_CHATS__" then
            context_label = _("Library")
        else
            context_label = chat.book_title or doc_path:match("([^/]+)%.[^%.]+$") or ""
        end

        local chat_display = Constants.getEmojiText("\u{2B50}", title, enable_emoji)
        local msg_count = #(chat.messages or {})

        table.insert(menu_items, {
            text = chat_display,
            info = context_label ~= "" and context_label or nil,
            mandatory = date_str .. " \u{00B7} " .. short_model .. " \u{00B7} " .. msg_count,
            mandatory_dim = true,
            callback = function()
                -- Select mode (attach_plan.md v1): tap selects-and-returns
                if nav_context and nav_context.select_mode then
                    local A = require("koassistant.request.attachments")
                    local is_special = captured_path == "__GENERAL_CHATS__"
                        or captured_path == "__LIBRARY_CHATS__"
                    local entry, err = A.makeChat(captured_chat,
                        not is_special and (captured_chat.book_title or context_label) or nil)
                    if not entry then
                        UIManager:show(InfoMessage:new{ text = err })
                        return
                    end
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    nav_context.select_mode.on_select(entry)
                    return
                end
                -- Build a minimal document object for showChatOptions
                local document = {
                    path = captured_path,
                    title = context_label,
                }
                self_ref:showChatOptions(ui, captured_path, captured_chat, chat_history_manager, config, document, nav_context or {}, function()
                    self_ref:showStarredChats(ui, chat_history_manager, config, nav_context)
                end)
            end,
        })
    end

    local select_mode = nav_context and nav_context.select_mode
    local menu
    menu = Menu:new{
        title = select_mode and _("Select chat to attach") or _("Starred Chats"),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        title_bar_left_icon = not select_mode and "appbar.menu" or nil,
        onLeftButtonTap = function()
            self_ref:showStarredMenuOptions(ui, chat_history_manager, config)
        end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = function()
            safeClose(self_ref.current_menu)
            self_ref.current_menu = nil
            -- Keep nav_context (select_mode must survive back-navigation)
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
        end,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }

    menu.close_callback = function()
        if self_ref.current_menu == menu then
            self_ref.current_menu = nil
        end
    end

    -- Enable return button (back arrow to chat history)
    menu.paths = menu.paths or {}
    table.insert(menu.paths, true)
    if menu.page_return_arrow then
        menu.page_return_arrow:show()
        menu.page_return_arrow:enableDisable(true)
    end

    self.current_menu = menu
    UIManager:show(menu)
end

-- Navigation menu for starred chats browser
function ChatHistoryDialog:showStarredMenuOptions(ui, chat_history_manager, config)
    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    dialog = ButtonDialog:new{
        buttons = require("koassistant.ui.icon_menu").withSettings({
            {{ text = _("Chat History"), align = "left", callback = function()
                local mc = navClose()
                safeClose(mc)
                self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
            end }},
            {{ text = _("Notebooks"), align = "left", callback = function()
                local mc = navClose()
                safeClose(mc)
                local AskGPT = ui and ui.koassistant
                if AskGPT then AskGPT:showNotebookBrowser() end
            end }},
            {{ text = _("Artifacts"), align = "left", callback = function()
                local mc = navClose()
                safeClose(mc)
                local AskGPT = ui and ui.koassistant
                if AskGPT then AskGPT:showArtifactBrowser() end
            end }},
        }, ui and ui.koassistant, function() safeClose(dialog) end),
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.current_menu.title_bar.left_button.image.dimen, true
        end,
    }
    UIManager:show(dialog)
end

-- Show chats grouped by tag
function ChatHistoryDialog:showChatsByTagBrowser(ui, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Get all tags with chat counts
    local tag_counts = chat_history_manager:getTagChatCounts()

    -- Build menu items for each tag that has chats
    local menu_items = {}
    local self_ref = self

    -- Get sorted list of tags
    local tags = {}
    for tag, count in pairs(tag_counts) do
        if count > 0 then
            table.insert(tags, { name = tag, count = count })
        end
    end

    -- Sort alphabetically by tag name
    table.sort(tags, function(a, b)
        return a.name < b.name
    end)

    if #tags == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No tagged chats found.\n\nYou can add tags to chats from the chat options menu."),
            timeout = 3,
        })
        -- Go back to document view
        self:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        return
    end

    local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
    for i, tag_info in ipairs(tags) do
        local tag = tag_info.name
        local chat_count = tag_info.count

        -- Get most recent chat date for this tag
        local chats = chat_history_manager:getChatsByTag(tag)
        local most_recent = chats[1] and chats[1].chat and chats[1].chat.timestamp or 0
        local date_str = most_recent > 0 and os.date("%Y-%m-%d", most_recent) or ""

        local right_text = tostring(chat_count) .. " " .. (chat_count == 1 and _("chat") or _("chats")) .. " • " .. date_str

        table.insert(menu_items, {
            text = Constants.getEmojiText("\u{1F3F7}\u{FE0F}", "#" .. tag, enable_emoji),
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Target function handles closing current_menu
                self_ref:showChatsForTag(ui, tag, chat_history_manager, config)
            end
        })
    end

    local tag_menu = Menu:new{
        title = _("Chat History by Tag"),
        title_bar_left_icon = "appbar.menu",
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        onLeftButtonTap = function()
            self_ref:showTagBrowserMenuOptions(ui, chat_history_manager, config)
        end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        item_table = menu_items,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    tag_menu.close_callback = function()
        if self_ref.current_menu == tag_menu then
            self_ref.current_menu = nil
        end
    end

    self.current_menu = tag_menu
    UIManager:show(tag_menu)
end

-- Show chats for a specific tag
function ChatHistoryDialog:showChatsForTag(ui, tag, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    local chats = chat_history_manager:getChatsByTag(tag)

    if #chats == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No chats found with this tag"),
            timeout = 2,
        })
        self:showChatsByTagBrowser(ui, chat_history_manager, config)
        return
    end

    local menu_items = {}
    local self_ref = self

    for idx, chat_entry in ipairs(chats) do
        local chat = chat_entry.chat
        local document_path = chat_entry.document_path

        local title = listTitle(chat, _("Untitled Chat"))
        local date_str = chat.timestamp and os.date("%Y-%m-%d", chat.timestamp) or ""
        local msg_count = chat.messages and #chat.messages or 0

        -- Show book info if available
        local book_info = ""
        if chat.book_title then
            book_info = chat.book_title
            if chat.book_author and chat.book_author ~= "" then
                book_info = book_info .. " • " .. chat.book_author
            end
        elseif document_path == "__GENERAL_CHATS__" then
            book_info = _("General Chat")
        end

        local right_text = date_str .. " • " .. msg_count .. " " .. (msg_count == 1 and _("msg") or _("msgs"))

        table.insert(menu_items, {
            text = title,
            info = book_info ~= "" and book_info or nil,
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Build a document object for compatibility with existing functions
                local doc = {
                    path = document_path,
                    title = chat.book_title or (document_path == "__GENERAL_CHATS__" and _("General AI Chats") or "#" .. tag),
                    author = chat.book_author,
                }
                self_ref:showChatOptions(ui, document_path, chat, chat_history_manager, config, doc, nil, function()
                    self_ref:showChatsForTag(ui, tag, chat_history_manager, config)
                end)
            end
        })
    end

    local chat_menu
    chat_menu = Menu:new{
        title = "#" .. tag .. " (" .. #chats .. ")",
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = function()
            safeClose(chat_menu)
            self_ref.current_menu = nil
            self_ref:showChatsByTagBrowser(ui, chat_history_manager, config)
        end,
        close_callback = function()
            if self_ref.current_menu == chat_menu then
                self_ref.current_menu = nil
            end
        end,
    }

    -- Enable return button
    chat_menu.paths = chat_menu.paths or {}
    table.insert(chat_menu.paths, true)
    if chat_menu.page_return_arrow then
        chat_menu.page_return_arrow:show()
        chat_menu.page_return_arrow:enableDisable(true)
    end

    self.current_menu = chat_menu
    UIManager:show(chat_menu)
end

return ChatHistoryDialog
