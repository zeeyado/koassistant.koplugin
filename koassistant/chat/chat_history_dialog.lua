local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local Screen = Device.screen
local _ = require("koassistant.core.gettext")
local InputDialog = require("ui/widget/inputdialog")
local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local ChatList = require("koassistant.chat.chat_list")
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

local ChatHistoryDialog = {
    -- Track currently open dialogs to ensure proper cleanup
    current_menu = nil,
    current_chat_viewer = nil,
    current_options_dialog = nil,
}

-- The rows that open the search and the filter, the same words in every menu
local SEARCH_ROW, FILTER_ROW = _("Search chats…"), _("Filter chats…")

-- Helper to safely close a widget
local function safeClose(widget)
    if widget then
        UIManager:close(widget)
    end
end

-- The entries of a list a child process brought, after something changed in one
-- place: its chats as they are now (a new name, a star), without the ones that
-- are gone
local function refreshEntries(entries, path, chat_history_manager)
    local now = {}
    for _idx, chat in ipairs(chat_history_manager:getChatsUnified(nil, path)) do now[chat.id] = chat end
    for i = #entries, 1, -1 do
        local entry = entries[i]
        if entry.document_path == path then
            local chat = now[entry.chat.id]
            if chat then entry.chat = ChatList.light(chat) else table.remove(entries, i) end
        end
    end
end

-- A row that names a text, with the emoji of its Type
local function withTypeEmoji(row, path, ui, config)
    local features = config and config.features or {}
    return require("koassistant.books.book_settings").withTypeEmoji(row, path, {
        ui = ui, features = features, enable_emoji = features.enable_emoji_icons == true })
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

--- The ☰ menu of one book's chats (or the general or the library ones).
--- @param find table the rows that find a chat in this list (_showChats)
--- @param narrowed boolean the list shows only some of them
function ChatHistoryDialog:showChatListMenuOptions(ui, document, chat_history_manager, config, nav_context, find, narrowed)
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil

    local rows = find
    -- (not while the list shows only some: it takes ALL of the book's chats)
    if not narrowed then
        rows[#rows + 1] = {}
        rows[#rows + 1] = { text = _("Delete all chats for this book"), callback = function()
            UIManager:show(ConfirmBox:new{
                text = T(_("Delete all chats for \"%1\"?\n\nThis action cannot be undone."), document.title)
                    .. chat_history_manager:waitingNote({ document.path })
                    .. require("koassistant.storage.cloud_sync").deleteNote(),
                ok_text = _("Delete"),
                ok_callback = function()
                    local deleted_count = chat_history_manager:deleteAllChatsForDocument(document.path)
                    UIManager:show(InfoMessage:new{
                        text = T(_("Deleted %1 chat(s)"), deleted_count),
                        timeout = 2,
                    })
                    -- Close the chat list menu and go back to document list
                    safeClose(self.current_menu)
                    self.current_menu = nil
                    -- (its list was opened from what a search found: back there)
                    if nav_context and nav_context.up then return nav_context.up() end
                    self:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                end,
            })
        end }
    end
    local plugin = ui and ui.koassistant
    require("koassistant.ui.icon_menu").show(self.current_menu, rows, plugin)
end

--- The ☰ menu of the chats that are not one book's: the rows that lead to the
--- plugin's other lists (IconMenu.places), then the ones that find a chat and
--- chat history's own views.
--- @param here string the view that is open: "all" (the list of places),
---   "domain", "tag", or "chats" for a list of chats (the starred ones, one
---   domain's, one tag's, what a search found)
--- @param find table the rows that find a chat from here (_showChats, _findInAll)
function ChatHistoryDialog:_showViewMenu(ui, chat_history_manager, config, here, find)
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil

    local IconMenu = require("koassistant.ui.icon_menu")
    local plugin = ui and ui.koassistant
    local function close()
        local page = self.current_menu
        self.current_menu = nil
        safeClose(page)
    end
    local rows = IconMenu.places(here == "all" and "chats" or nil, plugin, close, {
        chats = function()
            close()
            self:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        end,
    })
    rows[#rows + 1] = {}
    for _idx, row in ipairs(find) do rows[#rows + 1] = row end
    for _idx, view in ipairs({
        { id = "domain", text = _("View by Domain"),
          open = function() self:showChatsByDomainBrowser(ui, chat_history_manager, config) end },
        { id = "tag", text = _("View by Tag"),
          open = function() self:showChatsByTagBrowser(ui, chat_history_manager, config) end },
    }) do
        rows[#rows + 1] = view.id == here and { text = view.text, enabled = false, callback = function() end }
            or { text = view.text .. " →", callback = function()
                close()
                view.open()
            end }
    end
    if here == "all" then
        rows[#rows + 1] = {}
        rows[#rows + 1] = { text = _("Delete all chats"), callback = function()
            UIManager:show(ConfirmBox:new{
                text = _("Delete all saved chats?\n\nThis action cannot be undone.")
                    .. chat_history_manager:waitingNote()
                    .. require("koassistant.storage.cloud_sync").deleteNote(),
                ok_text = _("Delete"),
                ok_callback = function()
                    local total_deleted, docs_deleted = chat_history_manager:deleteAllChats()
                    UIManager:show(InfoMessage:new{
                        text = T(_("Deleted %1 chat(s) from %2 book(s)"), total_deleted, docs_deleted),
                        timeout = 2,
                    })
                    safeClose(self.current_menu)
                    self.current_menu = nil
                    -- Refresh shows empty state or returns to caller
                    self:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
                end,
            })
        end }
    end
    IconMenu.show(self.current_menu, rows, plugin)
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
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        onLeftButtonTap = function()
            self_ref:_showViewMenu(ui, chat_history_manager, config, "domain",
                self_ref:_findInAll(ui, chat_history_manager, config, nil, function()
                    self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
                end))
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

    self:_showChats(ui, chat_history_manager, config, nil, {
        title = domain_name .. " (" .. #chats .. ")",
        entries = chats,
        across = true,
        here = _("This domain"),
        menu = function(find) self:_showViewMenu(ui, chat_history_manager, config, "chats", find) end,
        up = function() self:showChatsByDomainBrowser(ui, chat_history_manager, config) end,
        again = function()
            -- (read again: a star, a name or a deleted chat)
            local left = chat_history_manager:getChatsByDomain()[domain_key] or {}
            if #left == 0 then return self:showChatsByDomainBrowser(ui, chat_history_manager, config) end
            self:showChatsForDomain(ui, domain_key, left, all_domains, chat_history_manager, config)
        end,
    })
end

--- One of the lists of chats, on a page of its own (chat_list.lua has the row
--- and the page).
--- @param nav_context table|nil where the reader came from; with select_mode a
---   tap hands the chat over (the Attach chip) instead of opening its menu
--- @param spec table {
---   title = the page's title,
---   about = string|nil the line under it: the book or the group whose chats
---     these are, the words that were searched for,
---   entries = { { chat = , document_path = }, ... } in the order they are shown,
---   document = the book (or the store) whose list it is; nil = the chats of
---     several books, each row names its own (`across`),
---   only_kind, all_starred = as ChatList.row takes them,
---   first_rows = table|nil rows above the chats (the books a search found),
---   here = the button of the search that keeps to this list's chats (nil: they
---     are all there are),
---   search = function|nil what opens the search, where the list is one's
---     result (else this list is what it searches),
---   filter = table|nil what the filter shows of it (chat_filter.lua's picks),
---   look = as ChatList.page takes it,
---   menu = function(find, narrowed) what the ☰ opens: `find` = the rows that
---     find a chat in this list, `narrowed` = it shows only some of its chats,
---   up = function() the arrow at the bottom, once the page is closed,
---   again = function(entry) the same list once more, after that chat of it
---     changed (nil: none did) }
--- While a chat is picked (select_mode) a magnifier stands in the ☰'s place:
--- the rows of its menu delete, or lead to lists that hand nothing over.
function ChatHistoryDialog:_showChats(ui, chat_history_manager, config, nav_context, spec)
    local select_mode = nav_context and nav_context.select_mode
    local ChatFilter = require("koassistant.chat.chat_filter")
    local reopened = self._reopened or {}
    local filter = reopened.filter or spec.filter or {}
    local entries = spec.entries
    if next(filter) then
        entries = ChatFilter.new(spec.entries):left(filter)
        -- (the last chat it showed was deleted, or has changed)
        if #entries == 0 then
            filter, entries = {}, spec.entries
            UIManager:show(require("ui/widget/notification"):new{ text = _("The filter shows no chat any more: here are all of them.") })
        end
    end
    local narrowed = #entries < #spec.entries
    local page
    -- The list once more, open where it stands now
    local function again(entry)
        self._reopened = { page = page.page, filter = filter }
        spec.again(entry)
        self._reopened = nil
    end
    -- The same chats, others of them shown
    local function show(picks)
        safeClose(self.current_menu)
        self.current_menu = nil
        spec.filter = picks
        self:_showChats(ui, chat_history_manager, config, nav_context, spec)
    end
    local rows = {}
    -- (a filter is about chats: the books a search found are not among them)
    for i, row in ipairs(not next(filter) and spec.first_rows or {}) do rows[i] = row end
    for _idx, entry in ipairs(entries) do
        local chat, path = entry.chat, entry.document_path
        local row = ChatList.row(chat, {
            document_path = spec.across and path or nil,
            only_kind = spec.only_kind,
            all_starred = spec.all_starred,
            words = entry.words,
        })
        row.callback = function()
            local book = spec.document or { path = path, title = ChatList.bookOf(chat, path) }
            if select_mode then
                -- (attach_plan.md v1) Built first: a refusal keeps the picker
                -- open. The general and the library chats carry no book title
                local special = path == "__GENERAL_CHATS__" or path == "__LIBRARY_CHATS__"
                -- (what a search hands over of a chat is no whole one)
                local whole = chat.messages and chat or chat_history_manager:getChatById(path, chat.id) or chat
                local attachment, err = require("koassistant.request.attachments").makeChat(whole,
                    not special and book.title or nil)
                if not attachment then
                    UIManager:show(InfoMessage:new{ text = err })
                    return
                end
                safeClose(self.current_menu)
                self.current_menu = nil
                select_mode.on_select(attachment)
                return
            end
            self:showChatOptions(ui, path, chat, chat_history_manager, config, book, nav_context,
                function() again(entry) end, entry.words)
        end
        rows[#rows + 1] = row
    end

    local search = spec.search or function()
        local ids, places, seen = {}, {}, {}
        for _idx, entry in ipairs(entries) do
            ids[entry.chat.id] = true
            if not seen[entry.document_path] then
                seen[entry.document_path] = true
                places[#places + 1] = entry.document_path
            end
        end
        self:showSearch(ui, chat_history_manager, config, nav_context, {
            here = narrowed and _("These chats") or spec.here,
            ids = ids, places = places, document = spec.document, up = again,
        })
    end
    local function openMenu()
        local find = {
            { text = SEARCH_ROW, callback = search },
            { text = FILTER_ROW, enabled = #spec.entries > 1, callback = function()
                ChatFilter.show(ui.koassistant, ChatFilter.new(spec.entries), filter, show)
            end },
        }
        if next(filter) then
            find[3] = { text = T(_("Show all %1 chats"), #spec.entries), callback = function() show({}) end }
        end
        spec.menu(find, narrowed)
    end
    -- (what a filter shows comes first: a long book title may be cut)
    local under = {}
    if next(filter) then under[1] = T(_("%1 (%2 of %3)"), ChatFilter.line(filter), #entries, #spec.entries) end
    under[#under + 1] = spec.about
    page = ChatList.page{
        title = spec.title,
        subtitle = #under > 0 and table.concat(under, " \u{00B7} ") or nil,
        item_table = rows,
        look = spec.look,
        title_bar_left_icon = select_mode and "appbar.search" or "appbar.menu",
        onLeftButtonTap = select_mode and search or openMenu,
        onReturn = function()
            safeClose(self.current_menu)
            self.current_menu = nil
            spec.up()
        end,
        closed = function(menu)
            if self.current_menu == menu then self.current_menu = nil end
        end,
    }
    self.current_menu = page
    UIManager:show(page)
    local at = reopened.page
    if at and at > 1 then page:onGotoPage(math.min(at, page.page_num)) end
end

--- The rows that find a chat among all there are, for the menu of a page that
--- lists places, domains or tags.
--- @param up function() that page once more, the way back from what was found
function ChatHistoryDialog:_findInAll(ui, chat_history_manager, config, nav_context, up)
    return {
        { text = SEARCH_ROW, callback = function()
            self:showSearch(ui, chat_history_manager, config, nav_context, { up = up })
        end },
        { text = FILTER_ROW, callback = function()
            self:_filterAll(ui, chat_history_manager, config, nav_context, up)
        end },
    }
end

--- The filter over all saved chats: they are read in a child process, the
--- filter's window opens over the page, and what it leaves is one more list.
--- @param up function() the page it was opened from, once more
function ChatHistoryDialog:_filterAll(ui, chat_history_manager, config, nav_context, up)
    local ChatFilter = require("koassistant.chat.chat_filter")
    local places = chat_history_manager:chatPlaces()
    chat_history_manager:settlePlaces(places)
    local all
    local function show(picks)
        safeClose(self.current_menu)
        self.current_menu = nil
        -- (the last of them was just deleted)
        if #all == 0 then return up() end
        self:_showChats(ui, chat_history_manager, config, nav_context, {
            title = T(_("All chats (%1)"), #all),
            entries = all,
            across = true,
            filter = picks,
            menu = function(find) self:_showViewMenu(ui, chat_history_manager, config, "chats", find) end,
            up = up,
            again = function(entry)
                if entry then refreshEntries(all, entry.document_path, chat_history_manager) end
                show(picks)
            end,
        })
    end
    require("ui/trapper"):wrap(function()
        local completed, read = require("koassistant.ui.waiting").runInSubprocess(
            _("Reading your chats… (tap to cancel)"),
            function()
                local light = {}
                for i, entry in ipairs(chat_history_manager:findChats(function() return true end, places)) do
                    light[i] = { chat = ChatList.light(entry.chat), document_path = entry.document_path }
                end
                return light
            end)
        if not completed then return end
        all = type(read) == "table" and read or {}
        ChatFilter.show(ui.koassistant, ChatFilter.new(all), {}, show)
    end)
end

--- The search over saved chats (chat_search.lua): the box for the words, over
--- the page it was opened from.
--- @param from table {
---   up = function() that page once more, the way back from what was found,
---   here = string|nil the button that keeps the search to the chats of the
---     list it was opened from (nil: only all chats can be searched), with
---     ids = { [chat id] = true } and places = { path, ... } of those chats,
---     document = the book whose list it is, if one's }
--- @param typed string|nil words the box opens with
function ChatHistoryDialog:showSearch(ui, chat_history_manager, config, nav_context, from, typed)
    local box
    local function button(text, only_here, is_enter)
        return { text = text, is_enter_default = is_enter, callback = function()
            local words = box:getInputText()
            if #require("koassistant.chat.chat_search").words(words) == 0 then return end
            UIManager:close(box)
            self:_search(ui, chat_history_manager, config, nav_context, from, words, only_here)
        end }
    end
    local buttons = { { text = _("Cancel"), id = "close", callback = function() UIManager:close(box) end } }
    if from.here then
        buttons[2] = button(_("All chats"), false)
        buttons[3] = button(from.here, true, true)
    else
        buttons[2] = button(_("Search"), false, true)
    end
    box = InputDialog:new{
        title = _("Search chats"),
        input = typed or "",
        input_hint = _("Words from a title, a question or an answer"),
        buttons = { buttons },
    }
    UIManager:show(box)
    box:onShowKeyboard()
end

--- Look for the words, in a child process: every chat is read for it.
--- @param only_here boolean in the chats of the list the search was opened from
function ChatHistoryDialog:_search(ui, chat_history_manager, config, nav_context, from, typed, only_here)
    local ChatSearch = require("koassistant.chat.chat_search")
    local places = only_here and from.places or chat_history_manager:chatPlaces()
    chat_history_manager:settlePlaces(places)
    require("ui/trapper"):wrap(function()
        local completed, found = require("koassistant.ui.waiting").runInSubprocess(
            _("Searching your chats… (tap to cancel)"),
            function()
                return ChatSearch.find(typed, function(fn)
                    chat_history_manager:eachChat(function(chat, path)
                        if not only_here or from.ids[chat.id] then fn(chat, path) end
                    end, places)
                end)
            end)
        if not completed then return end
        self:_showFound(ui, chat_history_manager, config, nav_context, from, typed, only_here,
            type(found) == "table" and found or {})
    end)
end

--- What a search found, as one more list of chats: the books of that name
--- first (where all chats were searched), then the chats.
--- @param found table ChatSearch.find's
function ChatHistoryDialog:_showFound(ui, chat_history_manager, config, nav_context, from, typed, only_here, found)
    local ChatSearch = require("koassistant.chat.chat_search")
    local again
    local function search() self:showSearch(ui, chat_history_manager, config, nav_context, from, typed) end

    local function bookRows()
        local rows = {}
        local documents = only_here and {} or chat_history_manager:getAllDocumentsUnified(ui)
        for i, doc in ipairs(ChatSearch.books(typed, documents)) do
            local date = (doc.last_modified or 0) > 0 and os.date("%Y-%m-%d", doc.last_modified) or nil
            rows[i] = withTypeEmoji({
                text = doc.title,
                list_row = {
                    right = tostring(doc.count) .. " " .. (doc.count == 1 and _("chat") or _("chats")),
                    detail = table.concat({ doc.author or date, doc.author and date or nil }, " \u{00B7} "),
                },
                callback = function()
                    self:showChatsForDocument(ui, doc, chat_history_manager, config, {
                        select_mode = nav_context and nav_context.select_mode,
                        up = function() again(doc.path) end,
                    })
                end,
            }, doc.path, ui, config)
        end
        return rows
    end

    local function show(books)
        safeClose(self.current_menu)
        self.current_menu = nil
        -- (the last of them was just deleted)
        if #found + #books == 0 then return from.up() end
        self:_showChats(ui, chat_history_manager, config, nav_context, {
            title = T(_("Search results (%1)"), #found + #books),
            about = T(_("Query: %1"), typed),
            entries = found,
            first_rows = books,
            document = only_here and from.document or nil,
            across = not (only_here and from.document),
            look = "two_lines",
            search = search,
            menu = function(find) self:_showViewMenu(ui, chat_history_manager, config, "chats", find) end,
            up = from.up,
            again = function(entry) again(entry.document_path) end,
        })
    end

    -- The page once more after something changed in one place
    again = function(path)
        refreshEntries(found, path, chat_history_manager)
        show(bookRows())
    end

    local books = bookRows()
    if #found + #books == 0 then
        return self:_nothingFound(typed, only_here, search, function()
            self:_search(ui, chat_history_manager, config, nav_context, from, typed, false)
        end)
    end
    show(books)
end

--- No chat has the words: said over the page the search was opened from.
--- @param again function the box once more, with the words in it
--- @param everywhere function the same words in all chats
function ChatHistoryDialog:_nothingFound(typed, only_here, again, everywhere)
    local words = require("koassistant.chat.chat_search").words(typed)
    local text
    if #words == 1 then
        text = T(only_here and _("None of these chats has \"%1\".") or _("No saved chat has \"%1\"."), words[1])
    else
        text = T(only_here and _("None of these chats has all of these words: %1")
            or _("No saved chat has all of these words: %1"), typed)
    end
    local dialog
    local function row(label, run)
        return { text = label, callback = function()
            UIManager:close(dialog)
            if run then run() end
        end }
    end
    local buttons = { { row(_("Close")), row(_("Change the words"), again) } }
    if only_here then table.insert(buttons, 1, { row(_("Search all chats"), everywhere) }) end
    dialog = ButtonDialog:new{ title = text, buttons = buttons }
    UIManager:show(dialog)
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
        logger.dbg("Chat history: Document:", doc.path)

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

        local row = {
            text = display_text,
            mandatory = right_text,
            mandatory_dim = true,
            help_text = help_text,
            callback = function()
                logger.dbg("Document selected:", captured_doc.path)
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
        }
        if doc.path ~= "__GENERAL_CHATS__" and doc.path ~= "__LIBRARY_CHATS__" then
            withTypeEmoji(row, doc.path, ui, config)
        end
        table.insert(menu_items, row)
    end

    local function find()
        nav_context.documents_page = self_ref.current_menu and self_ref.current_menu.page
        return self_ref:_findInAll(ui, chat_history_manager, config, nav_context, function()
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
        end)
    end
    local document_menu = Menu:new{
        -- Select mode (attach_plan.md v1): same browser, tap selects-and-returns.
        -- The search stands in the left options menu's place there: its
        -- domain/tag sub-browsers don't thread nav_context, so they can't select.
        title = nav_context.select_mode and _("Select chat to attach") or _("Chat History"),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        title_bar_left_icon = nav_context.select_mode and "appbar.search" or "appbar.menu",
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        onLeftButtonTap = function()
            -- (the first of them is the search)
            if nav_context.select_mode then return find()[1].callback() end
            self_ref:_showViewMenu(ui, chat_history_manager, config, "all", find())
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
    -- normal book-chat surface. Its ☰ has no row that deletes while filtered:
    -- that one acts on ALL the book's chats.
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

    local entries = {}
    for i, chat in ipairs(chats) do entries[i] = { chat = chat, document_path = document.path } end
    local special = document.path == "__GENERAL_CHATS__" or document.path == "__LIBRARY_CHATS__"
    -- (the general and the library chats are lists by those names)
    local name = nav_context.list_title or special and document.title or _("Chats")
    self:_showChats(ui, chat_history_manager, config, nav_context, {
        title = nav_context.select_mode and _("Select chat to attach") or T(_("%1 (%2)"), name, #entries),
        about = (nav_context.select_mode or name ~= document.title) and document.title or nil,
        entries = entries,
        document = document,
        only_kind = nav_context.filter_launched_from,
        here = (special or nav_context.filter_launched_from) and _("These chats") or _("This book"),
        menu = function(find, narrowed)
            self:showChatListMenuOptions(ui, document, chat_history_manager, config, nav_context, find,
                narrowed or nav_context.filter_launched_from ~= nil)
        end,
        up = function()
            -- Launched from a book-scoped surface (book page round 2026-08-09):
            -- level-up returns to the LAUNCHER sitting underneath (it closes us
            -- and stops), not to the all-documents list — the book page is the
            -- level above this list in that cycle. Other entries keep the
            -- documents list as their up level.
            if nav_context.close_on_up then return end
            -- (opened from what a search found: back there)
            if nav_context.up then return nav_context.up() end
            self:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
        end,
        again = function()
            self:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
        end,
    })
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
                    text = T(_("Delete all chats for \"%1\"?\n\nThis action cannot be undone."), doc.title)
                        .. chat_history_manager:waitingNote({ doc.path })
                        .. require("koassistant.storage.cloud_sync").deleteNote(),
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
--- @param found string|nil the words a search found the chat by: Continue Chat opens there
function ChatHistoryDialog:showChatOptions(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed, found)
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
    elseif not chat.messages then
        -- (deleted meanwhile, and a list that a child process read has no whole
        -- chat to go on with: its light one must never reach a save)
        UIManager:show(InfoMessage:new{ text = _("This chat is no longer there."), timeout = 2 })
        if on_list_changed then on_list_changed() end
        return
    else
        logger.warn("ChatHistoryDialog: Could not reload chat, using cached version")
    end

    local plugin = ui and ui.koassistant
    local detailed_title = (chat.title or _("Untitled Chat")) .. "\n" .. ChatList.facts(chat, function(id)
        return plugin and plugin.getProviderDisplayName and plugin:getProviderDisplayName(id) or id
    end)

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
                    self_ref:continueChat(ui, document_path, chat, chat_history_manager, config, on_list_changed, found)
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

--- @param found string|nil words of the chat its window opens at (what a search showed of it)
function ChatHistoryDialog:continueChat(ui, document_path, chat, chat_history_manager, config, on_list_changed, found)
    if not chat or not chat.id then
        UIManager:show(InfoMessage:new{
            text = _("Error: Cannot load chat data."),
            timeout = 2,
        })
        return
    end

    -- An answer of this chat waits in Background tasks: a saved one is in the
    -- chat that opens now, one that is not saved opens from there (B930)
    if require("koassistant.ui.background_tasks").openHere("chat", chat.id) then return end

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
    config.features._no_search_yet = nil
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
    config.features._before_quick = nil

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
        -- and what the chat is about, never what the window before it was (B1022)
        require("koassistant.chat.chat_history_manager").restoreContext(
            config.features, chat, document_path, ui and ui.koassistant)
    end

    -- Reactivate the chat's saved control state (parity §8c persistence,
    -- maintainer 2026-07-20: resume should REACTIVATE the chat's controls,
    -- not lock them). Restored onto the private copy as ordinary session
    -- state: the reply ⚡/Web/Tools controls can still change everything, and
    -- applyQuickReplyOverrides applies model/reasoning at reply dispatch. A
    -- vanished provider/key fails politely at send (established pattern).
    -- Chats saved before this feature have no control_state → globals, as before.
    local cs = chat.control_state
    require("koassistant.request.quick_preset").restorePins(config.features,
        cs and cs.web_pinned, cs and cs.tools_pinned)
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
    -- This chat's own window. The dialog's one slot (current_chat_viewer) can
    -- hold another chat's: one opened from Background tasks stands over it (B930)
    local own_viewer
    local BackgroundChat = require("koassistant.chat.background_chat")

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

    -- What this chat's search may look at: the open book, when it is this
    -- chat's own (a chat continued from the file browser may stand beside
    -- another document, or none)
    local function searchUi()
        return (ui and ui.document and ui.document.file == document_path) and ui or nil
    end

    -- addMessage now accepts an optional callback for async streaming
    -- @param message string: The user's message
    -- @param is_context boolean: Whether this is a context message (hidden from display)
    -- @param on_complete function: Optional callback(success, answer, error) for streaming
    -- @param send_cfg table: what this one send goes out with (default: the chat's config)
    -- @param offer function(resend): give the request its offer to leave its
    --        window (B930); resend sends it once more, the question standing in the chat
    -- @return answer string (non-streaming) or nil (streaming - result via callback)
    -- (on_complete's fourth value: whether the chat was saved with the answer)
    local function addMessage(message, is_context, on_complete, send_cfg, offer)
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
        local saved = false
        local function answered(success, answer, err, reasoning, web_search_used)
            logger.dbg("KOAssistant: queryChatGPT callback - success: " .. tostring(success) .. ", answer length: " .. tostring(answer and #answer or 0) .. ", err: " .. tostring(err))
            -- Only save if we got a non-empty answer
            if success and answer and answer ~= "" then
                -- Reasoning only passed for non-streaming responses when model actually used it
                history:addAssistantMessage(answer, ConfigHelper:getModelInfo(send_cfg), reasoning, ConfigHelper:buildDebugInfo(send_cfg), web_search_used)
                answered_provider = config.provider or config.default_provider or answered_provider
                BookToolRunner.recordRead(chat, web_search_used)

                -- Auto-save continued chats
                if config.features.auto_save_all_chats ~= false or config.features.auto_save_chats ~= false then
                    saved = chat_history_manager:saveConversation(history,
                        { from = chat, path = document_path, config = config, ui = ui }) and true or false
                    if not saved then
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
            if on_complete then on_complete(success, answer, err, saved) end
        end
        local function send()
            -- Pass plugin settings so GUI-entered API keys take priority over apikeys.lua.
            -- Without settings, getApiKey() skips the GUI keys and falls back to apikeys.lua,
            -- which can return an unfilled sample placeholder (e.g. YOUR_DEEPSEEK_API_KEY) and
            -- produce a provider 401 ("****_KEY is invalid"). See issue #82.
            local plugin = ui and ui.koassistant
            return BookToolRunner.queryWith(queryChatGPT,
                require("koassistant.ui.data_access").sendableMessages(history:getMessages(), config.features),
                send_cfg, answered, plugin, searchUi())
        end
        if offer then offer(send) end
        local answer_result = send()

        -- For non-streaming, return the result directly
        if not isStreamingInProgress(answer_result) then
            return answer_result
        end
        return nil -- Streaming will update via callback
    end

    local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
    -- Compact title: "Title • date • newest model +1 • count", of the chat as
    -- it stands when the window is built (a reply can come from another model)
    local function windowTitle()
        local messages = history:getMessages()
        return table.concat({ chat.title or _("Untitled"), date_str,
            ChatList.models(messages, history:getModel(), 1) or "AI",
            MessageHistory.shownCount(messages) }, " • ")
    end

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
        -- Always close this chat's existing viewer first
        safeClose(own_viewer)
        if self_ref.current_chat_viewer == own_viewer then self_ref.current_chat_viewer = nil end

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
        -- (once: the window a reply comes back in starts on the reply)
        local at = found and ChatGPTViewer.placeOf(found, display_text)
        found = nil

        local viewer = ChatGPTViewer:new{
            title = windowTitle(),
            text = display_text,
            -- On the newest reply, or at the top with that setting off, as the
            -- chat's own window did (a chat with one answer opened at its
            -- end); `content_text` = a reply that just came in. A rebuilt
            -- window (`state`) keeps its place, one opened from what a search
            -- found has its own.
            scroll_to_last_question = state == nil and not at and ChatGPTViewer.startsOnReply(history,
                config and config.features, content_text ~= nil),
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

                -- An answer of this chat waits in Background tasks, or the
                -- chat went on elsewhere: refused here, what was typed is kept
                if not access_ok and not BackgroundChat.mayReply(history, document_path) then
                    self_viewer.reply_draft = question
                    return
                end
                -- (with a part of the book's text attached there is nothing to look up)
                without = require("koassistant.ui.book_part").without(without)

                -- Reply-time Quick overrides (parity §8c): config here is the
                -- private per-resume copy (see continueChat) — apply directly,
                -- BEFORE the explicit Web/Tools toggles below so those win.
                -- No-op when no ⚡/menu pick was made on this chat.
                require("koassistant.ui.dialogs").applyQuickReplyOverrides(config, ui and ui.koassistant)
                -- The Reply box's own Web and Text buttons, before the question
                -- below, which asks for the book's text when this reply searches it
                -- in two steps
                if viewer_web_search ~= nil then
                    config.enable_web_search = viewer_web_search
                end
                if viewer_tools ~= nil then
                    config.features = config.features or {}
                    config.features._tools_active = viewer_tools
                end

                -- The first reply of a reopened chat, and any reply that goes to
                -- another provider than the one that answered this chat last,
                -- is asked first (B395 slice 5, B806): what the chat was given
                -- is about to go out again. So is one that searches the book in two
                -- steps (B964). Cancel keeps the typed reply.
                local reply_book = (document_path ~= "__GENERAL_CHATS__" and document_path ~= "__LIBRARY_CHATS__")
                    and document_path or nil
                if not access_ok and require("koassistant.ui.data_access").beforeReply(ui and ui.koassistant, {
                        history = {
                            data_kinds = chat.data_kinds,
                            provider = answered_provider or chat.provider,
                            getMessages = function() return history:getMessages() end,
                        },
                        features = config.features,
                        provider = config.provider or config.default_provider,
                        path = reply_book,
                        ui = ui,
                        resumed = resume_pending,
                        search = not (without and without.tools) and BookToolRunner.asksFirst(config, searchUi()),
                        looks_up = not (without and without.tools)
                            and BookToolRunner.shouldUse(config, searchUi(), { offer = true, chat = history }),
                        on_cancel = function() self_viewer.reply_draft = question end,
                    }, function() self_viewer.onAskQuestion(self_viewer, question, "given", without) end) then
                    return
                end
                -- (this reply goes out with the reader's yes, or needed none)
                resume_pending = false

                -- The pictures that go with it (B085), as in the dialogs
                -- module's reply: whether this chat's model reads them, and
                -- whether they may go
                if access_ok ~= true and require("koassistant.ui.picture_menu").beforeReply(ui and ui.koassistant, {
                        history = history, features = config.features,
                        provider = config.provider or config.default_provider,
                        model = require("koassistant.request.model_constraints").dispatchModel(config),
                        path = reply_book, ui = ui,
                        on_cancel = function() self_viewer.reply_draft = question end,
                        pick = function(new_provider, new_model) self_viewer:pickChatModel(new_provider, new_model) end,
                        again = function() self_viewer.onAskQuestion(self_viewer, question, nil, without) end,
                    }, function() self_viewer.onAskQuestion(self_viewer, question, true, without) end) then
                    return
                end

                local D = require("koassistant.ui.dialogs")
                local send_cfg = without and D.withoutExtras(config, without) or config

                showLoadingDialog()

                UIManager:nextTick(function()
                    local function shownWindow() return own_viewer or self_viewer end
                    -- Opened from Background tasks (B930): in the reader that
                    -- is there by then, over whatever stands open, and with no
                    -- chat list under it to refresh at its close
                    local function goOn()
                        local plugin = require("koassistant.ui.background_tasks").pluginInstance()
                        if plugin then ui = plugin.ui end
                    end
                    local function reopen(draft)
                        goOn()
                        on_list_changed = nil
                        -- (the same chat opened from the list meanwhile shows less than this)
                        local other = self_ref.current_chat_viewer
                        if other and other.original_history and other ~= own_viewer
                                and other.original_history.conversation_id == history.conversation_id then
                            other:onClose()
                        end
                        showChatViewer(history:createResultText(chat_highlighted_text, config), nil,
                            viewer_web_search, viewer_tools, viewer_mode)
                        BackgroundChat.giveBack(own_viewer, draft)
                    end
                    -- Use callback pattern for streaming support
                    local function onResponseComplete(success, answer, err, saved)
                        if success and answer then
                            if BackgroundChat.waits(history, not saved, reopen) then return end
                            local new_content = history:createResultText(chat_highlighted_text, config)
                            showChatViewer(new_content, nil, viewer_web_search, viewer_tools, viewer_mode)
                        elseif not BackgroundChat.failed(history, err) then
                            D.showReplyError(shownWindow, question, err, D.retryOffer(send_cfg, searchUi(), history), function(window, dropped)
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
                        local attach_kinds = A.addTo(history, A.forProvider(A.getList(),
                            config.features, config.provider or config.default_provider, ui), send_cfg.features, reply_book)
                        if attach_kinds then
                            -- (what it holds joins the chat's record of what it was given)
                            chat.data_kinds = require("koassistant.ui.data_access").joinKinds(
                                chat.data_kinds, attach_kinds)
                            A.clear()
                        end
                    end

                    local answer = addMessage(question, false, onResponseComplete, send_cfg, function(resend)
                        BackgroundChat.offerReply({
                            config = send_cfg, history = history, question = question,
                            window = shownWindow, reopen = reopen,
                            resend = function()
                                goOn()
                                resend()
                            end,
                        })
                    end)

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
                    local save_ok = chat_history_manager:saveConversation(history,
                        { from = chat, path = document_path, config = config, ui = ui })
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
                                        -- (who answered, not the reader's provider of today)
                                        provider = answered_provider or chat.provider,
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
                if self_ref.current_chat_viewer == own_viewer then self_ref.current_chat_viewer = nil end
                own_viewer = nil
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
            _initial_place = at or state and state.place or nil,
            -- what is typed and not sent, a failed reply's question included
            reply_draft = state and state.reply_draft or nil,
        }

        own_viewer = viewer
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
        text = _("Are you sure you want to delete this chat?")
            .. require("koassistant.chat.background_chat").deleteNote({ chat_id }),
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
        text = _("Are you sure you want to delete this chat?")
            .. require("koassistant.chat.background_chat").deleteNote({ chat_id }),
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

--- The chats of a group (Group Hub's row): those of its books, and the ones
--- about several books that were started from it or are about books of it alone.
--- The hub lies under the list.
function ChatHistoryDialog:showChatsForGroup(ui, group_id, chat_history_manager, config)
    safeClose(self.current_menu)
    self.current_menu = nil
    local group = require("koassistant.books.book_groups").byId(group_id)
    if not group then return end

    local member = {}
    for _idx, path in ipairs(group.books) do member[path] = true end
    local places = {}
    for _idx, path in ipairs(chat_history_manager:chatPlaces()) do
        if member[path] or path == "__LIBRARY_CHATS__" then places[#places + 1] = path end
    end
    local chats = chat_history_manager:findChats(function(chat, path)
        if member[path] then return true end
        local about = chat.metadata or {}
        if about.group_launch and about.group_launch.id == group_id then return true end
        local books = about.books_info or {}
        for _idx, book in ipairs(books) do
            if not member[book.file] then return false end
        end
        return #books > 0
    end, places)
    if #chats == 0 then
        UIManager:show(InfoMessage:new{ text = _("No saved chats about these books yet."), timeout = 3 })
        return
    end
    self:_showChats(ui, chat_history_manager, config, nil, {
        title = T(_("%1 (%2)"), _("Chats"), #chats),
        about = require("koassistant.books.book_groups_ui").displayName(group),
        entries = chats,
        across = true,
        here = _("These chats"),
        menu = function(find)
            local plugin = ui and ui.koassistant
            require("koassistant.ui.icon_menu").show(self.current_menu, find, plugin)
        end,
        up = function() end,
        again = function() self:showChatsForGroup(ui, group_id, chat_history_manager, config) end,
    })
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

    local select_mode = nav_context and nav_context.select_mode
    self:_showChats(ui, chat_history_manager, config, nav_context or {}, {
        title = select_mode and _("Select chat to attach") or _("Starred Chats"),
        entries = starred,
        across = true,
        all_starred = true,
        here = _("Starred"),
        menu = function(find) self:_showViewMenu(ui, chat_history_manager, config, "chats", find) end,
        up = function()
            -- Keep nav_context (select_mode must survive back-navigation)
            self:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
        end,
        again = function()
            self:showStarredChats(ui, chat_history_manager, config, nav_context)
        end,
    })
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
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        onLeftButtonTap = function()
            self_ref:_showViewMenu(ui, chat_history_manager, config, "tag",
                self_ref:_findInAll(ui, chat_history_manager, config, nil, function()
                    self_ref:showChatsByTagBrowser(ui, chat_history_manager, config)
                end))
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

    self:_showChats(ui, chat_history_manager, config, nil, {
        title = "#" .. tag .. " (" .. #chats .. ")",
        entries = chats,
        across = true,
        here = _("This tag"),
        menu = function(find) self:_showViewMenu(ui, chat_history_manager, config, "chats", find) end,
        up = function() self:showChatsByTagBrowser(ui, chat_history_manager, config) end,
        again = function() self:showChatsForTag(ui, tag, chat_history_manager, config) end,
    })
end

return ChatHistoryDialog
