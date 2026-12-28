--[[--
A list of chats, built one way whichever list it is: a book's chats, the
general and the library ones, the starred ones, a domain's, a tag's, and the
list a chat is attached from.

A row is the chat's title and, on a line of its own under it, when the chat
was last saved and which models answered in it, the newest first:

    Explain: the bell that rings twice                          6
    2026-12-23 22:47 · gpt-6.1-terra, claude-opus-5-6

A list that holds the chats of several books names the book between the two.
The number at the row's end is how many messages the chat's window shows. A
chat a search found shows the words around the place instead, and its date at
the row's end.

@module koassistant.chat.chat_list
]]

local MessageHistory = require("koassistant.request.message_history")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ChatList = {}

local GENERAL, LIBRARY = "__GENERAL_CHATS__", "__LIBRARY_CHATS__"
-- A row names this many models and counts the rest
local MODELS_ON_A_ROW = 3
-- A book's title is cut after so many letters: the models come after it
local BOOK_LETTERS = 30

--- A chat's title as a list shows it: a chat started from a window says which
--- kind of window, and a chat about an X-Ray entry that it is one, before its
--- title ("Footnote · ...", "X-Ray · ...": B824). The title on record is
--- untouched.
--- @param chat table
--- @param only_kind string|nil a list of one kind alone (the X-Ray browser's
---   X-Ray chats) shows no label: its own title says it
function ChatList.title(chat, only_kind)
    local title = chat.title or _("Untitled Chat")
    if only_kind and only_kind == chat.launched_from then return title end
    local label = require("koassistant.ui.window_chat").listLabel(chat.launched_from)
    return label and (label .. " \u{00B7} " .. title) or title
end

--- What a chat is about, for a list that holds the chats of several books.
--- @param document_path string the store the chat is in
function ChatList.bookOf(chat, document_path)
    if document_path == GENERAL then return _("General Chat") end
    if document_path == LIBRARY then return _("Library Chat") end
    local title = chat.book_title
    if type(title) ~= "string" or not title:find("%S") then
        title = document_path:match("([^/]+)%.[^%.]+$") or document_path:match("([^/]+)$") or document_path
    end
    return title
end

-- Names in one line: so many of them, the rest counted ("a, b, c +2")
local function inOneLine(names, most)
    if #names == 0 then return nil end
    local shown = math.min(#names, most or #names)
    local line = table.concat(names, ", ", 1, shown)
    return #names > shown and (line .. " +" .. (#names - shown)) or line
end

--- The models that answered in a chat, in one line, the newest first.
--- @param messages table the chat's messages
--- @param model string|nil the model on the chat's record
--- @param most number|nil name this many and count the rest
--- @return string|nil nil when nothing is known of any
function ChatList.models(messages, model, most)
    return inOneLine(MessageHistory.modelNames((MessageHistory.modelsUsed(messages, model))), most) or model
end

--- What a list asks of a chat's messages: the names of the models that
--- answered (the newest answer's first), how many messages its window shows
--- and how many of them are answers.
--- @param chat table a saved chat, or a light one, which brings it along
--- @return table { models = { name, ... }, shown = , answers = }
function ChatList.summary(chat)
    if chat.summary then return chat.summary end
    local shown, answers = MessageHistory.shown(chat.messages), 0
    for _idx, message in ipairs(shown) do
        if message.role == MessageHistory.ROLES.ASSISTANT then answers = answers + 1 end
    end
    return {
        models = MessageHistory.modelNames((MessageHistory.modelsUsed(chat.messages, chat.model))),
        shown = #shown, answers = answers,
    }
end

--- A chat without its messages, with all that its row and the filter ask of
--- it: what a child process that read every chat hands back through its pipe.
--- Whatever is done with the chat reads the whole one first
--- (ChatHistoryManager:getChatById); a light one is never saved.
function ChatList.light(chat)
    return {
        id = chat.id, title = chat.title, timestamp = chat.timestamp, starred = chat.starred, tags = chat.tags,
        prompt_action = chat.prompt_action, launched_from = chat.launched_from, book_title = chat.book_title,
        model = chat.model, summary = ChatList.summary(chat),
    }
end

--- One row. The caller adds what a tap on it does.
--- @param chat table a chat as its store keeps it, or a light one
--- @param opts table|nil {
---   document_path = names the chat's book on the row (a list across books),
---   only_kind = see title,
---   all_starred = the list of the starred chats: no star on each,
---   words = what a search shows of the chat it found (chat_search.lua) }
function ChatList.row(chat, opts)
    opts = opts or {}
    local function date(with_time)
        return chat.timestamp and os.date(with_time and "%Y-%m-%d %H:%M" or "%Y-%m-%d", chat.timestamp) or nil
    end
    local summary
    local function of(what)
        summary = summary or ChatList.summary(chat)
        return summary[what]
    end
    return {
        text = (chat.starred and not opts.all_starred and "\u{2605} " or "") .. ChatList.title(chat, opts.only_kind),
        -- Worded when the row is drawn: only the page on the screen is paid for
        list_row = {
            right = function()
                return opts.words and date() or tostring(of("shown"))
            end,
            detail = function()
                local parts = {}
                if not opts.words then parts[1] = date(not opts.document_path) end
                if opts.document_path then
                    parts[#parts + 1] = require("koassistant.books.book_groups").shortName(
                        ChatList.bookOf(chat, opts.document_path), BOOK_LETTERS)
                end
                parts[#parts + 1] = opts.words or inOneLine(of("models"), MODELS_ON_A_ROW) or chat.model
                return table.concat(parts, " \u{00B7} ")
            end,
        },
    }
end

--- What the menu of a chat says of it under its title: when it was saved, the
--- models that answered in it, how many messages it has. More than one model:
--- each on a line of its own with its number of answers, and with its
--- provider where they were not all of one.
--- @param chat table
--- @param providerName function(id) the provider's name on the screen
--- @return string
function ChatList.facts(chat, providerName)
    local lines = { _("Date:") .. " " .. os.date("%Y-%m-%d %H:%M", chat.timestamp or 0) }
    local models = MessageHistory.modelsUsed(chat.messages, chat.model)
    if #models < 2 then
        lines[2] = _("Model:") .. " " .. (models[1] and models[1].model or chat.model or _("Unknown"))
    else
        local first, two
        for _idx, entry in ipairs(models) do
            first = first or entry.provider
            if entry.provider and entry.provider ~= first then two = true end
        end
        lines[2] = _("Models:")
        for _idx, entry in ipairs(models) do
            local name = entry.model or _("default model")
            local provider = two and entry.provider and providerName(entry.provider)
            if provider and provider ~= name then name = name .. " (" .. provider .. ")" end
            lines[#lines + 1] = "\u{2022} " .. T(entry.answers == 1 and _("%1: 1 answer") or _("%1: %2 answers"),
                name, entry.answers)
        end
    end
    lines[#lines + 1] = _("Messages:") .. " " .. MessageHistory.shownCount(chat.messages)
    return table.concat(lines, "\n")
end

--- The page those rows stand on: a full page with a way up.
--- @param o table what differs from list to list, in the words of KOReader's
---   list (Menu): title, subtitle (the line under it: whose chats they are, what
---   a filter shows),
---   item_table (rows of ChatList.row), onReturn (the way up),
---   title_bar_left_icon with onLeftButtonTap (the ☰, where the list has one),
---   look (list_rows.lua; "roomy" when not said), and closed(menu): the reader
---   closed the page
--- @return table the list, not shown yet
function ChatList.page(o)
    local menu
    menu = require("ui/widget/menu"):new{
        title = o.title,
        subtitle = o.subtitle,
        item_table = o.item_table,
        is_borderless = true,
        is_popout = false,
        onScreenResize = require("koassistant.ui.full_page").onScreenResize,
        title_bar_fm_style = true,
        title_bar_left_icon = o.title_bar_left_icon,
        onLeftButtonTap = o.onLeftButtonTap,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        -- KOReader's own answer to a tap closes the page: a row decides that
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = o.onReturn,
        close_callback = function() o.closed(menu) end,
    }
    -- The arrow at the bottom is alive while there is a level above
    menu.paths = { true }
    require("koassistant.ui.list_rows").fit(menu, o.look or "roomy")
    return menu
end

return ChatList
