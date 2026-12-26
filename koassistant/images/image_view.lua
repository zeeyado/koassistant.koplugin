--[[--
One picture of the gallery on the whole screen, the others of its set before
and after it (B881).

KOReader's own picture viewer with our title and our row of buttons: zooming,
moving a zoomed picture and the picture of the screen (two fingers) are
KOReader's. The title says what the picture is of and the line under it where
one is ("3 of 12 · 43% · Ink drawing"); the triangle beside it opens the whole
passage and the prompt. A tap on the right or the left third of the screen, a
swipe over a picture that is whole on the screen, and the page keys turn to
the next picture and the one before; a tap in the middle takes the title and
the buttons away and brings them back, and they stay so while the reader
turns. A picture alone in its set has no next one: a tap anywhere is the
middle's, and the page keys zoom as in KOReader.

The view knows nothing of the gallery:
  read(name)        the set's pictures as they are now, in the order they are
                    turned: { { name, path, ... }, ... }; name = one that has to
                    be among them (a stack shows one of its pictures)
  first, image      the name of the picture it opens on, and that picture
                    decoded where the caller has it (nil = its file is read)
  words(item)       what is said of a picture: { title, line, passage, more }
                    (line = without its number in the set; more = what the
                    triangle opens under the whole passage, nil = no triangle)
  counted(at, n)    its number in the set, in words (nil = "3 of 12")
  buttons(view)     the caller's buttons beside the view's own (ButtonTable
                    entries whose ids are on the row's list,
                    WindowButtons.LISTS.image)
  on_shown(item)    a picture came on screen
  on_close(name)    the view closed, on this picture

A picture is decoded once, when it is turned to, and freed before the next one
is decoded: two large ones at once are more than a small reader has room for.
]]

local BD = require("ui/bidi")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Geom = require("ui/geometry")
local ImageViewer = require("ui/widget/imageviewer")
local RenderImage = require("ui/renderimage")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local WindowButtons = require("koassistant.ui.window_buttons")
local logger = require("koassistant.core.logger")
local Screen = Device.screen
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ImageView = ImageViewer:extend{
    fullscreen = true,
    -- a reader has to see that there is a next picture, and what may be done
    buttons_visible = true,
    caption_visible = false,
    read = nil,
    first = nil,
    words = nil,
    buttons = nil,
    on_shown = nil,
    on_close = nil,
    plugin = nil,
}

-- The signs of the two buttons that turn, KOReader's symbols font: the way
-- the next picture lies is the other one in an interface that runs right to
-- left
local SIGN_LEFT, SIGN_RIGHT = "\u{E840}", "\u{E841}"

function ImageView:init()
    self._plugin = self.plugin
    self.configuration = self.plugin and self.plugin.configuration
    if not self.items then
        self.items = self.read(self.first)
        local at, image = self:_placeOf(self.first), self.image
        self.image = nil
        if image and not at then
            image:free()
            image = nil
        end
        self:_take(at or 1, image)
    end
    -- KOReader builds its gestures, its keys and its frame, and draws nothing:
    -- update() below waits, and the title bars it would build are ours
    self._ready = false
    self.with_title_bar = false
    ImageViewer.init(self)
    self.button_container:free()
    self:_ownKeys()
    self.with_title_bar = self.buttons_visible
    self._ready = true
    self:_layRow()
    self:_layTitle()
    self:update()
end

-- Where a picture stands in the set, nil when it is not there
function ImageView:_placeOf(name)
    for i, item in ipairs(self.items) do
        if item.name == name then return i end
    end
    return nil
end

--- The picture on screen.
function ImageView:item()
    return self.items[self.at]
end

-- Takes the set's picture at a place: the one before is freed, this one is
-- decoded (`bb`: it was already), whole on the screen, turned as KOReader's
-- own setting has it
function ImageView:_take(at, bb)
    self:_clean_image_wg()
    if self.image then
        self.image:free()
        self.image = nil
    end
    self.at = at
    local item = self.items[at]
    if not bb then
        local ok, decoded = pcall(RenderImage.renderImageFile, RenderImage, item.path, false)
        bb = ok and decoded or nil
    end
    if not bb then
        logger.warn("KOAssistant: a generated image could not be decoded, bytes:", item.size)
        bb = RenderImage:renderCheckerboard(Screen:getWidth(), Screen:getWidth(), Screen.bb:getType())
    end
    self.image = bb
    self.scale_factor, self._scale_to_fit = 0, true
    self._center_x_ratio, self._center_y_ratio = 0.5, 0.5
    -- (what KOReader keeps of the last picture's size)
    self._min_scale_factor, self._max_scale_factor, self._scale_factor_0 = nil, nil, nil
    self._panning = false
    self.rotated = G_reader_settings:isTrue("imageviewer_rotate_auto_for_best_fit")
        and (Screen:getWidth() > Screen:getHeight()) ~= (bb:getWidth() > bb:getHeight())
    if self.on_shown then self.on_shown(item) end
end

-- The keys: the page keys turn, where there is something to turn to. Later
-- versions of KOReader set theirs in registerKeyEvents, also when a keyboard
-- is plugged in; before, init sets them
function ImageView:_ownKeys()
    if not Device:hasKeys() then return end
    local keys, turns = self.key_events, #self.items > 1
    -- (KOReader's own two are kept for a set that shrinks to one picture)
    self._zoom_keys = self._zoom_keys or { zoom_in = keys.ZoomIn, zoom_out = keys.ZoomOut }
    keys.ZoomIn = not turns and self._zoom_keys.zoom_in or nil
    keys.ZoomOut = not turns and self._zoom_keys.zoom_out or nil
    keys.NextPicture = turns and { { Device.input.group.PgFwd } } or nil
    keys.PrevPicture = turns and { { Device.input.group.PgBack } } or nil
    -- a reader without a touchscreen: Menu is the tap in the middle, and with
    -- the buttons away the middle key is the size's
    keys.ToggleButtons = { { "Menu" } }
    keys.ToggleSize = { { "Press" } }
end

function ImageView:registerKeyEvents()
    if ImageViewer.registerKeyEvents then ImageViewer.registerKeyEvents(self) end
    if self.key_events then self:_ownKeys() end
end

-- The row of buttons: the reader's own (WindowButtons, list "image")
function ImageView:_layRow()
    WindowButtons.closeMore(self)
    if self.button_table then self.button_container:free() end
    local defs = {
        {
            id = "image_size",
            text_func = function() return self._scale_to_fit and _("Original size") or _("Fit to screen") end,
            callback = function() self:onToggleSize() end,
        },
        {
            id = "image_rotate",
            text_func = function() return self.rotated and _("Rotate back") or _("Rotate") end,
            callback = function()
                self.rotated = not self.rotated
                self:update()
            end,
        },
        { id = "close", text = _("Close"), callback = function() self:onClose() end },
    }
    if #self.items > 1 then
        local mirrored = BD.mirroredUILayout()
        defs[#defs + 1] = {
            id = "prev_image",
            text = mirrored and SIGN_RIGHT or SIGN_LEFT,
            koa_sign = true,
            enabled_func = function() return self.at > 1 end,
            callback = function() self:onPrevPicture() end,
        }
        defs[#defs + 1] = {
            id = "next_image",
            text = mirrored and SIGN_LEFT or SIGN_RIGHT,
            koa_sign = true,
            enabled_func = function() return self.at < #self.items end,
            callback = function() self:onNextPicture() end,
        }
    end
    for _idx, def in ipairs(self.buttons and self.buttons(self) or {}) do defs[#defs + 1] = def end
    self.button_table = ButtonTable:new{
        width = self.width - 2 * self.button_padding,
        buttons = WindowButtons.rows(self, "image", defs),
        zero_sep = true,
        show_parent = self,
    }
    self.button_container = CenterContainer:new{
        dimen = Geom:new{ w = self.width, h = self.button_table:getSize().h },
        self.button_table,
    }
end

function ImageView:_freeTitle()
    if self.title_bar then self.title_bar:free() end
    self.title_bar = nil
end

-- The title: what the picture is of, and where one is. With the triangle
-- open, the whole passage and the prompt
function ImageView:_layTitle()
    self:_freeTitle()
    local said = self.words(self:item())
    local line = said.line
    if #self.items > 1 then
        local number = self.counted and self.counted(self.at, #self.items) or T(_("%1 of %2"), self.at, #self.items)
        line = line and (number .. " · " .. line) or number
    end
    local open = self.caption_visible and said.more ~= nil
    self.title_bar = TitleBar:new{
        width = self.width,
        align = "left",
        title = open and said.passage or said.title,
        title_multilines = open,
        subtitle = open and ((line and line .. "\n\n" or "") .. said.more) or line,
        subtitle_multilines = open,
        subtitle_fullwidth = open,
        with_bottom_line = true,
        left_icon = said.more and "triangle" or nil,
        left_icon_rotation_angle = open and 180 or (BD.mirroredUILayout() and 90 or 270),
        left_icon_tap_callback = function()
            self.caption_visible = not self.caption_visible
            self:_layTitle()
            self:update()
        end,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
end

--- Lays the window out and draws it (KOReader's own calls this after every
--- zoom). `flash`: another picture is on it, and an e-ink screen would keep a
--- shadow of the last one.
function ImageView:update(flash)
    if not self._ready then return end
    self:_clean_image_wg()
    while table.remove(self.frame_elements) do end
    self.frame_elements:resetLayout()
    if self.with_title_bar then table.insert(self.frame_elements, self.title_bar) end
    local place = #self.frame_elements + 1
    if self.buttons_visible then
        for _idx, id in ipairs({ "image_size", "image_rotate" }) do
            local def = self._row_buttons.defs[id]
            if not WindowButtons.showsIcon(self, id) then
                WindowButtons.relabel(self.button_table, id, def.text_func())
            end
        end
        table.insert(self.frame_elements, self.button_container)
    end
    self.img_container_h = self.height - self.frame_elements:getSize().h
    self:_new_image_wg()
    table.insert(self.frame_elements, place, self.image_container)
    self.frame_elements:resetLayout()
    self.dithered = true
    local mode = flash and "full" or (Device.hasKaleidoWfm and Device:hasKaleidoWfm() and "partial" or "ui")
    UIManager:setDirty(self, function() return mode, self.region, true end)
end

-- ── Turning ─────────────────────────────────────────────────────────────────

--- The next picture (1) or the one before (-1). At either end the picture
--- stays, and a notice says why: with the title away nothing else does.
function ImageView:turn(step)
    local at = self.at + step
    if at < 1 or at > #self.items then
        UIManager:show(require("ui/widget/notification"):new{
            text = step > 0 and _("This is the last picture.") or _("This is the first picture."),
            timeout = 2,
        })
        return
    end
    self:_show(at)
end

function ImageView:_show(at)
    WindowButtons.closeMore(self)
    self:_take(at)
    self:_layTitle()
    self:update(true)
end

function ImageView:onNextPicture()
    self:turn(1)
    return true
end

function ImageView:onPrevPicture()
    self:turn(-1)
    return true
end

--- The set changed (a picture was deleted, or a new one came): the view goes
--- on with the picture it shows, else with the one that has taken its place,
--- and closes when none is left. `name` (with `bb`, it decoded): it goes to
--- that one; false when the set does not have it, and nothing has changed then.
function ImageView:readAgain(name, bb)
    local shown = self:item().name
    local before = self.items
    self.items = self.read(name or shown)
    if name and not self:_placeOf(name) then
        self.items = before
        return false
    end
    if #self.items == 0 then
        self:onClose()
        return true
    end
    local at = self:_placeOf(name or shown)
    local same = at ~= nil and self.items[at].name == shown
    -- (the same pictures at the same places: nothing to draw)
    local as_before = same and #self.items == #before
    for i = 1, as_before and #before or 0 do
        as_before = as_before and self.items[i].name == before[i].name
    end
    if as_before then return true end
    if same then
        self.at = at
    else
        self:_take(at or math.min(self.at, #self.items), bb)
    end
    self:_ownKeys()
    self:_layRow()
    self:_layTitle()
    self:update(not same)
    return true
end

-- ── Touch ───────────────────────────────────────────────────────────────────

--- The title and the buttons together: away, so that the picture is alone on
--- the screen, or back.
function ImageView:onToggleButtons()
    self.buttons_visible = not self.buttons_visible
    self.with_title_bar = self.buttons_visible
    self:update()
    return true
end

function ImageView:onToggleSize()
    self.scale_factor = self._scale_to_fit and 1 or 0
    self._scale_to_fit = not self._scale_to_fit
    self._center_x_ratio, self._center_y_ratio = 0.5, 0.5
    self:update()
    return true
end

function ImageView:onTap(_arg, ges)
    local x, y = ges.pos.x, ges.pos.y
    -- KOReader's corner for a picture of the screen, where there is no second
    -- finger for it
    if not Device:hasMultitouch() and not self.buttons_visible and x < self.width / 10 and y > self.height * 9 / 10 then
        return self:onSaveImageView()
    end
    -- beside the title's triangle or a button: a near miss
    if self.with_title_bar and y < self.title_bar:getHeight() then return true end
    if self.buttons_visible and y >= self.height - self.button_container.dimen.h then return true end
    if #self.items > 1 then
        if BD.mirroredUILayout() then x = self.width - x end
        if x < self.width / 3 then return self:onPrevPicture() end
        if x > self.width * 2 / 3 then return self:onNextPicture() end
    end
    return self:onToggleButtons()
end

-- Whether the whole picture is on the screen: there is nothing to move
function ImageView:_isWhole()
    if self.scale_factor == 0 then return true end
    local wg = self._image_wg
    return wg ~= nil and wg._bb ~= nil and wg:getCurrentWidth() <= self.width
        and wg:getCurrentHeight() <= self.img_container_h
end

function ImageView:onSwipe(arg, ges)
    if #self.items > 1 and self:_isWhole() then
        local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
        if direction == "west" then return self:onNextPicture() end
        if direction == "east" then return self:onPrevPicture() end
    end
    return ImageViewer.onSwipe(self, arg, ges)
end

-- ── The window ──────────────────────────────────────────────────────────────

--- Whether this window's row can change while it stands: it can (the list of
--- its buttons, WindowButtons.arrange).
function ImageView:_rebuildWithThoseBelow()
    self:_layRow()
    self:update()
    return true
end

--- The screen has another shape: laid out again for it, the picture whole.
function ImageView:onScreenResize()
    self:_clean_image_wg()
    self:_freeTitle()
    -- (KOReader's viewer keeps the place and the size of its first drawing,
    -- and would center the new frame in the old one)
    self.dimen = nil
    self.scale_factor, self._scale_to_fit = 0, true
    self._center_x_ratio, self._center_y_ratio = 0.5, 0.5
    self:init()
end

-- (a wide picture is what a reader turns the device for)
function ImageView:onSetRotationMode(rotation)
    return require("koassistant.ui.full_page").turnScreen(self, rotation)
end

function ImageView:onClose()
    UIManager:close(self)
    if self.on_close then
        local on_close, item = self.on_close, self:item()
        self.on_close = nil
        on_close(item and item.name)
    end
    return true
end

function ImageView:onCloseWidget()
    WindowButtons.closeMore(self)
    self:_freeTitle()
    -- (KOReader's frees the title bar it built: this one has none)
    self.with_title_bar = false
    ImageViewer.onCloseWidget(self)
end

return ImageView
