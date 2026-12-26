--[[--
The filter of a list of chats: which of them it shows, by the action a chat
was started with, the models that answered in it, when it was last used, how
long it is, its star and its tags.

Its window has a dial for each ("Model: Any ▾") and, on its button, how many
chats the picks leave. A dial offers what the chats of that list have, each
with its number under the picks of the other dials, so that no pick ends in an
empty list; one that could not narrow the list is grey.

What is picked is a plain table, { [dial] = value }, held by the page that
shows the list and stored nowhere. Pure but for `show`.

@module koassistant.chat.chat_filter
]]

local ChatList = require("koassistant.chat.chat_list")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ChatFilter = {}
ChatFilter.__index = ChatFilter

local DAY = 24 * 60 * 60
-- A dial has half the window: a longer value is cut on it, never in its list
local DIAL_LETTERS = 22

-- The times to pick from: used within so many days, or not for so many
local TIMES = {
    { value = "in7", text = _("Last 7 days"), within = 7 },
    { value = "in30", text = _("Last 30 days"), within = 30 },
    { value = "in365", text = _("Last 12 months"), within = 365 },
    { value = "over30", text = _("More than 30 days ago"), over = 30 },
    { value = "over182", text = _("More than 6 months ago"), over = 182 },
    { value = "over365", text = _("More than a year ago"), over = 365 },
}

local function textIn(list, value)
    for _idx, one in ipairs(list) do if one.value == value then return one.text end end
    return value
end

local LENGTHS = { { value = "one", text = _("One answer") }, { value = "more", text = _("Two or more answers") } }
local STARS = { { value = "yes", text = _("Yes") }, { value = "no", text = _("No") } }

-- The dials, in the window's order:
--   dial = the words on it, title = its list's,
--   of(chat, summary, age in days) = the values a chat has for it ("" = none),
--   text(value) = a value in its list, line(value) = the same on the page's
--   line, where no name stands before it (not said: the text),
--   order = a list of values that keep their order (not said: the most first)
local DIALS = {
    {
        id = "action", title = _("Action"),
        dial = function(value) return T(_("Action: %1 ▾"), value) end,
        of = function(chat) return { chat.prompt_action or "" } end,
        text = function(value) return value == "" and _("Typed question") or value end,
    },
    {
        id = "model", title = _("Model"),
        dial = function(value) return T(_("Model: %1 ▾"), value) end,
        of = function(_chat, summary) return summary.models end,
        text = function(value) return value end,
    },
    {
        id = "date", title = _("Date"), order = TIMES,
        dial = function(value) return T(_("Date: %1 ▾"), value) end,
        of = function(_chat, _summary, age)
            local has = {}
            for _idx, time in ipairs(TIMES) do
                if time.within and age <= time.within or time.over and age > time.over then
                    has[#has + 1] = time.value
                end
            end
            return has
        end,
        text = function(value) return textIn(TIMES, value) end,
    },
    {
        id = "length", title = _("Length"), order = LENGTHS,
        dial = function(value) return T(_("Length: %1 ▾"), value) end,
        of = function(_chat, summary) return { summary.answers < 2 and "one" or "more" } end,
        text = function(value) return textIn(LENGTHS, value) end,
    },
    {
        id = "star", title = _("Starred"), order = STARS,
        dial = function(value) return T(_("Starred: %1 ▾"), value) end,
        of = function(chat) return { chat.starred and "yes" or "no" } end,
        text = function(value) return textIn(STARS, value) end,
        line = function(value) return value == "yes" and _("Starred") or _("Not starred") end,
    },
    {
        id = "tag", title = _("Tag"),
        dial = function(value) return T(_("Tag: %1 ▾"), value) end,
        of = function(chat) return chat.tags and #chat.tags > 0 and chat.tags or { "" } end,
        text = function(value) return value == "" and _("None") or "#" .. value end,
        line = function(value) return value == "" and _("No tag") or "#" .. value end,
    },
}
local DIAL = {}
for _idx, dial in ipairs(DIALS) do DIAL[dial.id] = dial end

--- The chats of a list, read once for the filter.
--- @param entries table { { chat = , document_path = }, ... }: whole chats, or
---   the light ones a child process brought (ChatList.light)
--- @param now number|nil the time a chat's age is counted from
function ChatFilter.new(entries, now)
    now = now or os.time()
    local chats = {}
    for i, entry in ipairs(entries) do
        local summary = ChatList.summary(entry.chat)
        local age = (now - (entry.chat.timestamp or 0)) / DAY
        local has = {}
        for _idx, dial in ipairs(DIALS) do
            has[dial.id] = {}
            for _jdx, value in ipairs(dial.of(entry.chat, summary, age)) do has[dial.id][value] = true end
        end
        chats[i] = { entry = entry, has = has }
    end
    return setmetatable({ chats = chats }, ChatFilter)
end

-- Whether a chat has every value picked; `but` = the dial that is not asked
local function passes(chat, picks, but)
    for id, value in pairs(picks) do
        if id ~= but and not chat.has[id][value] then return false end
    end
    return true
end

--- The chats the picks leave, in the list's order.
--- @param picks table { [dial] = value }
function ChatFilter:left(picks)
    local left = {}
    for _idx, chat in ipairs(self.chats) do
        if passes(chat, picks) then left[#left + 1] = chat.entry end
    end
    return left
end

--- What a dial offers under the picks of the others.
--- @param id string the dial
--- @param picks table
--- @return table { { value = , text = , count = how many chats it leaves }, ... }
function ChatFilter:options(id, picks)
    local dial, counts = DIAL[id], {}
    for _idx, chat in ipairs(self.chats) do
        if passes(chat, picks, id) then
            for value in pairs(chat.has[id]) do counts[value] = (counts[value] or 0) + 1 end
        end
    end
    local options = {}
    if dial.order then
        for _idx, one in ipairs(dial.order) do
            if counts[one.value] then
                options[#options + 1] = { value = one.value, text = one.text, count = counts[one.value] }
            end
        end
    else
        for value, count in pairs(counts) do
            options[#options + 1] = { value = value, text = dial.text(value), count = count }
        end
        table.sort(options, function(a, b)
            if a.count ~= b.count then return a.count > b.count end
            return a.text < b.text
        end)
    end
    return options
end

--- Whether a dial could narrow the list at all.
function ChatFilter:narrows(id)
    for _idx, option in ipairs(self:options(id, {})) do
        if option.count < #self.chats then return true end
    end
    return false
end

--- What is picked, in one line for the page ("Explain · One answer"); nil when
--- nothing is.
function ChatFilter.line(picks)
    local parts = {}
    for _idx, dial in ipairs(DIALS) do
        local value = picks[dial.id]
        if value ~= nil then parts[#parts + 1] = (dial.line or dial.text)(value) end
    end
    return #parts > 0 and table.concat(parts, " \u{00B7} ") or nil
end

--- The window: a dial for each thing to pick by, and how many chats are left.
--- @param plugin table the plugin instance (a dial's list is its quick list popup)
--- @param filter table ChatFilter.new's
--- @param picks table what is picked as it opens
--- @param on_show function(picks) the button at its end
function ChatFilter.show(plugin, filter, picks, on_show)
    local UIManager = require("ui/uimanager")
    local picked = {}
    for id, value in pairs(picks) do picked[id] = value end
    local dialog, build

    local function dialOf(id)
        local dial, value = DIAL[id], picked[id]
        local text = value ~= nil and dial.text(value) or _("Any")
        return {
            id = id, text = dial.dial(require("koassistant.books.book_groups").shortName(text, DIAL_LETTERS)),
            font_size = 16, font_bold = false, enabled = value ~= nil or filter:narrows(id),
            callback = function()
                local rows = { {
                    text = _("Any"),
                    checked_func = function() return picked[id] == nil end,
                    callback = function() picked[id] = nil end,
                } }
                for _idx, option in ipairs(filter:options(id, picked)) do
                    rows[#rows + 1] = {
                        text = T(_("%1 (%2)"), option.text, option.count),
                        checked_func = function() return picked[id] == option.value end,
                        callback = function() picked[id] = option.value end,
                    }
                end
                plugin:showQuickSettingsPopup(dial.title, rows, true, build, function()
                    return dialog:getButtonById(id).dimen
                end)
            end,
        }
    end

    build = function()
        if dialog then UIManager:close(dialog) end
        local count = #filter:left(picked)
        dialog = require("ui/widget/buttondialog"):new{
            title = _("Filter chats"),
            title_align = "center",
            buttons = {
                { dialOf("action"), dialOf("model") },
                { dialOf("date"), dialOf("length") },
                { dialOf("star"), dialOf("tag") },
                {},
                {
                    { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                    { text = count == 1 and _("Show 1 chat") or T(_("Show %1 chats"), count), callback = function()
                        UIManager:close(dialog)
                        on_show(picked)
                    end },
                },
            },
        }
        UIManager:show(dialog)
    end
    build()
end

return ChatFilter
