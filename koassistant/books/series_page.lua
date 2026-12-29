--[[
The page of a group's X-Ray (B1056, ref #90): everybody and everything in the
books so far. A series' is called Series X-Ray, a project's Project X-Ray; a
plain list has none. It opens from the Group Hub and lies over it.

What it shows is put together by koassistant/xray/series_xray.lua when the page
opens (no request, nothing stored), and again when the reader comes back from a
book's own X-Ray and that X-Ray has changed. A later book of a series comes in
with a confirm, one book each, for this visit alone; before it nothing of that
book shows but its title in the row that offers it.

One list with levels of its own, as the X-Ray browser has: the kinds, one
kind's entries, what a search found. ← goes a level up and from the first one
to the hub, X closes the page. An entry, and where each book stands, is a page
of text over the list (xray_page.lua); it stays there under a book's X-Ray
opened from it. Nothing is changed here: a change belongs to a book's X-Ray.
]]

local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local Constants = require("koassistant.core.constants")
local FullPage = require("koassistant.ui.full_page")
local SeriesXray = require("koassistant.xray.series_xray")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

-- _menu = the list on the screen, _window = the page of text over it: the
-- fields main.lua closes when another book opens
local SeriesPage = {}

local function groups() return require("koassistant.books.book_groups") end
local function groupsUI() return require("koassistant.books.book_groups_ui") end
local function browser() return require("koassistant.xray.xray_browser") end
local function parser() return require("koassistant.xray.xray_parser") end

-- Reading this many X-Rays takes a slow device seconds: it is said first
local SAY_READING = 3

local function say(text, timeout)
    local message = require("ui/widget/infomessage"):new{ text = text, timeout = timeout }
    UIManager:show(message)
    return message
end

-- What the page, its row in the hub and its search are called; nil for a group
-- that shares nothing
local function wordsFor(group)
    local BookGroups = groups()
    if not BookGroups.sharesKnowledge(group) then return nil end
    if BookGroups.isOrdered(group) then
        return { page = _("Series X-Ray"), row = _("Series X-Ray…"), search = _("Search the series") }
    end
    return { page = _("Project X-Ray"), row = _("Project X-Ray…"), search = _("Search the project") }
end

--- The Group Hub's row that opens the page; nil where there is none.
--- @param group table
--- @return string|nil
function SeriesPage.rowLabel(group)
    local words = #(group.books or {}) > 0 and wordsFor(group)
    return words and words.row or nil
end

local function features(page)
    return page.plugin.settings and page.plugin.settings:readSetting("features") or {}
end

-- ---------------------------------------------------------------- what is read
-- The books' X-Rays: whether anything in them changed since they were last
-- read, nil when the group is gone
local function read(page)
    local group = groups().byId(page.group_id)
    if not group then return nil end
    local view = SeriesXray.booksInView(group, page.anchor, page.reveal)
    if page.view and page.view.stamp == view.stamp then return false end
    page.view = view
    page.kinds = SeriesXray.join(view.books, SeriesXray.neverPairs(view.books))
    return true
end

-- The first reading, with a word before it where it takes a while
local function readFirst(page, group)
    local ActionCache = require("koassistant.artifacts.action_cache")
    -- (of a series no further than the book that would be offered next)
    local last = groups().isOrdered(group) and groups().positionOf(group, page.anchor) + 1 or #group.books
    local unread = 0
    for i = 1, math.min(last, #group.books) do
        local file = group.books[i]
        if ActionCache.xrayReach(file) ~= false and not ActionCache.isXrayParsed(file) then unread = unread + 1 end
    end
    local notice
    if unread >= SAY_READING then
        notice = say(_("Reading the X-Rays…"))
        UIManager:forceRePaint()
    end
    read(page)
    if notice then UIManager:close(notice) end
end

-- Whether a book's own X-Ray, opened from here and closed again, was changed
-- there: asked when what lay under it is painted again
local function changedThere(page)
    if not page.away or browser().menu then return false end
    page.away = nil
    return read(page) == true
end

local draw, redraw, show -- the list, below

-- ---------------------------------------------------------------- the texts over the list
local function closeText()
    if SeriesPage._window then SeriesPage._window:onClose() end
end

-- A page of text over the list; `again` opens it anew where the X-Rays changed
-- under it
local function showText(page, opts, again)
    opts.plugin, opts.ui, opts.configuration = page.plugin, page.ui, page.plugin.configuration
    opts.file, opts.book_title = page.anchor, groups().displayTitle(page.anchor)
    opts.after_settings = function()
        if redraw(page) then closeText() again() end
    end
    opts.on_open = function(window)
        SeriesPage._window = window
        local paint = window.paintTo
        window.paintTo = function(...)
            if changedThere(page) then
                UIManager:nextTick(function() draw(page, true) closeText() again() end)
            end
            return paint(...)
        end
        local gone = window.onCloseWidget
        window.onCloseWidget = function(self)
            if SeriesPage._window == self then SeriesPage._window = nil end
            if gone then return gone(self) end
        end
    end
    require("koassistant.xray.xray_page").show(opts)
end

-- A book's own X-Ray at one of its entries, over everything here: closing it
-- comes back
local function openInBook(page, part)
    local XrayBrowser = browser()
    local book = page.view.books[part.book]
    if XrayBrowser.menu then UIManager:close(XrayBrowser.menu) end
    XrayBrowser._pending_navigate_to = {
        category_key = part.category_key, item_name = part.name,
        item_aliases = parser().otherNames(part.item), book_file = book.file, fallback = true,
    }
    page.away = true
    page.plugin:showCacheViewer({ name = _("X-Ray"), key = "_xray_cache", data = book.entry,
        book_title = book.title, file = book.file })
end

-- The button that leads from an entry to a book's X-Ray: the one book's, or a
-- list of those that have it, hanging from the button. A book that is gone has
-- none to open: nil when no other knows the entry.
local function openButton(page, row)
    local shortName, view = groups().shortName, page.view
    local parts = {}
    for _idx, part in ipairs(row.parts) do
        if not view.books[part.book].gone then parts[#parts + 1] = part end
    end
    if #parts == 0 then return nil end
    if #parts == 1 then
        local part = parts[1]
        return { text = T(_("Open in %1's X-Ray"), shortName(view.books[part.book].title)),
            callback = function() openInBook(page, part) end }
    end
    return { id = "open_in", text = _("Open in a book's X-Ray…"), callback = function()
        local dialog
        local buttons = {}
        for i, part in ipairs(parts) do
            buttons[i] = { {
                text = shortName(SeriesXray.bookName(view.books[part.book], view.ordered)), align = "left",
                callback = function()
                    UIManager:close(dialog)
                    openInBook(page, part)
                end,
            } }
        end
        dialog = require("ui/widget/buttondialog"):new{
            buttons = buttons,
            shrink_unneeded_width = true,
            anchor = function()
                local window = SeriesPage._window
                local button = window and window.button_table and window.button_table:getButtonById("open_in")
                if button then return button.dimen, true end
            end,
        }
        UIManager:show(dialog)
    end }
end

-- The page of one of the entries the list shows
local function showEntry(page, index)
    local rows, label = page.rows, page.rows_label
    local row = rows[index]
    if not row then return end
    local function go(to)
        return function()
            closeText()
            showEntry(page, to)
        end
    end
    local nav = { { text = browser().backText(label), callback = closeText } }
    local prev, next_one
    if #rows > 1 then
        prev, next_one = go(index > 1 and index - 1 or #rows), go(index < #rows and index + 1 or 1)
        nav[2], nav[3] = { text = "◀", callback = prev }, { text = "▶", callback = next_one }
    end
    local open = openButton(page, row)
    showText(page, {
        title = browser().pageTitle(label, index, #rows),
        blocks = SeriesXray.entryBlocks(row, page.view),
        buttons = open and { { open }, nav } or { nav },
        prev = prev, next = next_one,
        -- (texts of several books: words selected in them go alone)
        describe = function()
            return { kind = "xray", entry = { name = row.name, category = label, several = true } }
        end,
    }, function()
        for i, now in ipairs(page.rows or {}) do
            if now.name == row.name then return showEntry(page, i) end
        end
    end)
end

-- Where each book stands
local function showStatus(page)
    local blocks = SeriesXray.statusBlocks(page.view)
    if #blocks == 0 then return end
    showText(page, {
        title = _("Current State"),
        blocks = blocks,
        buttons = { {
            { text = browser().backText(page.words.page), callback = closeText },
            { text = "⇱", id = "top", callback = function() SeriesPage._window:scrollToEdge(false) end },
            { text = "⇲", id = "bottom", callback = function() SeriesPage._window:scrollToEdge(true) end },
        } },
        describe = function()
            return { kind = "xray", entry = { name = _("Current State"), status = true, several = true } }
        end,
    }, function() showStatus(page) end)
end

-- ---------------------------------------------------------------- the list's levels
-- One row for each entry, the way every list of X-Ray entries has it
local function entryRow(page, index, r, described)
    r.names_label = not described and browser().fitSourceTitle(r.name, r.label) or nil
    local row = browser().resultRow(r, described)
    row.callback = function() showEntry(page, index) end
    return row
end

local function askSearch(page)
    local input
    input = require("ui/widget/inputdialog"):new{
        title = page.words.search,
        input_hint = _("Name, term, description..."),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(input) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local query = input:getInputText()
                UIManager:close(input)
                if not query or not query:find("%S") then return end
                if #SeriesXray.search(page.kinds, query) == 0 and not page.view.next then
                    say(T(_("No results for \"%1\"."), query), 3)
                    return
                end
                -- (a search from a search's results takes their place)
                if page.levels[#page.levels].query then
                    table.remove(page.levels)
                    table.remove(page.menu.paths)
                end
                show(page, { query = query })
            end },
        } },
    }
    UIManager:show(input)
    input:onShowKeyboard()
end

-- The row that offers the next book the series holds back (a project's books
-- have no number)
local function addNextBook(page, items)
    local held = page.view.next
    if not held then return end
    local title = groups().shortName(held.title)
    items[#items + 1] = {
        text = page.view.ordered and T(_("Include Book %1: %2…"), held.number, title) or T(_("Include %1…"), title),
        mandatory = _("may contain spoilers"),
        callback = function()
            groupsUI().confirmLaterVolume(held.title, function()
                page.reveal = page.reveal + 1
                redraw(page)
            end, true)
        end,
    }
end

-- The books in reach that have no X-Ray of their own here: a row for those
-- that never had one, and one for those whose file is gone, their X-Ray with it
-- (of which the page has what the others keep)
local function addBare(page, items)
    local none, gone, kept = {}, {}, {}
    for _idx, book in ipairs(page.view.books) do
        if book.gone then kept[book.file] = book.title end
    end
    for _idx, file in ipairs(page.view.bare) do
        local titles = groups().fileExists(file) and none or gone
        titles[#titles + 1] = kept[file] or groups().displayTitle(file)
    end
    local function add(titles, row, rows, one, several)
        if #titles == 0 then return end
        items[#items + 1] = {
            text = #titles == 1 and T(row, titles[1]) or T(rows, #titles),
            dim = true,
            callback = function()
                say(#titles == 1 and T(one, titles[1]) or several .. "\n\n" .. table.concat(titles, "\n"))
            end,
        }
    end
    local made = " " .. _("An X-Ray is built while its book is open.")
    add(none, _("No X-Ray yet: %1"), _("No X-Ray yet: %1 books"),
        _("%1 has no X-Ray yet, so nothing of it is shown here.") .. made,
        _("These books have no X-Ray yet, so nothing of them is shown here.") .. made)
    add(gone, _("Missing: %1"), _("Missing: %1 books"),
        next(kept) and _("The file of %1 is not on the device, so its X-Ray cannot be read. What the other books' X-Rays keep of it is shown here: its entries, but no events and no Current State.")
            or _("The file of %1 is not on the device, so its X-Ray cannot be read, and the other books' X-Rays keep nothing of it."),
        next(kept) and _("The files of these books are not on the device, so their X-Rays cannot be read. What the other books' X-Rays keep of them is shown here: their entries, but no events and no Current State.")
            or _("The files of these books are not on the device, so their X-Rays cannot be read, and the other books' X-Rays keep nothing of them."))
end

-- Each level gives its title and its rows; one that lists entries also gives
-- those and what the list is called, for their pages
local function rootLevel(page)
    local items, em = {}, page.enable_emoji
    for _idx, kind in ipairs(page.kinds) do
        items[#items + 1] = {
            text = Constants.getEmojiText(browser().categorySign(kind.category_key), kind.label, em),
            mandatory = tostring(#kind.rows),
            callback = function() show(page, { kind = kind.key }) end,
        }
    end
    local _blocks, count = SeriesXray.statusBlocks(page.view)
    if count > 0 then
        items[#items + 1] = {
            text = Constants.getEmojiText(browser().categorySign("current_state"), _("Current State"), em),
            mandatory = count == 1 and _("1 book") or T(_("%1 books"), count),
            callback = function() showStatus(page) end,
        }
    end
    if #items > 0 then
        items[#items].separator = true
        items[#items + 1] = {
            text = Constants.getEmojiText("🔍", page.words.search .. "…", em),
            callback = function() askSearch(page) end,
        }
    end
    addBare(page, items)
    addNextBook(page, items)
    return page.group_name, items
end

local function kindLevel(page, level, described)
    local kind
    for _idx, k in ipairs(page.kinds) do if k.key == level.kind then kind = k end end
    if not kind then return nil end
    local items, view, book = {}, page.view, nil
    for i, row in ipairs(kind.rows) do
        if kind.event then
            if row.parts[1].book ~= book then
                book = row.parts[1].book
                items[#items + 1] = browser().headingRow(SeriesXray.bookTitle(view.books[book], view.ordered), true)
            end
            local item = browser().eventRow(row.item, row.category_key,
                parser().getItemSecondary(row.item, row.category_key))
            item.callback = function() showEntry(page, i) end
            items[#items + 1] = item
        else
            items[#items + 1] = entryRow(page, i, { name = row.name, item = row.item,
                category_key = row.category_key, label = SeriesXray.booksLabel(row, view) }, described)
        end
    end
    return kind.label .. " (" .. #kind.rows .. ")", items, kind.rows, kind.label, kind.event and kind.category_key
end

local function searchLevel(page, level, described)
    local hits, holds = SeriesXray.search(page.kinds, level.query)
    local items, rows = {}, {}
    for i, hit in ipairs(hits) do
        rows[i] = hit.row
        items[i] = entryRow(page, i, {
            name = hit.row.name, item = hit.item, category_key = hit.category_key,
            label = SeriesXray.booksLabel(hit.row, page.view), match_field = hit.match_field, holds = holds,
        }, described)
    end
    if #hits == 0 then
        items[1] = { text = _("Nothing in these books"), dim = true, callback = function() end }
    end
    addNextBook(page, items)
    return T(_("Results for \"%1\" (%2)"), level.query, #hits), items, rows, _("Search results")
end

-- What the first level says under the group's name: which of its books are in
local function booksLine(page)
    local view, numbers = page.view, {}
    for i, book in ipairs(view.books) do numbers[i] = book.number end
    if #numbers == 0 then return page.words.page end
    local which
    if not view.ordered then
        which = T(_("%1 of %2 books"), #numbers, view.total)
    elseif #numbers == 1 then
        which = T(_("Book %1 of %2"), numbers[1], view.total)
    else
        which = T(_("Books %1 of %2"), SeriesXray.numbers(numbers), view.total)
    end
    return page.words.page .. " \u{00B7} " .. which
end

-- The level the reader is on: its title, the line under it, its rows, and the
-- look of their second lines (the browser's listLook; nil where they have
-- none). A kind that is gone (the only X-Ray that had it was deleted
-- meanwhile) leads up.
local function build(page)
    local described = browser().describedRows(features(page))
    while true do
        local level = page.levels[#page.levels]
        local title, items, rows, label, events
        if level.kind then
            title, items, rows, label, events = kindLevel(page, level, described)
        elseif level.query then
            title, items, rows, label = searchLevel(page, level, described)
        else
            title, items = rootLevel(page)
        end
        if title then
            page.rows, page.rows_label = rows, label
            return title, #page.levels == 1 and booksLine(page) or page.group_name .. " \u{00B7} " .. page.words.page,
                items, rows and browser().listLook(features(page), events) or nil
        end
        table.remove(page.levels)
        table.remove(page.menu.paths)
    end
end

-- The list shows the level it is on, at the page of it the reader was on
-- (`stay` = the one on the screen now)
draw = function(page, stay)
    local menu = page.menu
    if stay then page.levels[#page.levels].at = menu.page end
    local title, subtitle, items, look = build(page)
    page.lines, menu.list_rows_look = look ~= nil, look
    menu.items_per_page = page.plain_rows
    menu:_recalculateDimen()
    if look then menu.items_per_page = menu:rows_for_height() end
    menu.page = page.levels[#page.levels].at or 1
    menu:switchItemTable(title, items, -1, nil, subtitle)
end

-- A level deeper
show = function(page, level)
    page.levels[#page.levels].at = page.menu.page
    page.levels[#page.levels + 1] = level
    table.insert(page.menu.paths, true)
    draw(page)
end

local function up(page)
    if #page.levels > 1 then
        table.remove(page.levels)
        table.remove(page.menu.paths)
        return draw(page)
    end
    UIManager:close(page.menu)
    if not require("koassistant.books.group_page")._menu then
        groupsUI().showGroup(page.group_id, { plugin = page.plugin, ui = page.ui })
    end
end

-- A setting or a confirm changed what there is to show: the list again.
-- Returns whether the X-Rays are others than before.
redraw = function(page)
    if SeriesPage._menu ~= page.menu then return false end
    local changed = read(page)
    if changed == nil then
        SeriesPage.close()
        return false
    end
    draw(page, true)
    return changed
end

--- Close the page, and the page of text over it.
function SeriesPage.close()
    closeText()
    if SeriesPage._menu then UIManager:close(SeriesPage._menu) end
end

--- Open the page over whatever is on the screen.
--- @param opts table { group_id, plugin, ui (the reader or the file browser),
---   enable_emoji }
function SeriesPage.show(opts)
    local group = groups().byId(opts.group_id)
    if not group or not SeriesPage.rowLabel(group) then return end
    SeriesPage.close()
    local plugin, ui = opts.plugin, opts.ui
    -- An imported story guide says what its reader may see now, not then
    require("koassistant.xray.story_guide_import").settle(plugin)
    local page = {
        group_id = opts.group_id, plugin = plugin, ui = ui, enable_emoji = opts.enable_emoji,
        group_name = groupsUI().displayName(group), words = wordsFor(group),
        levels = { {} }, reveal = 0,
        anchor = SeriesXray.anchorOf(group, ui and ui.document and ui.document.file,
            function(file) return plugin:_xrayReaderPosition(file) end),
    }
    readFirst(page, group)
    logger.dbg("KOAssistant SeriesXray: open,", #page.view.books, "of", page.view.total, "books")
    if #page.view.books == 0 and not page.view.next then
        local there = false
        for _idx, file in ipairs(group.books) do there = there or groups().fileExists(file) end
        say(there and _("None of these books has an X-Ray yet. Build one in any of them, and what it holds shows here.")
            or _("The files of these books are not on the device, so their X-Rays cannot be read."))
        return
    end
    local title, subtitle, items = build(page)
    local menu
    menu = Menu:new{
        title = title,
        subtitle = subtitle,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            require("koassistant.ui.icon_menu").show(menu, {
                { text = page.words.search .. "…", enabled = #page.kinds > 0,
                    callback = function() askSearch(page) end },
                { text = _("X-Ray Settings…"), callback = function()
                    plugin:showFeaturePanel("xray_settings_menu",
                        { file = page.anchor, on_close = function() redraw(page) end })
                end },
            }, plugin)
        end,
        onReturn = function() up(page) end,
        -- NOTE: no close_callback: Menu calls it after every tap on a row
    }
    page.menu, page.plain_rows = menu, menu.items_per_page
    -- Rows with a second line are fewer to a page, on a turned screen too
    local ListRows, plain = require("koassistant.ui.list_rows"), menu.perpage
    menu.rows_for_height = function(self) return page.lines and ListRows.perPage(self, plain) or nil end
    ListRows.install(menu)
    -- (the arrow that leads up is alive on the first level too)
    table.insert(menu.paths, true)
    menu:updatePageInfo()
    local gone = menu.onCloseWidget
    menu.onCloseWidget = function(self)
        if SeriesPage._menu == self then SeriesPage._menu = nil end
        if gone then return gone(self) end
    end
    local paint = menu.paintTo
    menu.paintTo = function(...)
        if changedThere(page) then draw(page, true) end
        return paint(...)
    end
    SeriesPage._menu = menu
    UIManager:show(menu)
end

return SeriesPage
