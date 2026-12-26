--[[--
Arranging a panel (B501): the menu behind every panel's gear, the lists a tile
is picked from, the list that sorts a panel's tiles, and the page with all
panels.

One way for every panel: what can stand on one is
koassistant/ui/panel_tiles.lua's, what stands there koassistant/ui/panel_store.lua's,
and a change is written at once.

These rows open from three places (a panel, the page with all panels, the list
that sorts), so each is handed where it was opened from, its `from`:

    anchor        the button its menus hang from (nil: the middle of the screen)
    leave()       takes away what a page over the whole screen would hide
    back()        shows that again, at the end of whatever was opened
    redraw()      the same after a change made without leaving
    place(entry)  asks where a tile goes that is not on the panel yet (a line)

@module koassistant.ui.panel_editor
]]

local ButtonDialog = require("ui/widget/buttondialog")
local FullPage = require("koassistant.ui.full_page")
local ListRows = require("koassistant.ui.list_rows")
local Menu = require("ui/widget/menu")
local PanelStore = require("koassistant.ui.panel_store")
local PanelTiles = require("koassistant.ui.panel_tiles")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local PanelEditor = {}

local function say(text)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text })
end

local function featuresOf(plugin) return plugin.settings:readSetting("features") or {} end

-- A few rows in a menu of their own: { text, callback, enabled }, an empty one
-- ({}) is a double line
local function menuOf(rows, anchor, title)
    local dialog
    local buttons = {}
    for i, row in ipairs(rows) do
        buttons[i] = row.text and { {
            text = row.text, enabled = row.enabled, align = "left",
            callback = function()
                UIManager:close(dialog)
                row.callback()
            end,
        } } or {}
    end
    dialog = ButtonDialog:new{
        title = title, buttons = buttons, anchor = anchor, shrink_unneeded_width = true,
        -- (a title is cut into lines at the rows' width)
        shrink_min_width = title and math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.5) or nil,
    }
    UIManager:show(dialog)
end

--- An open panel as the place the rows are opened from.
-- @param ctx the panel's own (koassistant/ui/panels.lua)
function PanelEditor.over(ctx)
    return {
        anchor = function() return ctx.dialog().title_bar.left_button.image.dimen, true end,
        leave = ctx.close, back = ctx.reopen, redraw = ctx.redraw,
        place = function(entry)
            ctx.close()
            ctx.move(entry)
        end,
    }
end

-- ── Adding ──────────────────────────────────────────────────────────────────

local KINDS = {
    { id = "setting", text = _("A Setting…"), title = _("Settings for %1") },
    { id = "action", text = _("An Action…"), title = _("Actions for %1") },
    { id = "page", text = _("A Page or a Chat…"), title = _("Pages and Chats for %1") },
    { id = "panel", text = _("Another Panel…"), title = _("Panels for %1") },
}
for _idx, kind in ipairs(KINDS) do KINDS[kind.id] = kind end

--- What the next tile is, asked in a menu: then its list.
function PanelEditor.pickKind(plugin, id, from)
    local rows = {}
    for i, kind in ipairs(KINDS) do
        rows[i] = { text = kind.text, callback = function()
            from.leave()
            PanelEditor.pick(plugin, id, kind.id, from.back)
        end }
    end
    -- (a line stands above a tile: there is none on an empty panel)
    if #PanelStore.tiles(featuresOf(plugin), id) > 0 then
        rows[#rows + 1] = { text = _("A Line Between Tiles"), callback = function()
            from.place(PanelStore.newLine(featuresOf(plugin), id))
        end }
    end
    menuOf(rows, from.anchor)
end

-- The tiles of one kind, a full page: a tap puts one on the panel, last, or takes
-- it off, and the list stays. `levels`: the pages of the Settings menu the reader
-- went into, from the row Any Other Setting… on
local function tileItem(page, tile)
    local ctx = page.ctx
    local on = page.on[tile.action_tile or tile.id]
    local right = tile.value and tile.value(ctx)
        or tile.needs == "book" and tile.kind ~= "action" and _("in a book")
        or tile.shown and PanelTiles.kindOf(tile)
    return {
        text = (on and "✓ " or "\u{2003} ") .. PanelTiles.nameOf(tile),
        list_row = { right = right or nil, detail = tile.about },
        help = tile.help or tile.about,
        callback = function()
            PanelTiles.toggle(page.plugin, page.id, tile)
            -- (the row that was tapped is still at work)
            UIManager:nextTick(function() page.draw(true) end)
        end,
    }
end

local function deeper(page, level)
    return function()
        page.levels[#page.levels].at = page.menu.page
        page.levels[#page.levels + 1] = level
        table.insert(page.menu.paths, true)
        UIManager:nextTick(function() page.draw() end)
    end
end

local function headingItem(text)
    return { text = text, list_row = { heading = true }, callback = function() end }
end

-- The rows of the level the reader is on, and its title
local function pickItems(page)
    local plugin, kind = page.plugin, KINDS[page.kind]
    page.ctx, page.on = PanelTiles.context(plugin, page.id), PanelTiles.on(plugin, page.id)
    local items, level = {}, page.levels[#page.levels]
    if level.settings then
        local here = PanelTiles.settingsPage(plugin, level.page)
        for _idx, row in ipairs(here.rows) do
            items[#items + 1] = row.tile and tileItem(page, row.tile) or row.heading and headingItem(row.heading) or {
                text = row.name, list_row = { right = "▸", detail = row.holds },
                callback = deeper(page, { settings = true, page = row.page }),
            }
        end
        return here.name or _("Any Other Setting"), items
    end
    for _idx, group in ipairs(PanelTiles.groups(plugin, page.kind, page.id)) do
        if group.heading then items[#items + 1] = headingItem(group.heading) end
        for _j, tile in ipairs(group.tiles) do items[#items + 1] = tileItem(page, tile) end
    end
    if page.kind == "setting" then
        items[#items + 1] = {
            text = _("Any Other Setting…"),
            list_row = { detail = _("Every switch, list and number of the Settings menu, by its page.") },
            callback = deeper(page, { settings = true }),
        }
    end
    return T(kind.title, PanelStore.name(page.id)), items
end

-- A full page of rows with a second line, over whatever is on the screen
-- @param o table { title, subtitle, items, rows = function() -> its ☰'s rows,
--   plugin, on_close, on_hold = function(item), on_return }
local function fullPage(o)
    local menu
    menu = Menu:new{
        title = o.title, subtitle = o.subtitle, item_table = o.items,
        covers_fullscreen = true, is_borderless = true, is_popout = false,
        single_line = true, items_font_size = 18, items_mandatory_font_size = 14,
        onScreenResize = FullPage.onScreenResize,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            require("koassistant.ui.icon_menu").show(menu, o.rows(), o.plugin)
        end,
        -- (KOReader's own runs close_callback after every tap on a row)
        onMenuSelect = function(_menu, item)
            if item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_menu, item)
            o.on_hold(item)
            return true
        end,
        onReturn = o.on_return,
        close_callback = o.on_close,
    }
    -- Rows with a second line are fewer to a page, on a turned screen too
    local plain = menu.perpage
    menu.rows_for_height = function(self) return ListRows.perPage(self, plain) end
    ListRows.install(menu)
    menu.items_per_page = menu:rows_for_height()
    menu:_recalculateDimen()
    menu:switchItemTable(nil, o.items)
    UIManager:show(menu)
    return menu
end

--- The list of one kind of tiles, for one panel.
-- @param kind "setting" | "action" | "page" | "panel"
-- @param on_close function runs when the reader closes it
function PanelEditor.pick(plugin, id, kind, on_close)
    local page = { plugin = plugin, id = id, kind = kind, levels = { {} } }
    -- @param stay the same rows again, on the page the reader is on; without it
    --   another level, on the page it was left at
    function page.draw(stay)
        local title, items = pickItems(page)
        if not stay then page.menu.page = page.levels[#page.levels].at or 1 end
        page.menu:switchItemTable(title, items, -1)
    end
    local title, items = pickItems(page)
    page.menu = fullPage{
        title = title, items = items, plugin = plugin, on_close = on_close,
        on_hold = function(item) if item.help then say(item.help) end end,
        on_return = function()
            table.remove(page.levels)
            table.remove(page.menu.paths)
            page.draw()
        end,
        rows = function()
            local rows = {}
            for i, other in ipairs(KINDS) do
                rows[i] = { text = other.text, enabled = other.id ~= kind, callback = function()
                    UIManager:close(page.menu)
                    PanelEditor.pick(plugin, id, other.id, on_close)
                end }
            end
            rows[#rows + 1] = {}
            rows[#rows + 1] = { text = _("Sort Tiles…"), callback = function()
                UIManager:close(page.menu)
                PanelEditor.sort(plugin, id, on_close)
            end }
            return rows
        end,
    }
end

-- ── Sorting ─────────────────────────────────────────────────────────────────

-- How many tiles a panel has, its lines not counted
local function count(plugin, id)
    local n = 0
    for _idx, entry in ipairs(PanelStore.tiles(featuresOf(plugin), id)) do
        if not PanelStore.isLine(PanelStore.idOf(entry)) and PanelTiles.get(plugin, entry) then n = n + 1 end
    end
    return n
end

local function countWords(n) return n == 1 and _("1 tile") or T(_("%1 tiles"), n) end

--- The question before a panel is as it shipped again.
function PanelEditor.resetText(id)
    return T(_("Reset %1?\n\nIt gets back the tiles it came with, in their order."), PanelStore.name(id))
end

--- The list that sorts a panel's tiles: the one every ordering list of ours is
--- (PromptsManager:showButtonListManager), with a panel's own rows.
-- @param on_close function runs when the reader closes it
function PanelEditor.sort(plugin, id, on_close)
    local manager = require("koassistant.ui.prompts_manager"):new(plugin)
    -- Every tile that was on the panel while this list is open, so that one taken
    -- off by a tap can be put back by the next
    local kept, known = {}, {}
    local function gone(entry) return PanelTiles.get(plugin, entry) == nil end
    local spec
    local function redraw(moved) manager:_refreshButtonList(spec, moved) end
    local from = {
        leave = function() end, back = redraw, redraw = redraw,
        -- a line comes in last, and its arrows with it
        place = function(entry)
            PanelStore.change(plugin.settings, function(f) PanelStore.put(f, id, entry) end)
            redraw(entry)
            manager[spec.field]:onMenuHold({ button_id = entry })
        end,
    }
    spec = {
        field = "panel_tiles_menu", carousel = true,
        title = function() return T(_("%1 (%2)"), PanelStore.name(id), countWords(count(plugin, id))) end,
        help = _("✓ = in the panel | Tap = take out | Hold = move"),
        top = { { text = _("Add a Tile…"), callback = function() PanelEditor.pickKind(plugin, id, from) end } },
        ids = function()
            local ids = {}
            for _idx, entry in ipairs(PanelStore.tiles(featuresOf(plugin), id)) do
                local tile_id = PanelStore.idOf(entry)
                if not gone(entry) then
                    ids[#ids + 1] = tile_id
                    if not kept[tile_id] then known[#known + 1] = tile_id end
                    kept[tile_id] = entry
                end
            end
            return ids
        end,
        -- (what it ships with, then what was taken off since the list opened)
        all = function()
            local ids, have = {}, {}
            for _idx, list in ipairs({ PanelStore.shipped(id), known }) do
                for _j, tile_id in ipairs(list) do
                    if not have[tile_id] and not gone(kept[tile_id] or tile_id) then
                        have[tile_id] = true
                        ids[#ids + 1] = tile_id
                    end
                end
            end
            return ids
        end,
        save = function(ids)
            local entries = {}
            for i, tile_id in ipairs(ids) do entries[i] = kept[tile_id] or tile_id end
            PanelStore.change(plugin.settings, function(f) PanelStore.arrange(f, id, entries, gone) end)
        end,
        words = function(tile_id)
            local tile = PanelTiles.get(plugin, kept[tile_id] or tile_id)
            return PanelTiles.nameOf(tile), PanelTiles.kindOf(tile)
        end,
        reset_text = PanelEditor.resetText(id),
        reset = function() plugin:resetPanel(id) end,
    }
    manager:showButtonListManager(spec, on_close)
end

-- ── The gear ────────────────────────────────────────────────────────────────

-- What arranges a panel, wherever its rows are shown
local function arrangeRows(plugin, id, from)
    local left = PanelStore.isLeft(featuresOf(plugin), id)
    return {
        { text = _("Add a Tile…"), callback = function() PanelEditor.pickKind(plugin, id, from) end },
        { text = _("Sort Tiles…"), callback = function()
            from.leave()
            PanelEditor.sort(plugin, id, from.back)
        end },
        { text = left and _("Align Left ✓") or _("Align Left"), callback = function()
            PanelStore.change(plugin.settings, function(f) PanelStore.setLeft(f, id, not left) end)
            from.redraw()
        end },
    }
end

--- How a panel is used, in a few sentences (B808).
PanelEditor.HELP = _("Tap a tile to change it, to open what it names, or to run the action.")
    .. "\n\n" .. _("Hold a tile to read what it does, to change what goes with it, to move it or to take it off the panel. An action can be run once another way there: with another model, without reasoning, with or without web search.")
    .. "\n\n" .. _("The gear adds tiles (settings, actions, pages and chats), sorts them and leads to all panels.")

--- The menu behind a panel's gear.
function PanelEditor.showGear(plugin, id, from)
    local rows = arrangeRows(plugin, id, from)
    rows[#rows + 1] = {}
    rows[#rows + 1] = { text = _("All Panels…"), callback = function()
        from.leave()
        PanelEditor.showPanels(plugin, from.back)
    end }
    rows[#rows + 1] = { text = _("How to Use This Panel"), callback = function() say(PanelEditor.HELP) end }
    menuOf(rows, from.anchor)
end

-- ── The page with all panels ────────────────────────────────────────────────

-- What each of ours is for, in the words of its own tile
local ABOUT = { quick_settings = "ai_quick_settings", quick_actions = "quick_actions" }

--- Every panel, a full page: a tap opens one over it, a long press arranges it.
--- One of the lists that say what stands where: its ☰ leads to the others
--- (PromptsManager:_managerNavButtons).
-- @param on_close function|nil runs when the reader closes it
function PanelEditor.showPanels(plugin, on_close)
    local manager = require("koassistant.ui.prompts_manager"):new(plugin)
    local menu
    local draw
    local function open(id)
        require("koassistant.ui.panels").show(plugin, id, draw)
    end
    local function items()
        local rows = {}
        for i, panel in ipairs(PanelStore.all()) do
            rows[i] = {
                text = panel.name, panel = panel,
                list_row = {
                    right = countWords(count(plugin, panel.id)),
                    detail = PanelTiles.get(plugin, ABOUT[panel.id]).about,
                },
                callback = function() open(panel.id) end,
            }
        end
        return rows
    end
    draw = function() menu:switchItemTable(nil, items(), -1) end
    menu = fullPage{
        title = _("Panels"), subtitle = _("Tap = open | Hold = arrange"), items = items(),
        plugin = plugin, on_close = on_close,
        rows = function()
            local rows = {}
            for i, buttons in ipairs(manager:_managerNavButtons("panels_page")) do rows[i] = buttons[1] or {} end
            rows[#rows + 1] = { text = _("How to Use a Panel"), callback = function() say(PanelEditor.HELP) end }
            return rows
        end,
        on_hold = function(item)
            local id = item.panel.id
            local rows = arrangeRows(plugin, id, {
                leave = function() end, back = draw, redraw = draw,
                place = function(entry) require("koassistant.ui.panels").show(plugin, id, draw, entry) end,
            })
            table.insert(rows, 1, { text = _("Open"), callback = function() open(id) end })
            table.insert(rows, 2, {})
            menuOf(rows, nil, item.panel.name)
        end,
    }
    manager.panels_page, menu.koa_leave = menu, on_close
end

return PanelEditor
