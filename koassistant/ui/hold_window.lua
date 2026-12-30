--[[--
The window of a long press on a button (B501, B1077): one shape for all of
them. A panel's tile (koassistant/ui/panel_tiles.lua), an action wherever its
button stands (koassistant/ui/action_hold.lua), a button of the input window's
and the Reply box's toolbar (BookSettings.showChatDefault, ActionHold.showSend,
showAttach) and a Settings screen's short panel (koassistant/ui/quick_panel.lua)
are drawn by it, and the window that a tap on some of those tiles opens.

From top to bottom:

    the button's name, in bold
    one sentence: what it does
    [For this book | Global], where a book can have a value of its own
    what can be changed there, a setting to a row; for an action, what runs it
    once another way, under a line that says so
    ============================================  (a double line)
    an action's own settings
    [Move | Remove from Panel], or Menu, Window, Toolbar
    [Gesture… | All Settings… | Close], for an action [Gesture… | Edit… | Close]

Where a gesture can do what a tap on it does, the gestures it has stand under
the sentence.

A part nobody gave is not there. It stands in the middle of the screen, over
whatever it was opened from. After a change it is drawn again where it stands,
with the values as they are by then; `on_close` runs once, when the reader
closes it (Close, a tap outside, Back).

@module koassistant.ui.hold_window
]]

local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local HoldWindow = {}

-- The sentence under the name, `width` wide
local function sentence(words, width)
    local text = require("ui/widget/textboxwidget"):new{
        text = words,
        face = require("ui/font"):getFace("x_smallinfofont"),
        width = width,
        alignment = "left",
    }
    text.not_focusable = true
    return text
end

--- Show it.
-- @param spec table
--   plugin    the plugin's instance
--   name      string: the button's own name
--   about     string|nil: one sentence, what it does (a line break in it begins
--             a second line, for what holds now), or function() -> that, asked
--             first at every drawing
--   layered   { spec, opts }|nil: a setting a book can have its own value of
--             (BookSettings.showLayeredPicker's spec and its opts): its tabs
--             and its values, the first rows
--   rows      function(win)|nil -> a list of button rows, built anew at every
--             drawing; an empty one ({}) is a double line
--   heading   function|nil -> what those rows are ("Run once:"), or nil: the last
--             line over them, asked once they are built
--   own       function(win)|nil -> likewise, under the double line: the settings
--             of the one thing the button runs
--   place     function(win)|nil -> a row of buttons right above the foot: about
--             where the button itself stands, or where else to go from here
--   gesture   table|nil: its target (koassistant/ui/gesture_targets.lua), where
--             a gesture can do what a tap on it does: the foot's Gesture…
--   settings  string|nil: the id of its page in the Settings menu, which the
--             foot's All Settings… opens
--   page      function|nil: what All Settings… opens where its page is no page
--             of that menu
--   edit      function(changed)|nil: an action's page, which the foot's Edit…
--             opens in the place of All Settings…
--   leave     function|nil: closes what stands under the window, before
--             something else opens in the place of both
--   back      function|nil: shows that again, once the settings are closed
--   on_close  function(changed)|nil: changed = something was set, or may have been
--   closes    string|nil: the foot's last button, where closing leads back to the window
--             this one was opened from ("Back"; nil = Close)
-- What a row has of the window (`win`):
--   redraw()     after a change, and at the end of what a row had opened: the
--                window again, with the values as they are now (once: a row's own
--                code may ask for it, and so may the tap that ran it)
--   close()      off the screen, for what opens in its place and ends with redraw
--   leave(run)   closed for good, with what stands under it, then run(changed)
--                (on_close is not told: what runs shows that place again)
-- @return table KOReader's dialog; its `text` holds the words under the name
function HoldWindow.show(spec)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog, offset, target
    local alive, changed, drawing = true, false, 0
    local draw

    local function hide()
        if not dialog then return end
        -- (a reader can move the window: it stays where they put it)
        offset = dialog.movable and dialog.movable:getMovedOffset()
        UIManager:close(dialog)
        dialog = nil
    end
    local function over()
        alive = false
        if spec.on_close then spec.on_close(changed) end
    end

    local function leave(run)
        alive = false
        hide()
        if spec.leave then spec.leave() end
        run(changed)
    end

    local function build()
        drawing = drawing + 1
        local this = drawing
        local win = { close = hide, leave = leave, redraw = function()
            if not alive or this ~= drawing then return end
            changed = true
            draw()
        end }
        local rows, words = {}, spec.about
        if type(words) == "function" then words = words() end
        if spec.layered then
            local layered, ctx = require("koassistant.books.book_settings").layeredRows(
                spec.layered.spec, spec.layered.opts, {
                    target = target,
                    setTarget = function(tab)
                        target = tab
                        draw()
                    end,
                    close = hide, on_close = win.redraw, done = win.redraw,
                    beside = true,
                })
            rows = layered
            -- (it stays on the tab it came up on, also where a pick there leaves the book
            -- nothing of its own)
            target = ctx.is_book_target and "book" or "global"
            local note = spec.layered.spec.note and spec.layered.spec.note(ctx)
            if note then words = words and words .. "\n" .. note or note end
        end
        for _idx, row in ipairs(spec.rows and spec.rows(win) or {}) do rows[#rows + 1] = row end
        if #rows > 0 then rows[#rows + 1] = {} end
        for _idx, row in ipairs(spec.own and spec.own(win) or {}) do rows[#rows + 1] = row end
        if spec.place then rows[#rows + 1] = spec.place(win) end
        local foot = {}
        if spec.gesture then
            local GestureTargets = require("koassistant.ui.gesture_targets")
            local has = GestureTargets.words(spec.plugin, spec.gesture)
            if has then words = (words and words .. "\n" or "") .. T(_("Gesture: %1"), has) end
            foot[1] = { text = _("Gesture…"), callback = function()
                hide()
                GestureTargets.show(spec.plugin, spec.gesture, win.redraw)
            end }
        end
        local page = spec.edit or spec.page or spec.settings
            and function() spec.plugin:onKOAssistantSettings(spec.settings, spec.back) end
        if page then
            foot[#foot + 1] = { text = spec.edit and _("Edit…") or _("All Settings…"),
                callback = function() leave(page) end }
        end
        foot[#foot + 1] = { text = spec.closes or _("Close"), id = "close", callback = function()
            hide()
            over()
        end }
        rows[#rows + 1] = foot
        local heading = spec.heading and spec.heading()
        if heading then words = (words and words .. "\n" or "") .. heading end
        -- As light as a panel's tiles (a tab says itself which one is open)
        for _idx, row in ipairs(rows) do
            for _j, button in ipairs(row) do
                if button.font_bold == nil then button.font_bold = false end
            end
        end

        -- (a KOReader before June 2025 takes no text between title and buttons)
        local apart = words and type(ButtonDialog.getAddedWidgetAvailableWidth) == "function"
        local built = ButtonDialog:new{
            title = words and not apart and spec.name .. "\n" .. words or spec.name,
            text = words,
            use_info_style = false,
            title_face = require("ui/font"):getFace(words and not apart and "x_smallinfofont" or "smalltfont"),
            buttons = rows,
            tap_close_callback = over,
        }
        if apart then built:addWidget(sentence(words, built:getAddedWidgetAvailableWidth())) end
        require("koassistant.ui.tabs").dress(built)
        return built
    end

    draw = function()
        -- What a row's own code had put over the window (a notice, a spinner
        -- about to close) stays on top of the new one
        local Viewer = dialog and require("koassistant.ui.chatgptviewer")
        local above = Viewer and Viewer._windowsAbove(dialog)
        hide()
        dialog = build()
        if offset and dialog.movable then dialog.movable:setMovedOffset(offset) end
        UIManager:show(dialog)
        if above then Viewer._settleBelow(above) end
    end
    draw()
    return dialog
end

return HoldWindow
