--[[--
A window's own row of buttons (B744): which of a window's buttons stand on its
row, in the reader's order, and which are rows of its More… menu.

A window hands over every button it has, each a ButtonTable entry with an
`id`. The reader's picks go on the row, as many as fit at a readable size; the
rest are rows of More…, which hangs from its own button. One list per kind of
window (LISTS), ticked and ordered on the list managers' screen
(prompts_manager.lua, showWindowButtonsManager).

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

--- One list per kind of window.
---   key          the setting that holds the reader's row (features.<key>:
---                a list of ids; anything else = as shipped)
---   ids          every button such a window can have, in the order More…
---                shows the ones that are not on the row; "" starts a new
---                group there (a double line)
---   shipped      the row as shipped, and `shipped_two` with Button Rows: Two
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
        shipped = { "ask_another_question", "copy_chat", "save_to_note", "save_to_notebook", "more", "close" },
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
        shipped = { "launch_chat", "copy_cache", "regenerate_cache", "edit_notebook", "open_reader", "more", "close" },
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
        shipped = { "expand_view", "copy_chat", "save_to_note", "toggle_quote", "more", "close" },
        shipped_two = {
            "expand_view", "copy_chat", "save_to_note", "toggle_quote", "change_language", "toggle_markdown",
            "more", "close",
        },
    },
}

--- A list's name, as its manager's title and its Settings row say it
-- @param name string a key of LISTS
-- @return string
function WindowButtons.listName(name)
    if name == "chat" then return _("Chat Window Buttons") end
    if name == "result" then return _("Artifact Window Buttons") end
    if name == "translate" then return _("Translate Window Buttons") end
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
-- @return number 1 or 2
function WindowButtons.rowCount(features)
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
    local shipped = WindowButtons.rowCount(features) == 2 and list.shipped_two or list.shipped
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
--- the row's end, More… and Close staying where they are.
-- @param picked table the reader's ids in order (WindowButtons.picked)
-- @param has table { [id] = true } the buttons this window has
-- @param rows number how many rows the buttons may take
-- @param fits function(ids) -> whether one row holds these buttons with every label readable
-- @return table the rows, each a list of ids
-- @return table { [id] = true } the ids on a row
function WindowButtons.layout(picked, has, rows, fits)
    local rest = {}
    for _idx, id in ipairs(picked) do
        if id == WindowButtons.MORE or has[id] then rest[#rest + 1] = id end
    end
    if not holds(rest, WindowButtons.MORE) then rest[#rest + 1] = WindowButtons.MORE end
    rows = math.max(1, rows or 1)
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
                        drop = i
                        break
                    end
                end
                -- (only More… and Close left and still too wide: Close goes,
                -- the X in the corner closes)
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
    if id == "toggle_markdown" then return "MD ON / TXT ON", _("Markdown or plain text") end
    if id == "toggle_highlight" then return _("Hide Quote"), _("the selected words") end
    if id == "top" then return "\u{21F1}", _("first page") end
    if id == "bottom" then return "\u{21F2}", _("last page") end
    if id == "launch_chat" then return _("→ Chat"), _("ask about this result") end
    if id == "expand_view" then return _("→ Chat") .. " / " .. _("With AI"), _("With AI after Google Translate") end
    if id == "toggle_quote" then return _("Show Original"), _("the words you translated") end
    if id == "change_language" then return _("Language"), _("translate into another one") end
    if id == "regenerate_cache" then return _("Regenerate"), _("or Update: make it again") end
    if id == "edit_notebook" then return _("Edit"), _("a notebook") end
    if id == "open_reader" then return _("Open in Reader"), _("a notebook") end
    if id == "artifacts" then return _("Artifacts"), _("this book's other results") end
    if id == "group_hub" then return "\u{2192} " .. _("Group"), _("the group's other books") end
    if id == "open_book" then return _("Open Doc"), _("open the book") end
    if id == "delete_cache" then return _("Delete"), "" end
    if id == "info_cache" then return _("Info"), _("model, date, what it was made from") end
    return tostring(id), ""
end

-- A button's words as a row of More…, where they are not the button's own:
-- a row has room for words where the button has a mark
local MENU_WORDS = {
    pin_star = function() return _("Pin") .. " / \u{2605}" end,
    tag_chat = function() return "# " .. _("Tags") end,
    toggle_markdown = function(window)
        return T(_("View: %1"), window.render_markdown and _("Markdown") or _("Plain Text"))
    end,
    top = function() return "\u{21F1} " .. _("First page") end,
    bottom = function() return "\u{21F2} " .. _("Last page") end,
    show_picture = function() return _("Show Picture") end,
    show_reasoning = function() return _("Show Reasoning") end,
    show_sources = function() return _("Show Sources") end,
    info_cache = function() return _("About this result…") end,
}

-- A button's label as its row shows it
local function labelOf(def)
    if def.text_func then return def.text_func() or "" end
    return def.text or ""
end

--- A button's words as a row of More…
function WindowButtons.menuText(def, window)
    local words = MENU_WORDS[def.id]
    if words then return words(window) end
    return labelOf(def)
end

-- The share of a label's full size below which a row holds too many buttons.
-- KOReader draws a label that is too wide for its button smaller, and on two
-- lines once it is small enough for two and can break between words: a row
-- of six on an e-reader's screen shows both ("Save to Note" on two lines,
-- "Notebook" a little smaller), a row of seven draws "Notebook" at three
-- quarters, a row of nine at half.
WindowButtons.MIN_LABEL = 0.8

-- What a row of these labels at this width answered (a chat window is built
-- again at every reply)
local fit_memo, fit_memo_size = {}, 0

--- Whether one row of a ButtonTable `width` wide holds these buttons with
--- every label readable: measured on the buttons KOReader builds, never
--- estimated. No label may be drawn below MIN_LABEL of its full size. One
--- that KOReader broke over two lines is at the size it gives two lines (a
--- little smaller on some screens) and counts as readable there; below that
--- size a word of it had no room on a line, and a label cut off on its
--- second line does not read at all.
-- @param defs table the buttons (ButtonTable entries)
-- @param width number the table's width
-- @return boolean
function WindowButtons.fits(defs, width)
    if #defs <= 1 then return true end
    local key = { tostring(width) }
    for i, def in ipairs(defs) do key[i + 1] = labelOf(def) end
    key = table.concat(key, "\n")
    if fit_memo[key] ~= nil then return fit_memo[key] end
    local Button = require("ui/widget/button")
    local Size = require("ui/size")
    -- (ButtonTable's own arithmetic and the paddings it gives a centred button)
    local each = math.floor((width - Size.line.medium * (#defs - 1)) / #defs)
    local ok = true
    for _idx, def in ipairs(defs) do
        local button = Button:new{
            text = labelOf(def),
            width = each,
            bordersize = 0,
            margin = 0,
            padding = Size.padding.buttontable,
            padding_h = Size.padding.button,
            text_font_bold = false,
        }
        local label = button.label_widget
        local size = button.did_truncation_tweaks and label and label.face and tonumber(label.face.orig_size)
        if size then
            local least = WindowButtons.MIN_LABEL * button.text_font_size
            -- (KOReader's two-line form: a text box, whatever number of lines it came to)
            if label.height_overflow_show_ellipsis then
                if label.line_with_ellipsis then ok = false end
                -- the size KOReader first tries two lines at: what fits twice
                -- in the height it gave the label
                local room = button.label_container and button.label_container.dimen
                local two = room and room.h
                    and require("ui/widget/textboxwidget"):getFontSizeToFitHeight(room.h, 2, 0)
                if two and two < least then least = two end
            end
            if size < least then ok = false end
        end
        if button.free then button:free() end
        if not ok then break end
    end
    if fit_memo_size > 300 then fit_memo, fit_memo_size = {}, 0 end
    fit_memo[key] = ok
    fit_memo_size = fit_memo_size + 1
    return ok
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
-- labels and its row's width
local function laidOut(name, features, labels, width)
    local has = {}
    for id in pairs(labels) do has[id] = true end
    return WindowButtons.layout(WindowButtons.picked(name, features), has,
        WindowButtons.rowCount(features), function(row_ids)
            local row_defs = {}
            for i, id in ipairs(row_ids) do row_defs[i] = { text = labels[id] } end
            return WindowButtons.fits(row_defs, width)
        end)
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
        callback = function() WindowButtons.showMore(window) end,
        -- a long press: the list itself, as a button's long press is its setting
        hold_callback = function() WindowButtons.arrange(window) end,
    }
    for id, def in pairs(by_id) do labels[id] = labelOf(def) end
    local width = window.width - 2 * window.button_padding
    seen[name] = { width = width, labels = labels }
    local ids, on_row = laidOut(name, settingsOf(window), labels, width)
    local rows = {}
    for r, row_ids in ipairs(ids) do
        rows[r] = {}
        for i, id in ipairs(row_ids) do rows[r][i] = by_id[id] end
    end
    window._row_buttons = { name = name, defs = by_id, on_row = on_row }
    return rows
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
--- when it is on the row, from More… when it is a row of More…. For a
--- ButtonDialog's `anchor`; nil for a window with no button table (the menu
--- then stands in the middle).
-- @param window table
-- @param id string the button's id (several: the first one found)
function WindowButtons.anchor(window, ...)
    if not window.button_table then return nil end
    local ids = { ... }
    ids[#ids + 1] = WindowButtons.MORE
    return function()
        local bt = window.button_table
        for _idx, id in ipairs(ids) do
            local button = bt and bt:getButtonById(id)
            if button then return button.dimen, true end
        end
    end
end

--- More…: the window's buttons that are not on its row, in the list's
--- groups, then, under a double line, the list itself. A row closes the menu
--- first, then does what its button does; a long press on it is its
--- button's. A button with nothing to show for this answer (Show Reasoning
--- with no reasoning) has no row.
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
    local rows, new_group = {}, false
    for _idx, id in ipairs(WindowButtons.LISTS[state.name].ids) do
        local def = state.defs[id]
        if id == "" then
            new_group = true
        elseif def and id ~= WindowButtons.MORE and not state.on_row[id]
                and not (def.menu_when and not def.menu_when()) then
            if new_group and #rows > 0 then rows[#rows + 1] = {} end
            new_group = false
            local enabled = def.enabled
            if def.enabled_func then enabled = def.enabled_func() and true or false end
            rows[#rows + 1] = { {
                text = WindowButtons.menuText(def, window),
                align = "left",
                enabled = enabled,
                callback = function()
                    close()
                    def.callback()
                end,
                -- (not the bottom row's "hold to close everything": that
                -- belongs to a button's place, and a row of a menu has none)
                hold_callback = def.hold_callback and def.hold_callback ~= window.default_hold_callback
                    and function()
                        close()
                        def.hold_callback()
                    end or nil,
            } }
        end
    end
    if window._plugin and window._plugin.settings then
        if #rows > 0 then rows[#rows + 1] = {} end
        rows[#rows + 1] = { {
            text = _("Buttons in this window…"),
            align = "left",
            callback = function()
                close()
                WindowButtons.arrange(window)
            end,
        } }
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
            .. "|" .. WindowButtons.rowCount(features)
    end
    local before = now()
    require("koassistant.ui.prompts_manager"):new(plugin):showWindowButtonsManager(state.name, function()
        if now() == before then return end
        local UIManager = require("ui/uimanager")
        if not UIManager:isWidgetShown(window) then return end
        -- (our own windows under this one with it: Button Rows is theirs too)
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
