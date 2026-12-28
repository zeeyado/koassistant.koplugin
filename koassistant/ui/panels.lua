--[[--
The panels: Quick Settings and Quick Actions, one kind of thing drawn one
way. A panel is a list of tiles (koassistant/ui/panel_tiles.lua has every
tile, koassistant/ui/panel_store.lua what stands on which panel) two to a row,
lines between them where the reader put some, under a title bar whose gear
arranges it (koassistant/ui/panel_editor.lua).

`Panels.show(plugin, id, on_close)` is the one way to a panel. The plugin's
own functions of the old names (onKOAssistantAISettings,
onKOAssistantQuickActions) are doors to it. With no book open it shows the
tiles that need none.

A tap that turns something over draws the panel again with the value as it
is by then; a tap that opens something closes the panel first, and a picker
shows it again when it is closed (`ctx.reopen`). A long press opens the tile's
own window over the panel (PanelTiles.hold), which is drawn again once
something was changed there. `on_close` runs when the reader closes the panel
(X, a tap outside, Back), and never when a tile opened something in its place.

While a tile is moved the panel shows where it would stand: a tap on another tile
puts it there, gray among the others, as often as the reader likes. Done keeps it so,
Cancel and X leave the panel as it was.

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
local PanelStore = require("koassistant.ui.panel_store")
local PanelTiles = require("koassistant.ui.panel_tiles")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local util = require("util")
local _ = require("koassistant.core.gettext")
local Screen = Device.screen

local Panels = {}

-- The panel on the screen: { window, close, redraw }, or nil
local on_screen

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
        -- (its gear, where it has one)
        left_icon = self.left_icon_tap_callback and "appbar.settings" or nil,
        left_icon_tap_callback = self.left_icon_tap_callback,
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
    if on_screen and on_screen.window == self then on_screen = nil end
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

-- ── Showing one ─────────────────────────────────────────────────────────────

-- The tiles two to a row, each made into its button by `button`. A line ends its
-- row; none stands at the top, at the end or under another. A tile that has a row
-- to itself stands in the middle of it, also where the words are at the left
local function buttonRows(tiles, left, button)
    local rows, row = {}, {}
    local function endRow()
        if #row == 0 then return end
        if #row == 1 and left then row[1].align = "center" end
        rows[#rows + 1] = row
        row = {}
    end
    for _idx, tile in ipairs(tiles) do
        if tile.kind == "line" then
            endRow()
            if #rows > 0 and #rows[#rows] > 0 then rows[#rows + 1] = {} end
        else
            row[#row + 1] = button(tile)
            if #row == 2 then endRow() end
        end
    end
    endRow()
    if #rows > 0 and #rows[#rows] == 0 then rows[#rows] = nil end
    return rows
end

-- The tiles of a panel that show now, in its order
-- @param features the settings that say so, or a trial of them
local function shownTiles(plugin, id, ctx, features)
    local tiles = {}
    for _idx, entry in ipairs(PanelStore.tiles(features, id)) do
        local tile = PanelTiles.get(plugin, entry)
        if tile and PanelTiles.isShown(tile, ctx) then tiles[#tiles + 1] = tile end
    end
    return tiles
end

-- (loaded when the reader arranges a panel: opening one does not wait for it)
local function editor() return require("koassistant.ui.panel_editor") end

--- Show a panel.
-- @param plugin the plugin's instance
-- @param id string the panel's id (koassistant/ui/panel_store.lua)
-- @param on_close function|nil runs when the reader closes the panel
-- @param placing string|table|nil a tile that gets a new place: the panel then
--   asks for it
-- @param trial table|nil this function's own: the panels as they would be so far
-- @return true
function Panels.show(plugin, id, on_close, placing, trial)
    plugin:ensureInitialized()
    local ctx = PanelTiles.context(plugin, id)
    local name = PanelStore.name(ctx.features, id)
    if not name then
        -- (a profile or a hotkey of KOReader's can still name a deleted one)
        UIManager:show(require("ui/widget/infomessage"):new{ text = _("This panel no longer exists.") })
        return true
    end
    -- (one at a time: the last window of the Setup Wizard opens Quick Settings, also over
    -- the panel the wizard came up on)
    if on_screen then on_screen.close() end
    local dialog
    local left_by_a_tile = false
    function ctx.dialog() return dialog end
    function ctx.close()
        left_by_a_tile = true
        UIManager:close(dialog)
    end
    function ctx.reopen()
        -- (one that was deleted on the page with all panels does not come back)
        if PanelStore.name(plugin.settings:readSetting("features") or {}, id) then
            Panels.show(plugin, id, on_close)
        elseif on_close then
            on_close()
        end
    end
    function ctx.redraw()
        ctx.close()
        ctx.reopen()
    end
    function ctx.move(entry) Panels.show(plugin, id, on_close, entry) end

    local moved = placing and PanelStore.idOf(placing)
    trial = moved and (trial or { panels = util.tableDeepCopy(ctx.features.panels or {}) })
    -- A place was picked: the tapped tile's, or the end
    local function place(target_id)
        PanelStore.moveTo(trial, id, placing, target_id)
        trial.changed = true
        ctx.close()
        Panels.show(plugin, id, on_close, placing, trial)
    end
    local left = PanelStore.isLeft(ctx.features, id)
    local rows = buttonRows(shownTiles(plugin, id, ctx, trial or ctx.features), left, function(tile)
        local button = {
            text = PanelTiles.words(tile, ctx),
            align = left and "left" or nil,
            font_bold = tile.id == moved,
        }
        if tile.id == moved then
            button.background = Blitbuffer.COLOR_LIGHT_GRAY
            button.callback = function() end
        elseif moved then
            button.callback = function() place(tile.id) end
        else
            button.enabled = PanelTiles.isUsable(tile, ctx)
            button.allow_hold_when_disabled = true
            button.callback = function() tile.tap(ctx) end
            button.hold_callback = function() PanelTiles.hold(tile, ctx) end
        end
        return button
    end)
    if moved then
        -- (a separator never stands at the end)
        local foot = { { text = _("Cancel"), callback = ctx.redraw } }
        if not PanelStore.isLine(moved) then
            foot[2] = { text = _("To the End"), callback = function() place(nil) end }
        end
        foot[#foot + 1] = { text = _("Done"), callback = function()
            if trial.changed then
                PanelStore.change(plugin.settings, function(f) PanelStore.setTiles(f, id, PanelStore.tiles(trial, id)) end)
            end
            ctx.redraw()
        end }
        rows[#rows + 1] = {}
        rows[#rows + 1] = foot
    elseif #rows == 0 then
        -- Nothing on it, or nothing that could open now
        rows[1] = { #PanelStore.tiles(ctx.features, id) == 0
            and { text = _("Add a Tile…"), callback = function() editor().pickKind(plugin, id, editor().over(ctx)) end }
            or { text = _("These tiles need an open book."), enabled = false } }
    end

    dialog = PanelWindow:new{
        title = not moved and name
            or PanelStore.isLine(moved) and _("Tap the tile under the separator") or _("Tap a new position"),
        buttons = rows,
        left_icon_tap_callback = not moved and function() editor().showGear(plugin, id, editor().over(ctx)) end or nil,
        close_callback = function()
            if left_by_a_tile then return end
            -- (X while a place is asked for: the panel again, as it was)
            if moved then ctx.reopen() elseif on_close then on_close() end
        end,
    }
    on_screen = { window = dialog, close = ctx.close, redraw = ctx.redraw }
    UIManager:show(dialog)
    return true
end

--- Draws the panel on the screen again, for a window that came up over it by itself and
--- has changed settings (the Setup Wizard). Where no panel is open it does nothing.
function Panels.refresh()
    if on_screen then on_screen.redraw() end
end

return Panels
