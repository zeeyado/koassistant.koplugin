--[[--
A window's own row of buttons (B744): which of a window's buttons stand on its
row, in the reader's order, and which are rows of its More… menu.

A window hands over every button it has, each a ButtonTable entry with an
`id`. The reader's picks go on the row, as many as fit at a readable size. What
a reader does with the answer and is not on the row is a row of More…, which
hangs from its own button; how the window shows its text (IN_GEAR) and the
list of buttons itself are rows of the window's gear, with the other settings.
One list per kind of window (LISTS), ticked and ordered on the list managers'
screen (prompts_manager.lua, showWindowButtonsManager).

The lists and what goes where are pure (the top of this file); the widgets
are required where they are used.

@module koassistant.ui.window_buttons
]]

local Constants = require("koassistant.core.constants")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local WindowButtons = {}

--- The id of the button that opens the menu of everything not on the row
WindowButtons.MORE = "more"

--- The buttons that say how the window shows its text: settings of it, so the
--- gear has them (WindowButtons.gearRows), on the row or not, and More… never.
local GEAR = { "toggle_markdown", "toggle_highlight", "toggle_quote" }
WindowButtons.IN_GEAR = {}
for _idx, id in ipairs(GEAR) do WindowButtons.IN_GEAR[id] = true end

--- One list per kind of window.
---   key          the setting that holds the reader's row (features.<key>:
---                a list of ids; anything else = as shipped)
---   ids          every button such a window can have, in the order More…
---                shows the ones that are not on the row; "" starts a new
---                group there (a double line)
---   shipped      the row as shipped, and `shipped_two` with Button Rows: Two;
---                a list without that one has one row whatever the setting says
---   switch       the setting that turns the whole row on (off as shipped), for
---                a window that goes without one (the Minimal Popup)
--- A window shows the buttons it has: an id it lacks takes no place.
WindowButtons.LISTS = {
    -- The chat window
    chat = {
        key = "chat_window_buttons",
        ids = {
            "ask_another_question", "copy_chat", "save_to_note", "save_to_notebook",
            "pin_star", "tag_chat", "save_chat", "export_chat",
            "", "show_picture", "show_reasoning", "show_sources",
            "", "toggle_markdown", "toggle_highlight", "top", "bottom",
            "", "close", "more",
        },
        shipped = {
            "ask_another_question", "copy_chat", "save_to_note", "save_to_notebook", "top", "bottom", "more", "close",
        },
        shipped_two = {
            "ask_another_question", "copy_chat", "save_to_note", "save_to_notebook", "pin_star", "tag_chat",
            "toggle_markdown", "toggle_highlight", "top", "bottom", "more", "close",
        },
    },
    -- A saved result's window, every kind of it: an action's result, a pinned
    -- answer, an AI Wiki entry, the X-Ray's Full View, a notebook, Reasoning
    -- and Sources. A kind shows the buttons it has (a notebook has Edit and
    -- Open in Reader where a result has Regenerate)
    result = {
        key = "result_window_buttons",
        ids = {
            "launch_chat", "copy_cache", "regenerate_cache", "edit_notebook", "open_reader",
            "export_cache", "artifacts", "group_hub", "open_book", "delete_cache",
            "", "info_cache",
            "", "toggle_markdown", "top", "bottom",
            "", "close", "more",
        },
        shipped = {
            "launch_chat", "copy_cache", "regenerate_cache", "edit_notebook", "open_reader", "top", "bottom",
            "more", "close",
        },
        shipped_two = {
            "launch_chat", "copy_cache", "regenerate_cache", "edit_notebook", "open_reader", "export_cache",
            "artifacts", "toggle_markdown", "info_cache", "delete_cache", "more", "close",
        },
    },
    -- The translate window. A translation no model wrote has With AI at the
    -- place of → Chat (one id: the way on from this window)
    translate = {
        key = "translate_window_buttons",
        ids = {
            "expand_view", "copy_chat", "save_to_note", "toggle_quote", "change_language", "export_chat",
            "", "show_picture", "show_reasoning", "show_sources",
            "", "toggle_markdown", "top", "bottom",
            "", "close", "more",
        },
        shipped = {
            "expand_view", "copy_chat", "save_to_note", "toggle_quote", "top", "bottom", "more", "close",
        },
        shipped_two = {
            "expand_view", "copy_chat", "save_to_note", "toggle_quote", "change_language", "toggle_markdown",
            "more", "close",
        },
    },
    -- An entry of KOReader's dictionary in the Minimal Popup (B1009,
    -- dict_popup.lua), for a reader who turned its row on. As shipped: what
    -- leads on from a definition and has no sign of its own there (the +
    -- keeps it, the foot line turns and lists the entries, a tap outside
    -- closes)
    dictionary = {
        key = "dict_popup_buttons",
        switch = "dict_popup_row",
        ids = {
            "wikipedia", "search", "translate", "ai_action", "ai_actions",
            "", "highlight", "copy_definition", "vocab_add", "look_up", "lookup_chat", "koreader_window",
            "", "more",
        },
        shipped = { "wikipedia", "search", "translate", "ai_action", "more" },
    },
}

--- The lists in the order the menus show them
WindowButtons.ORDER = { "chat", "result", "translate", "dictionary" }

--- A list's name, as its manager's title and its Settings row say it
-- @param name string a key of LISTS
-- @return string
function WindowButtons.listName(name)
    if name == "chat" then return _("Chat Window Buttons") end
    if name == "result" then return _("Artifact Window Buttons") end
    if name == "translate" then return _("Translate Window Buttons") end
    if name == "dictionary" then return _("Minimal Popup Buttons") end
    return tostring(name)
end

--- Every id of a list, without its group marks
-- @param name string a key of LISTS
-- @return table ids
function WindowButtons.listIds(name)
    local out = {}
    for _idx, id in ipairs(WindowButtons.LISTS[name].ids) do
        if id ~= "" then out[#out + 1] = id end
    end
    return out
end

--- How many rows a window's buttons may take (Settings: Menus & Buttons,
--- Button Rows): one as shipped, two for a reader who set it
-- @param features table|nil the reader's settings
-- @param name string|nil a key of LISTS: one that knows no second row has one
-- @return number 1 or 2
function WindowButtons.rowCount(features, name)
    if name and not WindowButtons.LISTS[name].shipped_two then return 1 end
    return type(features) == "table" and tonumber(features.window_button_rows) == 2 and 2 or 1
end

--- The buttons the reader has on a kind of window's row, in their order:
--- their own list, or the shipped one for the rows they set. More… is always
--- among them: it holds every other button.
-- @param name string a key of LISTS
-- @param features table|nil the reader's settings
-- @return table ids A list of its own
function WindowButtons.picked(name, features)
    local list = WindowButtons.LISTS[name]
    local shipped = WindowButtons.rowCount(features, name) == 2 and list.shipped_two or list.shipped
    local ids = Constants.pickedButtons(WindowButtons.listIds(name), shipped,
        type(features) == "table" and features[list.key] or nil)
    for _idx, id in ipairs(ids) do
        if id == WindowButtons.MORE then return ids end
    end
    ids[#ids + 1] = WindowButtons.MORE
    return ids
end

-- Whether a list of ids holds one
local function holds(ids, wanted)
    for _idx, id in ipairs(ids) do
        if id == wanted then return true end
    end
    return false
end

--- What goes where. The picked buttons this window has fill the rows in the
--- reader's order. A row before the last takes its even share of what is
--- left (two rows of twelve buttons are six and six), fewer when that many
--- have no room; on the last row, what does not fit goes under More… from
--- the row's end, More… and Close staying where they are. A window with
--- nothing left for More… has no button for it, and one button left stands
--- in its place, where it has the room: no menu of a single row. What an
--- answer came with changes nothing here, so a row stays as it is under the
--- finger.
-- @param picked table the reader's ids in order (WindowButtons.picked)
-- @param has table { [id] = true } the buttons this window has
-- @param rows number how many rows the buttons may take
-- @param fits function(ids) -> whether one row holds these buttons with every label readable
-- @param signs table|nil { [id] = true } the buttons that show a sign alone:
--   the last to give way, since an arrow under More… frees next to nothing
-- @return table the rows, each a list of ids
-- @return table { [id] = true } the ids on a row
function WindowButtons.layout(picked, has, rows, fits, signs)
    signs = signs or {}
    rows = math.max(1, rows or 1)
    -- `last` = what stands at More…'s place: itself, another button, or nothing
    local function place(last)
        local rest = {}
        for _idx, id in ipairs(picked) do
            if id == WindowButtons.MORE then
                rest[#rest + 1] = last
            elseif has[id] then
                rest[#rest + 1] = id
            end
        end
        if last and not holds(rest, last) then rest[#rest + 1] = last end
        local out, on_row = {}, {}
        for r = 1, rows do
            if #rest == 0 then break end
            local row, left = {}, {}
            if r < rows then
                for i = 1, math.ceil(#rest / (rows - r + 1)) do row[i] = rest[i] end
                while #row > 1 and not fits(row) do table.remove(row) end
                for i = #row + 1, #rest do left[#left + 1] = rest[i] end
            else
                for i, id in ipairs(rest) do row[i] = id end
                while #row > 1 and not fits(row) do
                    local drop
                    for i = #row, 1, -1 do
                        if row[i] ~= WindowButtons.MORE and row[i] ~= "close" then
                            if not signs[row[i]] then
                                drop = i
                                break
                            end
                            drop = drop or i
                        end
                    end
                    -- (only More… and Close left and still too wide: Close
                    -- goes, the X in the corner closes)
                    if not drop then
                        for i = #row, 1, -1 do
                            if row[i] ~= WindowButtons.MORE then
                                drop = i
                                break
                            end
                        end
                    end
                    table.remove(row, drop or #row)
                end
            end
            rest = left
            out[#out + 1] = row
            for _idx, id in ipairs(row) do on_row[id] = true end
        end
        -- the buttons that are left for More…
        local left = {}
        for id in pairs(has) do
            if id ~= WindowButtons.MORE and not on_row[id] and not WindowButtons.IN_GEAR[id] then
                left[#left + 1] = id
            end
        end
        return out, on_row, left
    end
    local out, on_row, left = place(WindowButtons.MORE)
    if #left < 2 then
        local out2, on_row2, left2 = place(left[1])
        if #left2 == 0 then return out2, on_row2 end
    end
    return out, on_row
end

--- A button's name on the list that picks a window's row, and what it is for
-- @param id string
-- @return string name
-- @return string what it is for ("" when the name says it)
function WindowButtons.words(id)
    if id == "ask_another_question" then return _("Reply"), _("write the next message") end
    if id == "copy_chat" or id == "copy_cache" then return _("Copy"), "" end
    if id == "save_to_note" then return _("Save to Note"), _("the answer as the passage's note") end
    if id == "save_to_notebook" then return _("Notebook"), _("add to this book's notebook") end
    if id == "more" then return _("More…"), _("every other button") end
    if id == "close" then return _("Close"), _("the X in the corner closes too") end
    if id == "pin_star" then return _("Pin") .. " / \u{2605}", _("pin the answer, star the chat") end
    if id == "tag_chat" then return "# " .. _("Tags"), "" end
    if id == "save_chat" then return _("Save") .. " / " .. _("Autosaved"), "" end
    if id == "export_chat" or id == "export_cache" then return _("Export"), "" end
    if id == "show_picture" then return _("Show Picture"), _("what you picked on the page") end
    if id == "show_reasoning" then return _("Show Reasoning"), _("the model's thinking") end
    if id == "show_sources" then return _("Show Sources"), _("web sources, lookups in the text") end
    if id == "toggle_markdown" then return "MD ON / TXT ON", _("Markdown or plain, also in the gear") end
    if id == "toggle_highlight" then return _("Hide Quote"), _("the selected words, also in the gear") end
    if id == "top" then return "\u{21F1}", _("first page") end
    if id == "bottom" then return "\u{21F2}", _("last page") end
    if id == "launch_chat" then return _("→ Chat"), _("ask about this result") end
    if id == "expand_view" then return _("→ Chat") .. " / " .. _("With AI"), _("With AI after Google Translate") end
    if id == "toggle_quote" then return _("Show Original"), _("what you translated, also in the gear") end
    if id == "change_language" then return _("Language"), _("translate into another one") end
    if id == "regenerate_cache" then return _("Regenerate"), _("or Update: make it again") end
    if id == "edit_notebook" then return _("Edit"), _("a notebook") end
    if id == "open_reader" then return _("Open in Reader"), _("a notebook") end
    if id == "artifacts" then return _("Artifacts"), _("this book's other results") end
    if id == "group_hub" then return "\u{2192} " .. _("Group"), _("the group's other books") end
    if id == "open_book" then return _("Open Doc"), _("open the book") end
    if id == "delete_cache" then return _("Delete"), "" end
    if id == "info_cache" then return _("Info"), _("model, date, what it was made from") end
    if id == "wikipedia" then return _("Wikipedia"), _("the word's article") end
    if id == "search" then return _("Search"), _("the word in the book") end
    if id == "translate" then return _("Translate"), _("the word") end
    if id == "ai_action" then return _("Your AI action"), _("the Bypass Action, hold it for others") end
    if id == "ai_actions" then return _("AI Actions…"), _("pick one each time") end
    if id == "highlight" then return _("Highlight"), _("the word alone, no note") end
    if id == "copy_definition" then return _("Copy"), _("the definition") end
    if id == "vocab_add" then return _("+Vocab"), _("KOReader's Vocabulary builder") end
    if id == "look_up" then return _("Look Up…"), _("another word") end
    if id == "lookup_chat" then return _("→ Chat"), _("ask about this entry") end
    if id == "koreader_window" then return "KOReader", _("its own dictionary window") end
    return tostring(id), ""
end

-- A button's label
local function labelOf(def)
    if def.text_func then return def.text_func() or "" end
    return def.text or ""
end

-- The labels a button changes between while its window stands (Autosaved
-- after a save, the view after its switch): it gets the room of the longest
local STATES = {
    save_chat = function() return { _("Save"), _("Saved"), _("Autosaved") } end,
    toggle_markdown = function() return { "MD ON", "TXT ON" } end,
    toggle_highlight = function() return { _("Show Quote"), _("Hide Quote") } end,
    toggle_quote = function() return { _("Show Original"), _("Hide Original") } end,
    vocab_add = function() return { _("+Vocab"), _("Added") } end,
    highlight = function() return { _("Highlight"), _("Unhighlight") } end,
}

-- Every label a button shows while its window stands: an entry of a row that
-- is no list's names its own in `koa_words`
local function labelsOf(def)
    if def.koa_words then return def.koa_words end
    if def.id and STATES[def.id] then return STATES[def.id]() end
    return { labelOf(def) }
end

--- A button's icon, for a reader who has icons in place of words (Settings:
--- Menus & Buttons, Icons on Window Buttons): glyphs of the symbols font every
--- KOReader ships and draws its own interface with, so nothing is installed
--- for them. The pencil is KOReader's own mark for a note. A button that is
--- not here keeps its words: MD ON, which is a state, and → Chat, whose arrow
--- is its sign.
WindowButtons.ICONS = {
    ask_another_question = "\u{F112}",
    copy_chat = "\u{F0C5}", copy_cache = "\u{F0C5}",
    save_to_note = "\u{F040}", save_to_notebook = "\u{F02D}",
    pin_star = "\u{F08D}", tag_chat = "\u{F02B}", save_chat = "\u{F0C7}",
    export_chat = "\u{F08E}", export_cache = "\u{F08E}",
    show_picture = "\u{F03E}", show_reasoning = "\u{F0EB}", show_sources = "\u{F0C1}",
    toggle_highlight = "\u{F10D}", toggle_quote = "\u{F10D}", change_language = "\u{F1AB}",
    regenerate_cache = "\u{F021}", edit_notebook = "\u{F044}", open_reader = "\u{F02D}",
    artifacts = "\u{F03A}", group_hub = "\u{F07C}", open_book = "\u{F02D}",
    delete_cache = "\u{F014}", info_cache = "\u{F05A}",
    more = "\u{F141}", close = "\u{F00D}",
    -- the Minimal Popup's over KOReader's dictionary (its AI action keeps its
    -- name: which one it is, is the reader's)
    wikipedia = "\u{F266}", search = "\u{F002}", translate = "\u{F1AB}", ai_actions = "\u{F0D0}",
    highlight = "\u{F1FC}", copy_definition = "\u{F0C5}", vocab_add = "\u{F19D}", look_up = "\u{F11C}",
    -- the waiting and the streaming window's own (request/stream_handler.lua)
    stop = "\u{F04D}", background = "\u{F017}", quick_retry = "\u{F0E7}",
}

-- The buttons that keep their words beside the icon: a window's first one
local ICON_AND_WORDS = { ask_another_question = true, stop = true }

--- Whether the buttons of our windows show icons in place of words
-- @param features table|nil the reader's settings
-- @return boolean
function WindowButtons.icons(features)
    return type(features) == "table" and features.window_button_icons == true
end

--- A button as its row shows it: itself, or for a reader with icons a copy
--- of it that shows its icon. `koa_icon` names the icon of an entry whose id
--- is another button's (KOReader runs the button named "close" for the Back
--- key, which is Stop in a window that waits). In a row of icons no button is
--- narrower than the others.
-- @param def table a ButtonTable entry
-- @param icons boolean WindowButtons.icons
-- @return table
function WindowButtons.drawn(def, icons)
    if not icons then return def end
    local copy = {}
    for k, v in pairs(def) do copy[k] = v end
    copy.koa_sign = nil
    local name = def.koa_icon or def.id
    local icon = WindowButtons.ICONS[name]
    if icon then
        copy.text = ICON_AND_WORDS[name] and (icon .. " " .. labelOf(def)) or icon
        copy.text_func, copy.koa_words = nil, { copy.text }
    end
    return copy
end

--- Whether a window's row shows a button as an icon alone: its words then
--- have nowhere to change
-- @param window table a window whose rows WindowButtons.rows built
-- @param id string the button's id
-- @return boolean
function WindowButtons.showsIcon(window, id)
    local state = window._row_buttons
    return state ~= nil and state.icons and WindowButtons.ICONS[id] ~= nil and not ICON_AND_WORDS[id]
end

--- A button's name with its icon in front, for a list: where the row shows
--- icons, More… and the list that picks the row say which is which
-- @param id string
-- @param words string
-- @param icons boolean WindowButtons.icons
-- @return string
function WindowButtons.withIcon(id, words, icons)
    local icon = icons and WindowButtons.ICONS[id]
    return icon and (icon .. "  " .. words) or words
end

-- A button's words as a row of a menu (More…, the gear), where they are not
-- the button's own: a row has room for words where the button has a mark
local MENU_WORDS = {
    pin_star = function() return _("Pin") .. " / \u{2605}" end,
    tag_chat = function() return "# " .. _("Tags") end,
    toggle_markdown = function(window)
        return T(_("View: %1"), window.render_markdown and _("Markdown") or _("Plain Text"))
    end,
    top = function() return "\u{21F1} " .. _("First page") end,
    bottom = function() return "\u{21F2} " .. _("Last page") end,
    show_picture = function() return _("Show Picture") end,
    -- (a model asks itself what it must not give away, and no protection
    -- keeps that text to the reader's place: said before it is opened)
    show_reasoning = function(window)
        if require("koassistant.tools.book_tool_runner").hidesThinking(window.configuration, window._ui) then
            return _("Show Reasoning (may contain spoilers)")
        end
        return _("Show Reasoning")
    end,
    show_sources = function() return _("Show Sources") end,
    info_cache = function() return _("About this result…") end,
    copy_definition = function() return _("Copy the definition") end,
    vocab_add = function() return _("Add to vocabulary builder") end,
    look_up = function() return _("Look up another word…") end,
    koreader_window = function() return _("Open KOReader's dictionary") end,
}

--- A button's words as a row of a menu
function WindowButtons.menuText(def, window)
    local words = MENU_WORDS[def.id]
    if words then return words(window) end
    return labelOf(def)
end

-- ── How a row looks ─────────────────────────────────────────────────────────

--- The words on a window's row. KOReader's buttons have 20, bold: on a window
--- of ours they stood heavier than the answer above them, and six filled the
--- row. All words of a row have one size, the smaller of these two only where
--- the reader's language needs it.
WindowButtons.FONT_SIZE = 16
WindowButtons.LEAST_FONT_SIZE = 14

--- The size of a row of icons, about that of the title bar's own
WindowButtons.ICON_SIZE = 20

--- What a finger needs across, for a button that shows a sign alone (an
--- arrow): about seven millimetres (unscaled)
WindowButtons.FINGER = 46

--- The widths of a row's buttons. A sign alone takes what a finger needs and
--- no more. The buttons with words share the rest evenly, and one whose words
--- need more than an even share gets what they need. A row of signs alone is
--- shared evenly.
-- @param needs table what each button's label needs across, with its air
-- @param signs table { [i] = true } the buttons that show a sign alone
-- @param available number the row's width for its buttons
-- @param finger number what a sign alone gets at least
-- @return table|nil the widths, `available` in all; nil where the labels have no room
function WindowButtons.widths(needs, signs, available, finger)
    local widths, free, left = {}, {}, available
    for i, need in ipairs(needs) do
        if signs[i] then
            widths[i] = math.max(need, finger)
            left = left - widths[i]
        else
            free[#free + 1] = i
        end
    end
    if #free == 0 then
        left = available
        for i in ipairs(needs) do free[i], widths[i] = i, nil end
    end
    repeat
        local grew = false
        local share = left / #free
        for at = #free, 1, -1 do
            local i = free[at]
            if needs[i] > share then
                widths[i] = needs[i]
                left = left - needs[i]
                table.remove(free, at)
                grew = true
            end
        end
    until not grew or #free == 0
    if #free == 0 then return nil end
    -- (whole pixels, the odd ones to the first of them: the row is exactly
    -- as wide as its window's)
    local share = math.floor(left / #free)
    for at, i in ipairs(free) do
        widths[i] = share + (at <= left - share * #free and 1 or 0)
    end
    return widths
end

--- What a label needs across at a size, as KOReader's button draws it (not
--- bold), with the air beside it: measured once per label and size (a chat
--- window is built again at every reply), again on a screen of another size.
-- @return number|nil pixels; nil where nothing can be measured
local need_memo, need_memo_size = {}, 0
function WindowButtons.needOf(text, size)
    local key = size .. " " .. require("device").screen:scaleBySize(100) .. "\n" .. text
    if need_memo[key] then return need_memo[key] end
    local ok, need = pcall(function()
        local Size = require("ui/size")
        local button = require("ui/widget/button"):new{
            text = text, bordersize = 0, margin = 0,
            padding = Size.padding.buttontable, padding_h = Size.padding.default,
            text_font_size = size, text_font_bold = false,
        }
        local w = button:getSize().w
        if button.free then button:free() end
        return w
    end)
    if not (ok and type(need) == "number" and need > 0) then return nil end
    if need_memo_size > 600 then need_memo, need_memo_size = {}, 0 end
    need_memo[key] = need
    need_memo_size = need_memo_size + 1
    return need
end

--- How one row of buttons is drawn at this width: the size of its words, the
--- largest one at which every label stands on one line, and each button's
--- width. An entry that shows a sign alone has `koa_sign`.
-- @param defs table the buttons (ButtonTable entries, as WindowButtons.drawn gives them)
-- @param width number the table's width
-- @param icons boolean WindowButtons.icons: the row starts at the icons' size
-- @return number|nil the size; nil where the labels have no room at any
-- @return table|nil the widths (nil with a size: they could not be measured)
function WindowButtons.fit(defs, width, icons)
    local Size = require("ui/size")
    local available = width - Size.line.medium * (#defs - 1)
    local finger = require("device").screen:scaleBySize(WindowButtons.FINGER)
    for size = icons and WindowButtons.ICON_SIZE or WindowButtons.FONT_SIZE, WindowButtons.LEAST_FONT_SIZE, -1 do
        local needs, signs = {}, {}
        for i, def in ipairs(defs) do
            for _idx, word in ipairs(labelsOf(def)) do
                local need = WindowButtons.needOf(word, size)
                -- (nothing to measure with: the look of a row must never cost
                -- the window; KOReader shares the row evenly then)
                if not need then return size end
                needs[i] = math.max(needs[i] or 0, need)
            end
            signs[i] = def.koa_sign
        end
        local widths = WindowButtons.widths(needs, signs, available, finger)
        if widths then return size, widths end
    end
    return nil
end

--- Gives a window's rows of buttons their look, in place: one size of words
--- for all of them, not bold, each button its width. A row whose labels fit
--- at no size is left to KOReader, which draws each as small as it must, and
--- so is a row of an entry's names (`koa_own_fit` on its first button): a long
--- one makes no other row small.
-- @param rows table rows of ButtonTable entries (as WindowButtons.drawn gives them)
-- @param width number the table's width
-- @param icons boolean WindowButtons.icons
-- @return table rows
function WindowButtons.dress(rows, width, icons)
    local size, widths = icons and WindowButtons.ICON_SIZE or WindowButtons.FONT_SIZE, {}
    for r, row in ipairs(rows) do
        if #row > 0 and not row[1].koa_own_fit then
            local fits
            fits, widths[r] = WindowButtons.fit(row, width, icons)
            size = math.min(size, fits or size)
        end
    end
    for r, row in ipairs(rows) do
        for i, def in ipairs(row) do
            def.font_size = size
            def.font_bold = false
            def.width = widths[r] and widths[r][i] or nil
        end
    end
    return rows
end

-- The reader's settings as they are now: a window's own copy may be from
-- before a change of the list
local function settingsOf(window)
    local plugin = window._plugin
    if plugin and plugin.settings and plugin.settings.readSetting then
        local features = plugin.settings:readSetting("features")
        if type(features) == "table" then return features end
    end
    local config = window.configuration
    return type(config) == "table" and type(config.features) == "table" and config.features or {}
end

-- What the last window of each kind was built with: its row's width and every
-- button's label. The list's screen measures the reader's picks with it.
local seen = {}

-- What goes where for a kind of window with the settings as they are, its
-- labels ({ [id] = { koa_words, koa_sign } }) and its row's width
local function laidOut(name, features, labels, width)
    local has, signs = {}, {}
    for id, label in pairs(labels) do has[id], signs[id] = true, label.koa_sign end
    return WindowButtons.layout(WindowButtons.picked(name, features), has,
        WindowButtons.rowCount(features, name), function(row_ids)
            if #row_ids <= 1 then return true end
            local row_defs = {}
            for i, id in ipairs(row_ids) do row_defs[i] = labels[id] end
            return WindowButtons.fit(row_defs, width, WindowButtons.icons(features)) ~= nil
        end, signs)
end

-- The buttons More… has a row for now, in the list's order with "" where a
-- group begins: not on the row, not the gear's, and with something to show for
-- this answer (Show Reasoning only where there is reasoning)
local function menuIds(window)
    local state = window._row_buttons
    local out, new_group = {}, false
    for _idx, id in ipairs(WindowButtons.LISTS[state.name].ids) do
        local def = state.defs[id]
        if id == "" then
            new_group = true
        elseif def and id ~= WindowButtons.MORE and not state.on_row[id] and not WindowButtons.IN_GEAR[id]
                and not (def.menu_when and not def.menu_when()) then
            if new_group and #out > 0 then out[#out + 1] = "" end
            new_group = false
            out[#out + 1] = id
        end
    end
    return out
end

--- A window's rows for its ButtonTable: the reader's picks of the buttons it
--- has, with More… for the rest. What is where is kept on the window
--- (`_row_buttons`) for More…, for a menu that hangs from a button
--- (WindowButtons.anchor) and for the next build.
-- @param window table the window (its `width`, `button_padding`, `_plugin`, `configuration`)
-- @param name string a key of LISTS
-- @param defs table every button the window has now (ButtonTable entries with an `id`)
-- @return table rows of ButtonTable entries
function WindowButtons.rows(window, name, defs)
    local by_id, labels = {}, {}
    for _idx, def in ipairs(defs) do
        if def.id then by_id[def.id] = def end
    end
    by_id[WindowButtons.MORE] = {
        text = _("More…"),
        id = WindowButtons.MORE,
        -- (greyed when all it could hold has nothing to show for this answer)
        enabled_func = function() return #menuIds(window) > 0 end,
        callback = function() WindowButtons.showMore(window) end,
        -- a long press: the list itself, as a button's long press is its setting
        hold_callback = function() WindowButtons.arrange(window) end,
    }
    local features = settingsOf(window)
    local icons, drawn = WindowButtons.icons(features), {}
    for id, def in pairs(by_id) do
        drawn[id] = WindowButtons.drawn(def, icons)
        labels[id] = { koa_words = labelsOf(drawn[id]), koa_sign = drawn[id].koa_sign }
    end
    local width = window.width - 2 * window.button_padding
    seen[name] = { width = width, labels = labels }
    local ids, on_row = laidOut(name, features, labels, width)
    local rows = {}
    for r, row_ids in ipairs(ids) do
        rows[r] = {}
        for i, id in ipairs(row_ids) do rows[r][i] = drawn[id] end
    end
    window._row_buttons = { name = name, defs = by_id, on_row = on_row, icons = icons }
    return WindowButtons.dress(rows, width, icons)
end

--- Which buttons a window of this kind shows on its row with these settings:
--- measured with the width and the labels of the last such window built.
--- nil until one was built since the app started: nothing is estimated.
-- @param name string a key of LISTS
-- @param features table|nil the reader's settings
-- @return table|nil { [id] = true } the buttons on that window's row
-- @return table|nil { [id] = true } the buttons that window has (a kind of
--   saved result lacks some: a recap has no Edit, a notebook no Regenerate)
function WindowButtons.onRow(name, features)
    local last = seen[name]
    if not last then return nil end
    local _rows, on_row = laidOut(name, features, last.labels, last.width)
    local has = {}
    for id in pairs(last.labels) do has[id] = true end
    return on_row, has
end

--- Where a menu opened by one of a window's buttons hangs: from that button
--- when it is on the row, from More… when it is a row of More…, from the gear
--- when it is a row of the gear's. For a ButtonDialog's `anchor`; nil for a
--- window with no button table (the menu then stands in the middle).
-- @param window table
-- @param id string the button's id (several: the first one found)
function WindowButtons.anchor(window, ...)
    if not window.button_table then return nil end
    local ids = { ... }
    return function()
        local bt = window.button_table
        for _idx, id in ipairs(ids) do
            local button = bt and bt:getButtonById(id)
            if button then return button.dimen, true end
        end
        local more = bt and not WindowButtons.IN_GEAR[ids[1]] and bt:getButtonById(WindowButtons.MORE)
        if more then return more.dimen, true end
        return WindowButtons.gearAnchor(window)()
    end
end

-- One of a window's buttons as a row of a menu: it closes the menu first,
-- then does what the button does; a long press on it is the button's
local function menuRow(window, id, def, close)
    local enabled = def.enabled
    if def.enabled_func then enabled = def.enabled_func() and true or false end
    return {
        text = WindowButtons.withIcon(id, WindowButtons.menuText(def, window), window._row_buttons.icons),
        enabled = enabled,
        callback = function()
            close()
            def.callback()
        end,
        -- (not the bottom row's "hold to close everything": that belongs to
        -- a button's place, and a row of a menu has none)
        hold_callback = def.hold_callback and def.hold_callback ~= window.default_hold_callback
            and function()
                close()
                def.hold_callback()
            end or nil,
    }
end

--- The gear's rows for a window whose row is the reader's: how it shows its
--- text (IN_GEAR, whether or not the row has them too), and the list of its
--- buttons.
-- @param window table a window whose rows WindowButtons.rows built
-- @param close function closes the gear's menu
-- @return table rows of ButtonDialog entries: how the text shows
-- @return table|nil the row that opens the list, under the list's own name; nil
--   in a window that knows no settings
function WindowButtons.gearRows(window, close)
    local state = window._row_buttons
    if not state then return {} end
    local rows = {}
    for _idx, id in ipairs(GEAR) do
        if state.defs[id] then rows[#rows + 1] = { menuRow(window, id, state.defs[id], close) } end
    end
    if not (window._plugin and window._plugin.settings) then return rows end
    return rows, { {
        text = T(_("%1…"), WindowButtons.listName(state.name)),
        callback = function()
            close()
            WindowButtons.arrange(window)
        end,
    } }
end

--- Where a menu opened from a window's gear hangs, for a ButtonDialog's
--- `anchor`
-- @param window table
function WindowButtons.gearAnchor(window)
    return function()
        local gear = window._titlebar and window._titlebar.left_button
        if gear and gear.image then return gear.image.dimen, true end
    end
end

--- More…: what a reader does with the answer and has no button on the row
--- for, in the list's groups. A button with nothing to show for this answer
--- (Show Reasoning with no reasoning) has no row.
-- @param window table a window whose rows WindowButtons.rows built
-- @return table|nil the menu
function WindowButtons.showMore(window)
    local state = window._row_buttons
    if not state then return nil end
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local menu
    local function forget()
        if window._more_menu == menu then window._more_menu = nil end
    end
    local function close()
        UIManager:close(menu)
        forget()
    end
    local rows = {}
    for i, id in ipairs(menuIds(window)) do
        rows[i] = {}
        if id ~= "" then
            rows[i][1] = menuRow(window, id, state.defs[id], close)
            rows[i][1].align = "left"
        end
    end
    if #rows == 0 then return nil end
    menu = ButtonDialog:new{
        buttons = rows,
        shrink_unneeded_width = true,
        anchor = WindowButtons.anchor(window),
        tap_close_callback = forget,
    }
    -- (kept on the window while it is open: a window that is built again
    -- closes it, since its rows act on the window they were made for)
    window._more_menu = menu
    UIManager:show(menu)
    return menu
end

--- Closes a window's More… menu when it is open: for a window that is about
--- to be built again (a turned screen, Window Size).
-- @param window table
function WindowButtons.closeMore(window)
    local menu = window._more_menu
    if not menu then return end
    window._more_menu = nil
    require("ui/uimanager"):close(menu)
end

--- The list that picks this window's row (the list managers' screen). The
--- window is built again when the list closed changed: one that cannot be
--- (it has no way to build itself again) shows the change the next time.
-- @param window table
function WindowButtons.arrange(window)
    local state = window._row_buttons
    local plugin = window._plugin
    if not (state and plugin and plugin.settings) then return end
    local function now()
        local features = plugin.settings:readSetting("features") or {}
        return table.concat(WindowButtons.picked(state.name, features), ",")
            .. "|" .. WindowButtons.rowCount(features, state.name) .. "|" .. tostring(WindowButtons.icons(features))
            .. "|" .. tostring(features[WindowButtons.LISTS[state.name].switch])
    end
    local before = now()
    require("koassistant.ui.prompts_manager"):new(plugin):showWindowButtonsManager(state.name, function()
        if now() == before then return end
        local UIManager = require("ui/uimanager")
        if not UIManager:isWidgetShown(window) then return end
        -- (our own windows under this one with it: Button Rows and Button
        -- Icons are theirs too)
        if not (window._rebuildWithThoseBelow and window:_rebuildWithThoseBelow()) then
            UIManager:show(require("ui/widget/notification"):new{
                text = _("The buttons change from the next window."),
                timeout = 2,
            })
        end
    end)
end

--- The buttons of a window with a text box. KOReader keeps the on-screen
--- keyboard over every plain window, so a menu or a picker opened while it is
--- up would lie under it. Here the keyboard goes away first: at every long
--- press, and at a tap on a button that opens a menu (`opens_menu` on its
--- entry). A tap that opens nothing leaves the keyboard alone. Called once on
--- the rows a window is about to be built with.
-- @param rows table the rows of button entries (changed in place)
-- @param window function returns the window (its buttons are made before it)
-- @return table rows
function WindowButtons.overKeyboard(rows, window)
    local function keyboardFirst(open)
        return function(...)
            window():onCloseKeyboard()
            return open(...)
        end
    end
    for _idx, row in ipairs(rows) do
        for _idx2, button in ipairs(row) do
            if button.hold_callback then button.hold_callback = keyboardFirst(button.hold_callback) end
            if button.opens_menu then button.callback = keyboardFirst(button.callback) end
        end
    end
    return rows
end

--- A shown button's words after what it says changed, in any window. KOReader
--- fits a label when it builds a button: a longer one put into a button that is
--- there is cut at its end, and a button whose label it had made smaller is not
--- drawn. So the button is built again, and its window draws it.
-- @param holder table|nil what has the button (a ButtonDialog, a ButtonTable)
-- @param id string the button's id
-- @param text string its words now
-- @return boolean whether they changed
function WindowButtons.relabel(holder, id, text)
    local button = holder and holder:getButtonById(id)
    if not button or button.text == text then return false end
    -- (the place of a key device's cursor is the old frame's)
    local focused = button.frame and button.frame.invert
    button.did_truncation_tweaks = true  -- (what makes setText build it again)
    button:setText(text, button.width)
    if focused then button.frame.invert = focused end
    if button.show_parent then
        require("ui/uimanager"):setDirty(button.show_parent, function()
            local place = button[1] and button[1].dimen
            if place then return "ui", place end
        end)
    end
    return true
end

return WindowButtons
