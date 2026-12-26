--[[--
The panels: Quick Settings and Quick Actions, one kind of thing drawn one
way. A panel is a list of tiles (koassistant/ui/panel_tiles.lua has every
tile) two to a row, under a title bar whose gear arranges it.

`Panels.show(plugin, id, on_close)` is the one way to a panel. The plugin's
own functions of the old names (onKOAssistantAISettings,
onKOAssistantQuickActions) are doors to it.

A tap that turns something over draws the panel again with the value as it
is by then; a tap that opens something closes the panel first, and a picker
shows it again when it is closed (`ctx.reopen`). A long press opens the tile's
own window over the panel (PanelTiles.hold), which is drawn again once
something was changed there. `on_close` runs when the reader closes the panel
(X, a tap outside, Back), and never when a tile opened something in its place.

@module koassistant.ui.panels
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FocusManager = require("ui/widget/focusmanager")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local MovableContainer = require("ui/widget/container/movablecontainer")
local PanelTiles = require("koassistant.ui.panel_tiles")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local util = require("util")
local _ = require("koassistant.core.gettext")
local Screen = Device.screen

local Panels = {}

-- ── The window ──────────────────────────────────────────────────────────────

-- KOReader's button popup with a title bar (a gear and an X). `close_callback`
-- runs when the reader closes it (X, a tap outside, Back).
local PanelWindow = FocusManager:extend{}
Panels.Window = PanelWindow

function PanelWindow:init()
    if not self.width then
        self.width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    end

    if Device:hasKeys() then
        local back_group = util.tableDeepCopy(Device.input.group.Back)
        if Device:hasFewKeys() then
            table.insert(back_group, "Left")
        else
            table.insert(back_group, "Menu")
        end
        self.key_events.Close = { { back_group } }
    end
    if Device:isTouchDevice() then
        self.ges_events.TapClose = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() },
            }
        }
    end

    local content_width = self.width - 2 * Size.border.window - 2 * Size.padding.button
    self.buttontable = ButtonTable:new{
        buttons = self.buttons,
        width = content_width,
        show_parent = self,
    }
    local buttontable_width = self.buttontable:getSize().w

    self.title_bar = TitleBar:new{
        width = buttontable_width,
        title = self.title or "",
        title_face = Font:getFace("infofont"),
        left_icon = self.left_icon or "appbar.settings",
        left_icon_tap_callback = self.left_icon_tap_callback or function() end,
        close_callback = function() self:onClose() end,
        with_bottom_line = true,
        bottom_line_color = Blitbuffer.COLOR_GRAY,
        show_parent = self,
    }
    local titlebar = self.title_bar

    local max_height = Screen:getHeight() - 2 * Size.padding.buttontable
                       - 2 * Size.margin.default - titlebar:getSize().h
    local content
    if self.buttontable:getSize().h > max_height then
        local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
        local VerticalSpan = require("ui/widget/verticalspan")
        self.buttontable:setupGridScrollBehaviour()
        local step_scroll_grid = self.buttontable:getStepScrollGrid()
        local row_height = step_scroll_grid[1].bottom + 1 - step_scroll_grid[1].top
        max_height = row_height * math.floor(max_height / row_height)
        self.cropping_widget = ScrollableContainer:new{
            dimen = Geom:new{
                w = buttontable_width + ScrollableContainer:getScrollbarWidth(),
                h = max_height,
            },
            show_parent = self,
            step_scroll_grid = step_scroll_grid,
            self.buttontable,
        }
        content = VerticalGroup:new{
            VerticalSpan:new{ width = Size.padding.buttontable },
            self.cropping_widget,
            VerticalSpan:new{ width = Size.padding.buttontable },
        }
    else
        content = self.buttontable
    end

    self.movable = MovableContainer:new{
        FrameContainer:new{
            background = Blitbuffer.COLOR_WHITE,
            bordersize = Size.border.window,
            radius = Size.radius.window,
            padding = Size.padding.button,
            padding_top = 0,
            padding_bottom = 0,
            VerticalGroup:new{
                titlebar,
                content,
            },
        }
    }

    self.layout = self.buttontable.layout
    self.buttontable.layout = nil

    self[1] = CenterContainer:new{
        dimen = Screen:getSize(),
        self.movable,
    }
end

function PanelWindow:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.movable.dimen
    end)
end

function PanelWindow:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "flashui", self.movable.dimen
    end)
end

function PanelWindow:onClose()
    if self.close_callback then
        self.close_callback()
    end
    UIManager:close(self)
    return true
end

function PanelWindow:onTapClose(_arg, ges)
    if ges.pos:notIntersectWith(self.movable.dimen) then
        self:onClose()
    end
    return true
end

function PanelWindow:paintTo(...)
    FocusManager.paintTo(self, ...)
    self.dimen = self.movable.dimen
end

-- ── The two panels ──────────────────────────────────────────────────────────

-- What one list calls by another panel's name: "Chat History" is every book's
-- chats in Quick Settings and the open book's in Quick Actions
local ACTIONS_NAMES = { chat_history = "book_chats" }

local PANELS = {
    quick_settings = {
        title = _("Quick Settings"),
        align = "qs_left_align",
        isLeft = function(features) return features.qs_left_align ~= false end,
        -- the reader's order, without the tiles they took off
        tiles = function(plugin, features)
            local ids = {}
            for _idx, id in ipairs(plugin.action_service:getQsItemsOrder()) do
                local shown = features["qs_show_" .. id]
                if shown == nil or shown then ids[#ids + 1] = id end
            end
            return ids
        end,
        gear = function(plugin, reopen)
            local PromptsManager = require("koassistant.ui.prompts_manager")
            return { { text = _("Sort Items"), leaves = true, callback = function()
                PromptsManager:new(plugin):showQsItemsManager(nil, reopen)
            end } }
        end,
        help = "settings",
    },
    quick_actions = {
        title = _("Quick Actions"),
        needs_book = _("Quick Actions is only available while reading a book."),
        align = "qa_left_align",
        isLeft = function(features) return features.qa_left_align == true end,
        -- the actions in the reader's order, then the other tiles in theirs
        tiles = function(plugin, features)
            local ids = {}
            for _idx, id in ipairs(plugin.action_service:getQuickActions()) do
                ids[#ids + 1] = PanelTiles.actionId(id)
            end
            for _idx, id in ipairs(plugin.action_service:getQaUtilitiesOrder()) do
                local shown = features["qa_show_" .. id]
                if shown == nil or shown then ids[#ids + 1] = ACTIONS_NAMES[id] or id end
            end
            return ids
        end,
        gear = function(plugin, reopen)
            local PromptsManager = require("koassistant.ui.prompts_manager")
            return {
                { text = _("Panel Actions"), leaves = true, callback = function()
                    PromptsManager:new(plugin):showQuickActionsManager(reopen)
                end },
                { text = _("Panel Utilities"), leaves = true, callback = function()
                    PromptsManager:new(plugin):showQaUtilitiesManager(nil, reopen)
                end },
            }
        end,
        help = "actions",
    },
}

--- The ids of a panel's tiles, in its order, whether they show now or not.
function Panels.tiles(plugin, id)
    return PANELS[id].tiles(plugin, plugin.settings:readSetting("features") or {})
end

-- ── Showing one ─────────────────────────────────────────────────────────────

-- The tiles that show, two to a row; a last one that is alone stands in the
-- middle of a panel whose words are at the left
local function buttonRows(tiles, ctx, left)
    local rows, row = {}, {}
    for _idx, tile in ipairs(tiles) do
        local this = tile
        row[#row + 1] = {
            text = PanelTiles.words(this, ctx),
            align = left and "left" or nil,
            font_bold = false,
            allow_hold_when_disabled = true,
            callback = function() this.tap(ctx) end,
            hold_callback = function() PanelTiles.hold(this, ctx) end,
        }
        if #row == 2 then
            rows[#rows + 1] = row
            row = {}
        end
    end
    if #row == 1 then
        if left then row[1].align = "center" end
        rows[#rows + 1] = row
    end
    return rows
end

-- The gear's menu, hanging from the gear
local function showGear(plugin, panel, ctx)
    local ButtonDialog = require("ui/widget/buttondialog")
    local menu
    local function closeMenu() UIManager:close(menu) end
    local rows = {}
    for _idx, entry in ipairs(panel.gear(plugin, ctx.reopen)) do
        rows[#rows + 1] = {{ text = entry.text, callback = function()
            closeMenu()
            -- (a page over the whole screen: the panel would lie under it)
            if entry.leaves then ctx.close() end
            entry.callback()
        end }}
    end
    local left = panel.isLeft(ctx.features)
    rows[#rows + 1] = {{ text = left and _("Align Buttons ✓") or _("Align Buttons"), callback = function()
        closeMenu()
        local f = plugin.settings:readSetting("features") or {}
        f[panel.align] = not left
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        plugin:updateConfigFromSettings()
        ctx.redraw()
    end }}
    rows[#rows + 1] = require("koassistant.ui.quick_panel").helpRow(panel.help, closeMenu)
    menu = ButtonDialog:new{
        shrink_unneeded_width = true,
        anchor = function()
            return ctx.dialog().title_bar.left_button.image.dimen, true
        end,
        buttons = rows,
    }
    UIManager:show(menu)
end

--- Show a panel.
-- @param plugin the plugin's instance
-- @param id string "quick_settings" | "quick_actions"
-- @param on_close function|nil runs when the reader closes the panel
-- @return true
function Panels.show(plugin, id, on_close)
    local panel = PANELS[id]
    local open_book = plugin.ui and plugin.ui.document and plugin.ui or nil
    if panel.needs_book and not open_book then
        UIManager:show(require("ui/widget/infomessage"):new{
            icon = "notice-warning",
            text = panel.needs_book,
        })
        return true
    end
    plugin:ensureInitialized()
    local features = plugin.settings:readSetting("features") or {}

    local dialog
    local left_by_a_tile = false
    local ctx = {
        plugin = plugin, features = features, ui = open_book,
        emoji = features.enable_emoji_panel_icons == true,
        dialog = function() return dialog end,
    }
    function ctx.close()
        left_by_a_tile = true
        UIManager:close(dialog)
    end
    function ctx.reopen() Panels.show(plugin, id, on_close) end
    function ctx.redraw()
        ctx.close()
        ctx.reopen()
    end

    local tiles = {}
    for _idx, tile_id in ipairs(Panels.tiles(plugin, id)) do
        local tile = PanelTiles.get(plugin, tile_id)
        if tile and PanelTiles.isShown(tile, ctx) then tiles[#tiles + 1] = tile end
    end
    dialog = PanelWindow:new{
        title = panel.title,
        buttons = buttonRows(tiles, ctx, panel.isLeft(features)),
        left_icon_tap_callback = function() showGear(plugin, panel, ctx) end,
        close_callback = function()
            if not left_by_a_tile and on_close then on_close() end
        end,
    }
    UIManager:show(dialog)
    return true
end

return Panels
