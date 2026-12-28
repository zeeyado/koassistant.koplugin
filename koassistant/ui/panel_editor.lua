--[[--
Arranging a panel and making one (B501): the menu behind every panel's gear,
the lists a tile is picked from, the list that sorts a panel's tiles, the page
with all panels, and the steps of a new one.

One way for every panel: what can stand on one is
koassistant/ui/panel_tiles.lua's, what stands there koassistant/ui/panel_store.lua's,
and a change is written at once.

These rows open from three places (a panel, the page with all panels, the list
that sorts), so each is handed where it was opened from, its `from`:

    anchor        the button its menus hang from (nil: the middle of the screen)
    leave()       takes away what a page over the whole screen would hide
    back()        shows that again, at the end of whatever was opened
    redraw()      the same after a change made without leaving
    place(entry)  asks where a tile goes that is not on the panel yet (a separator)
    gone()        what follows once the panel is deleted
    gestures()    draws the panels' gestures again, where they are shown

@module koassistant.ui.panel_editor
]]

local ButtonDialog = require("ui/widget/buttondialog")
local GestureTargets = require("koassistant.ui.gesture_targets")
local ListRows = require("koassistant.ui.list_rows")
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

local function notify(text)
    UIManager:show(require("ui/widget/notification"):new{ text = text })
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
        gone = function() ctx.dialog():onClose() end,
        gestures = function() end,
    }
end

-- ── Adding ──────────────────────────────────────────────────────────────────

-- `text`: a row of the menu; `title`: over the list; `name`, `about`: a row of a
-- new panel's first page
local KINDS = {
    { id = "setting", text = _("Setting…"), title = _("Settings for %1"),
        name = _("Settings"), about = _("Model, Web Search, Spoiler Protection and all the others.") },
    { id = "action", text = _("Action…"), title = _("Actions for %1"),
        name = _("Actions"), about = _("X-Ray, Recap and the others, your own too.") },
    { id = "page", text = _("Page or Chat…"), title = _("Pages and Chats for %1"),
        name = _("Pages and Chats"), about = _("Book Hub, Chat History, General Chat/Action and more.") },
    { id = "koreader", text = _("KOReader Function…"), title = _("KOReader's Functions for %1"),
        name = _("KOReader's Functions"), about = _("Night mode, table of contents and all the others, other plugins' too.") },
    { id = "panel", text = _("Panel…"), title = _("Panels for %1"),
        name = _("Other Panels"), about = _("A tile that opens another panel.") },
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
    -- (a separator stands above a tile: there is none on an empty panel)
    if #PanelStore.tiles(featuresOf(plugin), id) > 0 then
        rows[#rows + 1] = { text = _("Separator"), callback = function()
            from.place(PanelStore.newLine(featuresOf(plugin), id))
        end }
    end
    menuOf(rows, from.anchor)
end

-- A row's name with the tick before it, or the place of one
local function ticked(on, name) return (on and "✓ " or "\u{2003} ") .. name end

-- The tiles of one kind, a full page: a tap puts one on the panel, last, or takes
-- it off, and the list stays. `levels`: the pages the reader went into, of the
-- Settings menu (from the row Any Other Setting… on) or of KOReader's functions
-- @param name string|nil what the row says, where that is not the tile's name
local function tileItem(page, tile, name)
    local ctx = page.ctx
    local on = page.on[tile.action_tile or tile.id]
    -- (what kind of function it is, and what it needs, the page says already)
    local listed = tile.kind ~= "koreader"
    local right = tile.value and tile.value(ctx)
        or tile.needs == "book" and tile.kind ~= "action" and _("in a book")
        or tile.shown and listed and PanelTiles.kindOf(tile)
    return {
        text = ticked(on, name or PanelTiles.nameOf(tile)),
        list_row = { right = right or nil, detail = listed and tile.about or nil },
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

-- KOReader's functions: its sections, then what is in one. A function with a value
-- to pick leads to its values, or to KOReader's box for a number, and what is on the
-- panel of it stands under it
local function functionItems(page, level)
    local plugin, items = page.plugin, {}
    local function add(function_id, value, name)
        items[#items + 1] = tileItem(page, PanelTiles.get(plugin, PanelStore.functionEntry(function_id, value)), name)
    end
    if level.values then
        for _idx, choice in ipairs(level.values) do add(level.one.id, choice.value, choice.name) end
        return level.one.name, items
    end
    if not level.section then
        for _idx, section in ipairs(require("koassistant.ui.koreader_functions").list().sections) do
            local names = {}
            for i, one in ipairs(section.functions) do names[i] = one.name end
            items[#items + 1] = {
                text = section.name, list_row = { right = "▸", detail = table.concat(names, ", ") },
                callback = deeper(page, { section = section }),
            }
        end
        return T(KINDS.koreader.title, PanelStore.name(page.ctx.features, page.id)), items
    end
    local entries = PanelStore.tiles(page.ctx.features, page.id)
    for _idx, one in ipairs(level.section.functions) do
        if not (one.values or one.askNumber) then
            add(one.id, true)
        else
            items[#items + 1] = {
                text = ticked(false, one.name), list_row = { right = "▸" },
                callback = function()
                    if one.askNumber then
                        return one.askNumber(nil, function(value)
                            PanelStore.change(plugin.settings, function(f)
                                PanelStore.put(f, page.id, PanelStore.functionEntry(one.id, value))
                            end)
                            page.draw(true)
                        end)
                    end
                    local values = one.values()
                    if #values == 0 then return notify(_("KOReader has nothing to pick here yet.")) end
                    deeper(page, { one = one, values = values })()
                end,
            }
            for _j, entry in ipairs(entries) do
                local run = type(entry) == "table" and entry.run
                if run and run[one.id] ~= nil then add(one.id, run[one.id]) end
            end
        end
    end
    return level.section.name, items
end

-- The rows of the level the reader is on, and its title
local function pickItems(page)
    local plugin, kind = page.plugin, KINDS[page.kind]
    page.ctx, page.on = PanelTiles.context(plugin, page.id), PanelTiles.on(plugin, page.id)
    local items, level = {}, page.levels[#page.levels]
    if page.kind == "koreader" then return functionItems(page, level) end
    if level.settings then
        local here = PanelTiles.settingsPage(plugin, level.page)
        for _idx, row in ipairs(here.rows) do
            items[#items + 1] = row.tile and tileItem(page, row.tile) or {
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
    return T(kind.title, PanelStore.name(page.ctx.features, page.id)), items
end

--- The list of one kind of tiles, for one panel.
-- @param kind "setting" | "action" | "page" | "koreader" | "panel"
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
    page.menu = ListRows.page{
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
            rows[#rows + 1] = { text = _("Arrange Tiles…"), callback = function()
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

--- The question before a panel is as it shipped again (one of the reader's own
--- has nothing to go back to).
function PanelEditor.resetText(id)
    return T(_("Reset %1?\n\nIt gets back the tiles it came with, in their order."), PanelStore.name({}, id))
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
        -- a separator comes in last, and its arrows with it
        place = function(entry)
            PanelStore.change(plugin.settings, function(f) PanelStore.put(f, id, entry) end)
            redraw(entry)
            manager[spec.field]:onMenuHold({ button_id = entry })
        end,
    }
    spec = {
        field = "panel_tiles_menu", carousel = true,
        title = function() return T(_("%1 (%2)"), PanelStore.name(featuresOf(plugin), id), countWords(count(plugin, id))) end,
        help = _("✓ = in the panel | Tap = toggle | Hold = move | ☰ = navigate"),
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
                    -- (a separator it ships with is no tile to be put back: Add a Tile… has them)
                    local ours = kept[tile_id] or not PanelStore.isLine(tile_id)
                    if not have[tile_id] and ours and not gone(kept[tile_id] or tile_id) then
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
    }
    if not PanelStore.isOwn(featuresOf(plugin), id) then
        spec.reset_text, spec.reset = PanelEditor.resetText(id), function() plugin:resetPanel(id) end
    end
    manager:showButtonListManager(spec, on_close)
end

-- ── A panel of the reader's own ─────────────────────────────────────────────

-- The box for a panel's name. One that another panel has is refused: KOReader's
-- list of actions would show two alike
-- @param o { title, name = what stands in it, hint = the name an empty box gives,
--   go = the button that goes on, done = function(name) }
local function askName(plugin, id, o)
    local box
    box = require("ui/widget/inputdialog"):new{
        title = o.title, input = o.name or "", input_hint = o.hint,
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(box) end },
            { text = o.go, is_enter_default = true, callback = function()
                local name = box:getInputText():match("^%s*(.-)%s*$")
                if name == "" then name = o.hint end
                for _idx, panel in ipairs(PanelStore.all(featuresOf(plugin))) do
                    if panel.name == name and panel.id ~= id then
                        return notify(_("Another panel has this name."))
                    end
                end
                UIManager:close(box)
                o.done(name)
            end },
        } },
    }
    UIManager:show(box)
    box:onShowKeyboard()
end

local function renamePanel(plugin, id, from)
    local name = PanelStore.name(featuresOf(plugin), id)
    askName(plugin, id, { title = _("Rename Panel"), name = name, hint = name, go = _("Save"), done = function(new)
        PanelStore.change(plugin.settings, function(f) PanelStore.rename(f, id, new) end)
        GestureTargets.registerAgain(plugin, GestureTargets.forPanel(plugin, id))
        from.redraw()
    end })
end

local function deletePanel(plugin, id, from)
    local target = GestureTargets.forPanel(plugin, id)
    local text = T(_("Delete the panel %1?\n\nWhat its tiles change or open stays as it is."), target.title)
    local gestures = GestureTargets.words(plugin, target)
    if gestures then text = text .. "\n\n" .. T(_("Its gestures are free again: %1."), gestures) end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = text, ok_text = _("Delete"),
        ok_callback = function()
            GestureTargets.forget(plugin, target)
            PanelStore.change(plugin.settings, function(f) PanelStore.delete(f, id) end)
            from.gone()
            notify(T(_("%1 deleted"), target.title))
        end,
    })
end

-- What a new panel gets, on one page: its tiles, a row for each kind that leads to its
-- list and says how many of it are there, and its gesture
-- @param on_close function runs at Done, and at the page's X alike
local function fill(plugin, id, on_close)
    local target = GestureTargets.offered() and GestureTargets.forPanel(plugin, id)
    local menu
    local draw
    local function items()
        local features, picked, rows = featuresOf(plugin), {}, {}
        for _idx, entry in ipairs(PanelStore.tiles(features, id)) do
            local tile = PanelTiles.get(plugin, entry)
            if tile then picked[tile.kind] = (picked[tile.kind] or 0) + 1 end
        end
        for i, kind in ipairs(KINDS) do
            local n = picked[kind.id]
            rows[i] = {
                text = kind.name, list_row = { right = n and T(_("%1 selected"), n) or "▸", detail = kind.about },
                callback = function() PanelEditor.pick(plugin, id, kind.id, draw) end,
            }
        end
        if target then
            local has = GestureTargets.words(plugin, target)
            rows[#rows + 1] = {
                text = _("Gesture"), list_row = { right = has or "▸", detail = _("Opens the panel.") },
                callback = function()
                    if has then return GestureTargets.show(plugin, target, draw) end
                    GestureTargets.pick(plugin, target, nil, draw, function() end)
                end,
            }
        end
        rows[#rows + 1] = {
            text = _("Done"), list_row = { detail = _("Shows the panel.") },
            callback = function()
                UIManager:close(menu)
                on_close()
            end,
        }
        return rows
    end
    draw = function() menu:switchItemTable(nil, items(), -1) end
    menu = ListRows.page{
        title = T(_("New Panel: %1"), PanelStore.name(featuresOf(plugin), id)), items = items(),
        plugin = plugin, on_close = on_close,
        on_hold = function(item) item.callback() end,
        rows = function()
            return {
                { text = _("Arrange Tiles…"), callback = function() PanelEditor.sort(plugin, id, draw) end },
                { text = _("How to Use a Panel"), callback = function() say(PanelEditor.HELP) end },
            }
        end,
    }
end

--- A new panel: its name, one page with its tiles and its gesture, then the panel
--- itself. It is there from its name on, so nothing picked is lost wherever the reader
--- stops.
-- @param on_close function runs when the reader closes the new panel
function PanelEditor.create(plugin, on_close)
    local taken, n = {}, 1
    for _idx, panel in ipairs(PanelStore.all(featuresOf(plugin))) do taken[panel.name] = true end
    while taken[T(_("Panel %1"), n)] do n = n + 1 end
    askName(plugin, nil, { title = _("New Panel"), hint = T(_("Panel %1"), n), go = _("Next"), done = function(name)
        local id = PanelStore.change(plugin.settings, function(f) return PanelStore.create(f, name) end)
        GestureTargets.register(plugin, GestureTargets.forPanel(plugin, id))
        fill(plugin, id, function() require("koassistant.ui.panels").show(plugin, id, on_close) end)
    end })
end

-- ── The gear ────────────────────────────────────────────────────────────────

-- What arranges a panel, wherever its rows are shown
local function arrangeRows(plugin, id, from)
    local features = featuresOf(plugin)
    local left = PanelStore.isLeft(features, id)
    local rows = {
        { text = _("Add a Tile…"), callback = function() PanelEditor.pickKind(plugin, id, from) end },
        { text = _("Arrange Tiles…"), callback = function()
            from.leave()
            PanelEditor.sort(plugin, id, from.back)
        end },
        { text = left and _("Align Left ✓") or _("Align Left"), callback = function()
            PanelStore.change(plugin.settings, function(f) PanelStore.setLeft(f, id, not left) end)
            from.redraw()
        end },
    }
    if GestureTargets.offered() then
        rows[#rows + 1] = { text = _("Gesture…"), callback = function()
            GestureTargets.show(plugin, GestureTargets.forPanel(plugin, id), from.gestures)
        end }
    end
    if PanelStore.isOwn(features, id) then
        rows[#rows + 1] = { text = _("Rename…"), callback = function() renamePanel(plugin, id, from) end }
        rows[#rows + 1] = { text = _("Delete Panel…"), callback = function() deletePanel(plugin, id, from) end }
    end
    return rows
end

--- How a panel is used, in a few sentences (B808).
PanelEditor.HELP = _("Tap a tile to change it, to open what it names, or to run the action.")
    .. "\n\n" .. _("Hold a tile to read what it does, to change what goes with it, to give it a gesture, to move it or to take it off the panel. An action can be run once another way there: with another model, without reasoning, with or without web search.")
    .. "\n\n" .. _("The panels come with more tiles than you may need: remove what you do not use.")
    .. "\n\n" .. _("The gear adds tiles (settings, actions, pages, chats and KOReader's own functions), arranges them and gives the panel a gesture. All Panels… leads to the others, and to New Panel…, which makes one of your own.")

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

--- Every panel, a full page: a tap opens one over it, a long press arranges it,
--- and the first row makes a new one.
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
        local gestures = GestureTargets.offered()
        local rows = { {
            text = _("New Panel…"),
            list_row = { detail = gestures and _("Any settings, actions and pages, with a gesture of its own.")
                or _("Any settings, actions and pages.") },
            callback = function() PanelEditor.create(plugin, draw) end,
        } }
        for _idx, panel in ipairs(PanelStore.all(featuresOf(plugin))) do
            rows[#rows + 1] = {
                text = panel.name, panel = panel,
                list_row = {
                    right = countWords(count(plugin, panel.id)),
                    detail = gestures and (GestureTargets.words(plugin, GestureTargets.forPanel(plugin, panel.id))
                        or _("No gesture yet")) or nil,
                },
                callback = function() open(panel.id) end,
            }
        end
        return rows
    end
    draw = function() menu:switchItemTable(nil, items(), -1) end
    menu = ListRows.page{
        title = _("Panels"), subtitle = _("Tap = open | Hold = arrange"), items = items(),
        plugin = plugin, on_close = on_close,
        rows = function()
            local rows = {}
            for i, buttons in ipairs(manager:_managerNavButtons("panels_page")) do rows[i] = buttons[1] or {} end
            rows[#rows + 1] = { text = _("How to Use a Panel"), callback = function() say(PanelEditor.HELP) end }
            return rows
        end,
        on_hold = function(item)
            if not item.panel then return item.callback() end
            local id = item.panel.id
            local rows = arrangeRows(plugin, id, {
                leave = function() end, back = draw, redraw = draw, gone = draw, gestures = draw,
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
