--[[--
KOAssistant Generated Images gallery (PR #96; thumbnails, Regenerate and
the books list: image round S7).

Pictures made by koassistant/images/image_generator.lua live in
data_dir/koassistant_images with their thumbnails (thumbnails/) and the
images index (book, prompt, provenance, who drew it, the kinds of the
reader's data its prompt carries). show() opens on a list when the pictures
come from more than one place (All images, each book with the newest
picture first, Without a book), else on the pictures themselves: a grid of
thumbnails (koassistant/images/image_grid.lua; a device without a
touchscreen keeps the list of names). Tap = the picture on the whole screen,
the others of the set before and after it (B881: koassistant/images/
image_view.lua; closing it leaves the grid on the page of the picture shown
last); hold = who drew it and its prompt, with a dial that says how
Regenerate draws (B880: as the picture was made, as it was made but by
another image provider, or with the settings now;
ImageGenerator.regenerateWays), Regenerate (beside the old picture, or in
its place), Edit prompt…, Image settings… (koassistant/images/
image_options.lua: the settings rows, then Regenerate with those settings;
S9) and Delete image…; ☰ = the order (B881: newest first, or as in the
book), People and things… (a book's pictures by who and what of its X-Ray they
show) and Styles…, each a page of tiles that lead to sets (showTiles); New
picture… (from the reader's own words, for the book whose pictures these are
or for none: AskGPT:newPicture, B965) and delete all of the set shown; on the
gallery's first page also the rows that lead to the plugin's other lists
(IconMenu.places). Thumbnails the grid lacks are made when their page is first
shown.

show(opts): opts.book_file (+ opts.book_title for the title) = that book's
pictures (the per-book entry points). showNew(name, ...) = a picture just made,
on the whole screen, its book's others behind it.
]]

local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Screen = Device.screen
local lfs = require("libs/libkoreader-lfs")
local ImageGenerator = require("koassistant.images.image_generator")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ImageBrowser = {}

-- The file types the generator saves
local IMAGE_EXTENSIONS = { png = true, jpg = true, jpeg = true, webp = true }

-- Pictures whose thumbnail could not be made this session (not retried)
local no_thumb = {}

--- Every picture in the images folder, newest first.
local function listImages()
    local dir = ImageGenerator.getImagesDir()
    local files = {}
    if not lfs.attributes(dir, "mode") then return files end
    for entry in lfs.dir(dir) do
        local ext = entry:match("%.(%w+)$")
        if ext and IMAGE_EXTENSIONS[ext:lower()] then
            local path = dir .. "/" .. entry
            local attr = lfs.attributes(path)
            if attr and attr.mode == "file" then
                files[#files + 1] = {
                    name = entry,
                    path = path,
                    mtime = attr.modification or 0,
                    size = attr.size or 0,
                }
            end
        end
    end
    table.sort(files, function(a, b) return a.mtime > b.mtime end)
    return files
end

local function bookOf(index, name)
    local ie = index[name]
    return type(ie) == "table" and type(ie.book_file) == "string" and ie.book_file or nil
end

--- The places the pictures come from: All images first, then each book (the
--- one with the newest picture first), then Without a book. files = newest
--- first, index = the images index. Pure.
--- @return table { { key = "all" | book_file | "none", title, files }, ... }
function ImageBrowser.groups(files, index)
    local by_book, order, none = {}, {}, {}
    for _idx, f in ipairs(files) do
        local book = bookOf(index, f.name)
        if book then
            local g = by_book[book]
            if not g then
                g = { key = book, files = {} }
                by_book[book] = g
                order[#order + 1] = book
            end
            local title = index[f.name].book_title
            if not g.title and type(title) == "string" and title ~= "" then g.title = title end
            g.files[#g.files + 1] = f
        else
            none[#none + 1] = f
        end
    end
    local out = { { key = "all", title = _("All images"), files = files } }
    for _idx, book in ipairs(order) do
        local g = by_book[book]
        g.title = g.title or book:match("([^/]+)$") or book
        out[#out + 1] = g
    end
    if #none > 0 then
        out[#out + 1] = { key = "none", title = _("Without a book"), files = none }
    end
    return out
end

--- The pictures in their book's order (B881): the books as groups() lists
--- them (the one with the newest picture first), a book's pictures by how far
--- into it they belong (`place` on the record), then those that say nothing of
--- it, then the ones without a book. Of one place, and of none: the newest
--- first. files = newest first. Pure.
function ImageBrowser.inBookOrder(files, index)
    local rank, books, rows = {}, 0, {}
    for i, f in ipairs(files) do
        local book = bookOf(index, f.name)
        if book and not rank[book] then
            books = books + 1
            rank[book] = books
        end
        local place = book and index[f.name].place
        rows[i] = {
            file = f, at = i, book = book and rank[book] or math.huge,
            share = type(place) == "table" and tonumber(place.share) or math.huge,
        }
    end
    table.sort(rows, function(a, b)
        if a.book ~= b.book then return a.book < b.book end
        if a.share ~= b.share then return a.share < b.share end
        return a.at < b.at
    end)
    local out = {}
    for i, row in ipairs(rows) do out[i] = row.file end
    return out
end

-- How a picture is drawn, in the pickers' words: its layout, its look, or
-- { false } when its record says nothing of either
local function looksOf(index, name)
    local rec = index[name]
    local layout, look = require("koassistant.images.prompt_writer").lookParts(type(rec) == "table" and rec.style or nil)
    local out = { layout }
    out[#out + 1] = look
    if #out == 0 then out[1] = false end
    return out
end

--- The styles pictures are drawn in (B881): { { look = its words, or false for
--- the pictures without one, files }, ... }, the most pictures first, the ones
--- without a style last. A storyboard in watercolor is among the storyboards
--- and among the watercolors. files = newest first. Pure.
function ImageBrowser.styles(files, index)
    local by, out = {}, {}
    for _idx, f in ipairs(files) do
        for _idx2, look in ipairs(looksOf(index, f.name)) do
            if not by[look] then
                by[look] = { look = look, files = {} }
                out[#out + 1] = by[look]
            end
            table.insert(by[look].files, f)
        end
    end
    table.sort(out, function(a, b)
        if not a.look or not b.look then return a.look ~= false and b.look == false end
        if #a.files ~= #b.files then return #a.files > #b.files end
        return a.look < b.look
    end)
    return out
end

--- How many pictures the gallery's All images shows (Browse by type's count).
function ImageBrowser.count()
    return #listImages()
end

--- The pictures of one place (a groups() key), of one X-Ray entry (B486: a
--- table key { book, names, others, main, named }, ImageGenerator.picturesOf's),
--- or of one style in a place ({ within = its key, look }, styles()').
local function filesOf(key, files, index)
    if key == "all" then return files end
    local out = {}
    if type(key) == "table" and key.within then
        for _idx, f in ipairs(filesOf(key.within, files, index)) do
            for _idx2, look in ipairs(looksOf(index, f.name)) do
                if look == key.look then out[#out + 1] = f end
            end
        end
        return out
    end
    if type(key) == "table" then
        local wanted = {}
        for _idx, name in ipairs(ImageGenerator.picturesOf(key.book, key.names, key.others, key.main, index, key.named)) do
            wanted[name] = true
        end
        for _idx, f in ipairs(files) do
            if wanted[f.name] then out[#out + 1] = f end
        end
        return out
    end
    for _idx, f in ipairs(files) do
        local book = bookOf(index, f.name)
        if (key == "none" and not book) or (key ~= "none" and book == key) then
            out[#out + 1] = f
        end
    end
    return out
end

-- A recorded Shape or Detail in the words of its Settings row (the schema's
-- own options: one copy of the names)
local function optionLabel(id, value)
    if type(value) ~= "string" then return nil end
    local item = require("koassistant.ui.settings_schema"):getItemById(id)
    for _idx, o in ipairs(item and item.options or {}) do
        if o.value == value then return o.text end
    end
    return nil
end

--- What the hold view shows for an index entry: who drew the picture when
--- the index knows, the Shape and Detail it was drawn in where the picture
--- keeps them (B880: what "as it was made" draws again), the provenance
--- line, then the prompt sent. Pure.
function ImageBrowser.holdText(entry)
    local shown = ImageGenerator.promptShown(entry.prompt,
        type(entry.provenance) == "string" and entry.provenance or nil)
    if type(entry.provider) ~= "string" then return shown end
    -- a custom provider by the name recorded with the picture (B845)
    local who = (type(entry.provider_name) == "string" and entry.provider_name ~= "") and entry.provider_name
        or ImageGenerator.providerName(entry.provider)
    if type(entry.model) == "string" and entry.model ~= "" then who = who .. " / " .. entry.model end
    local lines = { T(_("Drawn by %1."), who) }
    local look = {}
    local shape = optionLabel("image_gen_shape", entry.shape)
    if shape then look[#look + 1] = T(_("Shape: %1"), shape) end
    local detail = optionLabel("image_gen_detail", entry.detail)
    if detail then look[#look + 1] = T(_("Detail: %1"), detail) end
    if #look > 0 then lines[#lines + 1] = table.concat(look, " · ") end
    return table.concat(lines, "\n") .. "\n" .. shown
end

-- What stands behind the view's triangle of the prompt: its start (the whole
-- of it is on the picture's Info), so that the text leaves the picture room
local PROMPT_SHOWN = 400

--- What the full-screen view says of a picture (image_view.lua): what it is of
--- on one line (the passage as the book has it, the entry's name, the reader's
--- words; the file's name for a picture with no record), and under it where it
--- is from and how it is drawn: the book in a set of several books'
--- (`with_book`), how far into the book, the style. Behind the triangle the
--- whole passage, then who wrote the prompt and the prompt. Pure.
--- @return table { title, line, passage, more }
function ImageBrowser.said(item, with_book)
    local entry = item.entry or {}
    local utf8Head = require("koassistant.request.scope_resolver").utf8Head
    local passage = type(entry.description) == "string" and entry.description:match("^%s*(.-)%s*$") or ""
    if passage == "" then
        passage = item.label
    elseif #entry.description > 296 then
        passage = passage .. "…"  -- (the record holds its first 300 bytes)
    end
    local parts = {}
    if with_book and type(entry.book_title) == "string" and entry.book_title ~= "" then
        parts[#parts + 1] = require("koassistant.books.book_groups").shortName(entry.book_title, 30)
    end
    local share = type(entry.place) == "table" and tonumber(entry.place.share)
    if share then parts[#parts + 1] = string.format("%d%%", math.floor(share * 100 + 0.5)) end
    parts[#parts + 1] = require("koassistant.images.prompt_writer").recordedLook(entry.style)
    local more
    if type(entry.prompt) == "string" and entry.prompt ~= "" then
        more = ImageGenerator.promptShown(entry.prompt, type(entry.provenance) == "string" and entry.provenance or nil)
        if #more > PROMPT_SHOWN then more = utf8Head(more, PROMPT_SHOWN) .. "…" end
    end
    return {
        title = (passage:gsub("%s+", " ")),
        line = #parts > 0 and table.concat(parts, " · ") or nil,
        passage = passage,
        more = more,
    }
end

-- The full-screen view that is open (image_view.lua): a picture drawn again
-- from it comes into it
local open_view

-- The plugin instance: the reader's when a book is open, else the file
-- browser's (its configuration and settings make a regenerate's request)
local function pluginInstance()
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI.instance and ReaderUI.instance.koassistant then return ReaderUI.instance.koassistant end
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance and FileManager.instance.koassistant then return FileManager.instance.koassistant end
    return nil
end

-- The reader's UI when it has this book open (the privacy screen a question
-- opens from More… edits the live book)
local function readerFor(book_file)
    if not book_file then return nil end
    local ReaderUI = require("apps/reader/readerui")
    local r = ReaderUI.instance
    if r and r.document and r.document.file == book_file then return r end
    return nil
end

-- Whether the pictures stand as in their books (☰, Order: one choice for the
-- whole gallery)
local function byBook()
    local plugin = pluginInstance()
    local features = plugin and plugin.settings and plugin.settings:readSetting("features")
    return type(features) == "table" and features.image_gallery_order == "book"
end

-- A picture's thumbnail, nil while it has none
local function thumbOf(name)
    local path = ImageGenerator.thumbnailPath(name)
    return lfs.attributes(path, "mode") == "file" and path or nil
end

-- Thumbnails a page of the grid lacks are made before it is built (once per
-- picture; a failure shows the placeholder and is not tried again this session)
local function ensureThumbnails(page_items)
    local missing = {}
    for _idx, item in ipairs(page_items) do
        if not item.thumb and not no_thumb[item.name] then missing[#missing + 1] = item end
    end
    if #missing == 0 then return end
    local note = InfoMessage:new{ text = _("Making previews…") }
    UIManager:show(note)
    UIManager:forceRePaint()
    for _idx, item in ipairs(missing) do
        if ImageGenerator.makeThumbnail(item.name) then
            item.thumb = ImageGenerator.thumbnailPath(item.name)
        else
            no_thumb[item.name] = true
        end
    end
    UIManager:close(note)
end

--- A page of tiles that each lead to a set (B881: who and what is in a book's
--- pictures, the styles they are drawn in): a tile is the set's newest picture
--- over its name and how many there are; a list of the names on a device
--- without a touchscreen.
--- @param titleFor function (n) -> the page's title
--- @param tiles function -> { { label, count, name = the picture's file,
---   open = function(on_close) }, ... }; asked again when a picture was made
---   or deleted in a set opened from here
--- @param on_close function runs when the page closes
--- @return boolean false when there is no tile (nothing is shown)
local function showTiles(titleFor, tiles, on_close)
    local page
    local function closed()
        page = nil
        on_close()
    end
    local function menu() require("koassistant.ui.icon_menu").show(page, {}, pluginInstance()) end
    local function tilesNow()
        local out = tiles()
        for _idx, tile in ipairs(out) do tile.thumb = thumbOf(tile.name) end
        return out
    end
    -- (how many pictures there are and which is the newest: it says whether
    -- one was made or deleted since)
    local function state()
        local files = listImages()
        return #files .. (files[1] and files[1].name or "")
    end
    local refresh  -- (defined with each view)
    local function open(tile)
        local before = state()
        tile.open(function() if page and state() ~= before then refresh(tilesNow()) end end)
    end
    local function shut()
        UIManager:close(page)
        closed()
    end
    local now = tilesNow()
    if #now == 0 then return false end
    if Device:isTouchDevice() then
        page = require("koassistant.images.image_grid"):new{
            title = titleFor(#now),
            items = now,
            on_tap = open,
            on_menu = menu,
            on_close = closed,
            before_page = ensureThumbnails,
        }
        refresh = function(list)
            if #list == 0 then return shut() end
            page.title_bar:setTitle(titleFor(#list), true)
            page:setItems(list)
        end
        UIManager:show(page)
        return true
    end
    local function rows(list)
        local out = {}
        for _idx, tile in ipairs(list) do
            out[#out + 1] = { text = tile.label, mandatory = tostring(tile.count), callback = function() open(tile) end }
        end
        return out
    end
    page = Menu:new{
        title = titleFor(#now),
        item_table = rows(now),
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = menu,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        close_callback = closed,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    refresh = function(list)
        if #list == 0 then return shut() end
        page:switchItemTable(titleFor(#list), rows(list), ((page.page or 1) - 1) * (page.perpage or 1) + 1)
    end
    UIManager:show(page)
    return true
end

--- The people a picture shows whose look can be kept from it (B883): the
--- people of its book's own X-Ray among the entries on its record, while the
--- book is on the device. Each { name, item, category_key, data }.
function ImageBrowser.lookPeople(entry)
    local out = {}
    local file = type(entry) == "table" and type(entry.book_file) == "string" and entry.book_file or nil
    if not (file and type(entry.entries) == "table" and ImageGenerator.bookThere(file)) then return out end
    local xray = require("koassistant.artifacts.action_cache").parsedXrayFor(file)
    if not xray then return out end
    local isPerson = require("koassistant.images.prompt_writer").isPerson
    local seen = {}
    for _idx, name in ipairs(entry.entries) do
        local item, category_key = ImageGenerator.entryNamed(xray.data, name)
        if item and isPerson(category_key) and not seen[item] then
            seen[item] = true
            out[#out + 1] = { name = require("koassistant.xray.xray_parser").getItemName(item, category_key),
                item = item, category_key = category_key, data = xray.data }
        end
    end
    return out
end

--- The prompt in an editor; on_ok(text) draws it. way_text = how it will be
--- drawn, in the words of the hold view's dial (the editor covers the dial).
local function editPrompt(prompt, way_text, on_ok)
    local InputDialog = require("ui/widget/inputdialog")
    local description = _("The picture is drawn from this text as it stands. Your edit is saved with the new picture; this one stays.")
    if way_text then description = description .. "\n\n" .. T(_("%1: %2"), _("Draw"), way_text) end
    local dialog
    dialog = InputDialog:new{
        title = _("Edit prompt"),
        description = description,
        input = prompt or "",
        allow_newline = true,
        -- only text_height sizes an InputDialog
        text_height = Screen:scaleBySize(300),
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = _("Regenerate"),
                callback = function()
                    local text = dialog:getInputText()
                    UIManager:close(dialog)
                    if type(text) == "string" and text:match("%S") then on_ok(text) end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- An X-Ray entry's set, from what its page or shownIn hands over
local function entryKey(e)
    return { book = e.book_file, names = e.names, others = e.others, main = e.main, named = e.named }
end

--- One place's pictures on screen. set = { key, title, first, only, several };
--- on_close runs when it closes (the books list recounts). set.first = it is
--- the gallery's own first page (every picture is in one place): its ☰ leads
--- to the plugin's other lists; set.only = the book they are all of. several =
--- the pictures are of more books than one. new = { name, image }: no grid, the
--- full-screen view alone, on a picture just made (image = it, decoded; nil =
--- its file is read).
local function showSet(set, on_close, new)
    local view  -- the grid, or the list of names
    local full  -- the full-screen view over it, while it is open
    local touch = Device:isTouchDevice()
    -- a book's own set: its file
    local book = type(set.key) == "string" and set.key ~= "all" and set.key ~= "none" and set.key or nil

    local function titleFor(n)
        if type(set.key) == "table" and not set.key.within then return T(_("Pictures of %1 (%2)"), set.title, n) end
        if set.key == "all" then return T(_("Generated Images (%1)"), n) end
        if set.key == "none" then return T(_("Generated Images: without a book (%1)"), n) end
        return T(_("Generated Images: %1 (%2)"), set.title, n)
    end

    local function itemsNow()
        local index = ImageGenerator.readIndex()
        local files = filesOf(set.key, listImages(), index)
        if byBook() then files = ImageBrowser.inBookOrder(files, index) end
        local out = {}
        for _idx, f in ipairs(files) do
            local entry = index[f.name]
            local display = f.name:gsub("%.%w+$", "")
            local label = ImageGenerator.subjectFromName(f.name)
            out[#out + 1] = {
                name = f.name,
                path = f.path,
                size = f.size,
                entry = type(entry) == "table" and entry or nil,
                display = display,
                label = label ~= "" and label or display,
                thumb = thumbOf(f.name),
            }
        end
        return out
    end

    local reload  -- after a deletion or a new picture (defined below)

    local function confirmDelete(item, also_close)
        UIManager:show(ConfirmBox:new{
            text = T(_("Delete this image?\n\n%1"), item.display),
            ok_text = _("Delete"),
            ok_callback = function()
                ImageGenerator.deleteImages({ item.name })
                if also_close then UIManager:close(also_close) end
                reload()
            end,
        })
    end

    -- way = one of ImageGenerator.regenerateWays' (B880): as the picture was
    -- made, as it was made but by another image provider, or (its "now", and
    -- no way at all) with the settings now
    local function regenerate(item, prompt, edited, replace, way)
        local plugin = pluginInstance()
        if not plugin then
            UIManager:show(InfoMessage:new{ text = _("Image generation is not available here.") })
            return
        end
        local book_file = item.entry and item.entry.book_file
        local kept = way ~= nil and way.id ~= "now"
        require("ui/network/manager"):runWhenConnected(function()
            if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
            ImageGenerator.regenerate({
                name = item.name, entry = item.entry, prompt = prompt, edited = edited, replace = replace,
                as_made = kept or nil, provider = kept and way.id == "other" and way.provider or nil,
                plugin = plugin, ui = readerFor(book_file),
                -- once its viewer closes, the set is on the page of the
                -- picture shown last
                on_viewer_close = function(last) reload(1, last) end,
            }, plugin.configuration, plugin.settings)
        end)
    end

    -- Hold = the prompt, scrollable (InfoMessage truncated — device
    -- 2026-08-13), with the dial that says how Regenerate draws (B880),
    -- Regenerate (beside the old picture, or in its place), Edit prompt…,
    -- Image settings… (S9: the panel, then the same two, drawn with the
    -- settings it shows) and Delete; a picture with no recorded prompt (made
    -- before the index) gets the delete confirm
    local function hasPrompt(entry)
        return entry ~= nil and type(entry.prompt) == "string" and entry.prompt ~= ""
    end
    local function onHold(item)
        local entry = item.entry
        if not hasPrompt(entry) then
            confirmDelete(item)
            return
        end
        local TextViewer = require("ui/widget/textviewer")
        local tv
        -- How the picture is drawn again (B880): its ways as the keys and the
        -- settings make them now, and the one in effect: the reader's pick on
        -- the dial while it is still among them, else a plain Regenerate's own
        local picked
        local function waysNow()
            local plugin = pluginInstance()
            if not (plugin and plugin.settings) then return {} end
            local features = plugin.settings:readSetting("features") or {}
            local ways, default = ImageGenerator.regenerateWays(entry, features,
                require("koassistant.core.config_helper").mainProvider(features), plugin.settings, plugin)
            local way = ways[default]
            for _idx, w in ipairs(ways) do
                if picked and w.id == picked.id and (w.id ~= "other" or w.provider == picked.provider) then way = w end
            end
            return ways, way
        end
        -- now = with the settings as they are, whatever the dial says (the
        -- settings panel's own buttons)
        local function again(replace, now)
            local _ways, way = waysNow()
            UIManager:close(tv)
            regenerate(item, entry.prompt, false, replace, not now and way or nil)
        end
        -- The dial, "Draw: As it was made, by OpenAI ▾": its list is the
        -- quick list every image dial opens; its words follow a pick, and the
        -- settings panel's close (the provider in effect may have changed)
        local dial
        local function dialText()
            local _ways, way = waysNow()
            return way and (T(_("%1: %2"), _("Draw"), way.text) .. " ▾") or nil
        end
        local function relabel()
            local text = dial and dialText()
            if not text then return end
            dial.text = text
            require("koassistant.ui.window_buttons").relabel(tv and tv.button_table, dial.id, text)
        end
        local dial_text = dialText()
        if dial_text then
            dial = {
                id = "draw_way",
                text = dial_text,
                callback = function()
                    local plugin = pluginInstance()
                    local ways, way = waysNow()
                    if not (plugin and way) then return end
                    local rows = {}
                    for _idx, w in ipairs(ways) do
                        rows[#rows + 1] = {
                            text = w.text,
                            checked_func = function() return w == way end,
                            callback = function()
                                picked = { id = w.id, provider = w.provider }
                                relabel()
                            end,
                        }
                    end
                    plugin:showQuickSettingsPopup(_("Draw"), rows, true)
                end,
            }
        end
        local buttons = {
            {
                { text = _("Regenerate"), callback = function() again(false) end },
                { text = _("Regenerate and replace"), callback = function() again(true) end },
            },
            {
                { text = _("Edit prompt…"), callback = function()
                    local _ways, way = waysNow()
                    editPrompt(entry.prompt, way and way.text, function(text)
                        UIManager:close(tv)
                        regenerate(item, text, true, nil, way)
                    end)
                end },
                { text = _("Image settings…"), callback = function()
                    local plugin = pluginInstance()
                    if not (plugin and plugin.settings) then
                        UIManager:show(InfoMessage:new{ text = _("Image generation is not available here.") })
                        return
                    end
                    -- over the hold view: closing it comes back here; the
                    -- provider question first when nobody can draw
                    require("koassistant.images.image_generator").providerFirst(plugin, function()
                        require("koassistant.images.image_options").show(plugin, {
                            -- a book's picture is drawn again in the book's own style
                            book = type(entry.book_file) == "string" and entry.book_file or nil,
                            ui = readerFor(entry.book_file),
                            -- the panel's own buttons draw with the settings it shows
                            actions = {
                                { text = _("Regenerate"), callback = function() again(false, true) end },
                                { text = _("Regenerate and replace"), callback = function() again(true, true) end },
                            },
                            on_close = relabel,
                        })
                    end)
                end },
            },
            {
                { text = _("Delete image…"), callback = function() confirmDelete(item, tv) end },
            },
        }
        -- Keep this look… (B883): how a person of the book looks in this
        -- picture, read from its prompt by the prompt writer's model on this
        -- tap and shown in the look's box; nothing is kept before its Save.
        -- The box and the request open over this window.
        local people = ImageBrowser.lookPeople(entry)
        if #people > 0 then
            local function keep(person)
                local plugin = pluginInstance()
                if not (plugin and plugin.settings) then
                    UIManager:show(InfoMessage:new{ text = _("Image generation is not available here.") })
                    return
                end
                local file, reader = entry.book_file, readerFor(entry.book_file)
                ImageGenerator.askLook({
                    plugin = plugin, ui = reader, file = file,
                    item = person.item, category_key = person.category_key,
                    prompt = entry.prompt, prompt_kinds = ImageGenerator.promptKinds(entry),
                    on_done = function(text)
                        require("koassistant.images.image_options").showLook(plugin, {
                            file = file, ui = reader, data = person.data, item = person.item,
                            category_key = person.category_key, text = text,
                        })
                    end,
                })
            end
            table.insert(buttons, #buttons, { {
                text = #people == 1 and T(_("Keep this look for %1…"), people[1].name) or _("Keep this look…"),
                callback = function()
                    if #people == 1 then
                        keep(people[1])
                        return
                    end
                    local ButtonDialog = require("ui/widget/buttondialog")
                    local dialog
                    local rows = {}
                    for _idx, person in ipairs(people) do
                        rows[#rows + 1] = { { text = person.name, callback = function()
                            UIManager:close(dialog)
                            keep(person)
                        end } }
                    end
                    dialog = ButtonDialog:new{ title = _("Whose look?"), buttons = rows }
                    UIManager:show(dialog)
                end,
            } })
        end
        if dial then table.insert(buttons, 1, { dial }) end
        tv = TextViewer:new{
            title = item.display,
            title_multilines = true,
            text = ImageBrowser.holdText(entry),
            -- (the prompt can hold words of a book that is not the open one)
            _koassistant_window = { kind = "viewer", title = item.display },
            add_default_buttons = true,
            buttons_table = buttons,
        }
        UIManager:show(tv)
    end

    -- The full-screen view, on one picture of the set (B881). closed(name) runs
    -- when it closes, with the picture it showed last
    local function openFull(name, closed, image)
        local under = open_view
        full = require("koassistant.images.image_view"):new{
            plugin = pluginInstance(),
            read = itemsNow,
            first = name,
            image = image,
            words = function(item) return ImageBrowser.said(item, set.several) end,
            buttons = function(v)
                return {
                    { id = "image_info", text = _("Info"),
                        enabled_func = function() return hasPrompt(v:item().entry) end,
                        callback = function() onHold(v:item()) end },
                    { id = "delete_image", text = _("Delete"), callback = function() confirmDelete(v:item()) end },
                }
            end,
            -- a picture made in the background is opened here: it no longer
            -- waits in the list of background tasks
            on_shown = function(item) require("koassistant.ui.background_tasks").opened("picture", item.name) end,
            on_close = function(last)
                full, open_view = nil, under
                closed(last)
            end,
        }
        open_view = full
        UIManager:show(full)
    end

    -- A picture just made: the view alone, and what its caller had to do once
    -- it is closed
    if new then
        reload = function() if full then full:readAgain() end end
        openFull(new.name, function(last) if on_close then on_close(last) end end, new.image)
        return
    end

    local function onTap(item)
        openFull(item.name, function(last) reload(nil, last) end)
    end

    local function deleteAll(items)
        UIManager:show(ConfirmBox:new{
            text = set.key == "all" and T(_("Delete all %1 generated images?"), #items)
                or T(_("Delete these %1 images?"), #items),
            ok_text = _("Delete all"),
            ok_callback = function()
                local names = {}
                for _idx, item in ipairs(items) do names[#names + 1] = item.name end
                ImageGenerator.deleteImages(names)
                reload()
            end,
        })
    end

    local close  -- (defined below)

    -- Order (B881), a tap = the other one: stored for the whole gallery.
    -- Where no picture of the set says where in its book it belongs, there is
    -- no such order, and nothing is changed
    local function flipOrder(items)
        local plugin = pluginInstance()
        if not (plugin and plugin.settings) then return end
        local by_book, placed = byBook(), false
        for _idx, item in ipairs(items) do
            if item.entry and type(item.entry.place) == "table" then placed = true end
        end
        if not by_book and not placed then
            UIManager:show(InfoMessage:new{ text = _("It is not known where in the book these pictures belong.") })
            return
        end
        local features = plugin.settings:readSetting("features") or {}
        features.image_gallery_order = by_book and "newest" or "book"
        plugin.settings:saveSetting("features", features)
        plugin.settings:flush()
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        reload(1)
    end

    -- People and things… (B881): a tile for each entry of the book's X-Ray
    -- that its pictures show, for each name on their records that is no entry
    local function showPeople(file)
        local function people()
            local xray = require("koassistant.artifacts.action_cache").parsedXrayFor(file)
            local out = {}
            for _idx, shown in ipairs(ImageGenerator.shownIn(file, xray and xray.data)) do
                out[#out + 1] = { label = shown.name, count = #shown.files, name = shown.files[1], open = function(closed)
                    showSet({ key = entryKey(shown.entry), title = shown.name }, closed)
                end }
            end
            return out
        end
        -- (a story guide's X-Ray is brought to the reader's place first)
        require("koassistant.xray.story_guide_import").settle(pluginInstance(), file)
        if not showTiles(function(n) return T(_("People and things (%1)"), n) end, people, function() reload() end) then
            UIManager:show(InfoMessage:new{
                text = _("Who and what a picture shows comes from the book's X-Ray. These pictures show nobody and nothing from it."),
            })
        end
    end

    -- Styles… (B881): a tile for each look the set's pictures are drawn in
    local function stylesNow()
        local index = ImageGenerator.readIndex()
        return ImageBrowser.styles(filesOf(set.key, listImages(), index), index)
    end
    local function showStyles()
        showTiles(function(n) return T(_("Styles (%1)"), n) end, function()
            local out = {}
            for _idx, style in ipairs(stylesNow()) do
                local title = style.look and require("koassistant.books.book_groups").shortName(style.look, 40)
                out[#out + 1] = { label = title or _("Without a style"), count = #style.files,
                    name = style.files[1].name, open = function(closed)
                        showSet({ key = { within = set.key, look = style.look }, title = title or _("without a style"),
                            several = set.several }, closed)
                    end }
            end
            return out
        end, function() reload() end)
    end

    -- The ☰ menu, the same in both views: its rows hang from the icon, in
    -- blocks, the settings row last
    local function showMenu(items)
        local plugin = pluginInstance()
        local IconMenu = require("koassistant.ui.icon_menu")
        local lists = set.first and IconMenu.places("images", plugin, function() close() end) or {}
        local looks, acts = {}, {}
        if #items > 1 then
            -- (pictures without a book have no book's order)
            local of_none = set.key == "none" or type(set.key) == "table" and set.key.within == "none"
            if not of_none and (set.only or not set.first) then
                looks[#looks + 1] = { text = T(_("Order: %1"), byBook() and _("As in the book") or _("Newest first")),
                    callback = function() flipOrder(items) end }
            end
            local of = book or set.only
            if of then looks[#looks + 1] = { text = _("People and things…"), callback = function() showPeople(of) end } end
            if type(set.key) == "string" and #stylesNow() > 1 then
                looks[#looks + 1] = { text = _("Styles…"), callback = showStyles }
            end
        end
        -- A picture from the reader's own words (B965): in a book's set it is
        -- that book's (while the book is there), in All images and Without a
        -- book nobody's. An X-Ray entry's set has its own door, Illustrate
        if plugin and plugin.newPicture and type(set.key) == "string"
                and (not book or ImageGenerator.bookThere(book)) then
            acts[#acts + 1] = { text = _("New picture…"), callback = function()
                -- (once its viewer closes, on the page of the one shown last)
                plugin:newPicture(book, function(last) reload(1, last) end)
            end }
        end
        acts[#acts + 1] = { text = set.key == "all" and _("Delete all images…") or _("Delete these images…"),
            callback = function() deleteAll(items) end }
        local rows = {}
        for _idx, block in ipairs({ lists, looks, acts }) do
            if #block > 0 and #rows > 0 then rows[#rows + 1] = {} end
            for _idx2, row in ipairs(block) do rows[#rows + 1] = row end
        end
        IconMenu.show(view, rows, plugin)
    end

    close = function()
        if view then UIManager:close(view) end
        view = nil
        if on_close then on_close() end
    end

    -- The place of a picture in the set as it is now, nil when it is not there
    local function placeOf(list, name)
        for i, item in ipairs(list) do
            if item.name == name then return i end
        end
        return nil
    end

    local items = itemsNow()
    if touch then
        local ImageGrid = require("koassistant.images.image_grid")
        view = ImageGrid:new{
            title = titleFor(#items),
            items = items,
            on_tap = onTap,
            on_hold = onHold,
            on_menu = function() showMenu(view.items) end,
            on_close = function()
                view = nil
                if on_close then on_close() end
            end,
            before_page = ensureThumbnails,
        }
        -- (last = the picture the full-screen view closed on: the grid shows
        -- its page. While that view is open it goes on with what is left)
        reload = function(page, last)
            if full then full:readAgain() end
            if full or not view then return end
            local now = itemsNow()
            if #now == 0 then
                close()
                return
            end
            local at = last and placeOf(now, last)
            view.title_bar:setTitle(titleFor(#now), true)
            view:setItems(now, at and math.ceil(at / view:perPage()) or page)
        end
        UIManager:show(view)
        return
    end

    -- No touchscreen: the list of names (the gallery before S7)
    local function menuItems(list)
        local out = {}
        for _idx, item in ipairs(list) do
            out[#out + 1] = {
                text = item.display,
                mandatory = string.format("%d KB", math.floor(item.size / 1024 + 0.5)),
                mandatory_dim = true,
                callback = function() onTap(item) end,
                hold_callback = function() onHold(item) end,
            }
        end
        return out
    end
    local list_items = items
    view = Menu:new{
        title = titleFor(#items),
        item_table = menuItems(items),
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function() showMenu(list_items) end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        close_callback = function()
            view = nil
            if on_close then on_close() end
        end,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    reload = function(page, last)
        if full then full:readAgain() end
        if full or not view then return end
        list_items = itemsNow()
        if #list_items == 0 then
            close()
            return
        end
        -- the page of the picture the full-screen view closed on; the same
        -- page after a deletion; the first after a new picture
        local keep = last and placeOf(list_items, last)
            or page and 1 or ((view.page or 1) - 1) * (view.perpage or 1) + 1
        view:switchItemTable(titleFor(#list_items), menuItems(list_items), keep)
    end
    UIManager:show(view)
end

--- Show the gallery. opts (optional): { book_file, book_title } = that
--- book's pictures.
function ImageBrowser.show(opts)
    opts = opts or {}
    ImageGenerator.sweepThumbnails()
    local files = listImages()
    local index = ImageGenerator.placeEarlier(require("apps/reader/readerui").instance)
    if opts.entry then
        -- One X-Ray entry's pictures (B486): { book_file, names, others, main, named, title }
        local key = entryKey(opts.entry)
        if #filesOf(key, files, index) == 0 then
            UIManager:show(InfoMessage:new{ text = _("No pictures of this entry yet.") })
            return
        end
        showSet({ key = key, title = opts.entry.title or "" }, opts.on_close)
        return
    end
    if opts.book_file then
        if #filesOf(opts.book_file, files, index) == 0 then
            UIManager:show(InfoMessage:new{ text = _("No generated images for this document.") })
            return
        end
        showSet({ key = opts.book_file,
            title = opts.book_title or opts.book_file:match("([^/]+)$") or opts.book_file })
        return
    end
    if #files == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No generated images yet.\n\nGenerate Image makes them, from text you highlight or from your own words in a chat window."),
        })
        return
    end
    local groups = ImageBrowser.groups(files, index)
    if #groups <= 2 then
        -- one place: its pictures straight away
        local only = groups[2] and groups[2].key
        showSet({ key = groups[1].key, title = groups[1].title, first = true, only = only ~= "none" and only or nil })
        return
    end
    -- More than one place: a list of them, recounted when a set closes
    local menu
    local function rows(list)
        local out = {}
        for i, g in ipairs(list) do
            local group, row = g, i
            out[#out + 1] = {
                text = group.title,
                mandatory = tostring(#group.files),
                callback = function()
                    showSet({ key = group.key, title = group.title, several = group.key == "all" }, function()
                        if not menu then return end
                        local now = listImages()
                        if #now == 0 then
                            UIManager:close(menu)
                            return
                        end
                        -- recounted, on the page of the row that was opened
                        menu:switchItemTable(nil, rows(ImageBrowser.groups(now, ImageGenerator.readIndex())), row)
                    end)
                end,
            }
        end
        return out
    end
    -- its ☰: the plugin's other lists, and a picture from the reader's own
    -- words (B965), which belongs to no book here
    local function showMenu()
        local plugin = pluginInstance()
        local IconMenu = require("koassistant.ui.icon_menu")
        local menu_rows = IconMenu.places("images", plugin, function()
            UIManager:close(menu)
            menu = nil
        end)
        if plugin and plugin.newPicture then
            menu_rows[#menu_rows + 1] = {}
            menu_rows[#menu_rows + 1] = { text = _("New picture…"), callback = function()
                plugin:newPicture(nil, function()
                    if menu then
                        menu:switchItemTable(nil, rows(ImageBrowser.groups(listImages(), ImageGenerator.readIndex())), 1)
                    end
                end)
            end }
        end
        IconMenu.show(menu, menu_rows, plugin)
    end
    menu = Menu:new{
        title = _("Generated Images"),
        item_table = rows(groups),
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = showMenu,
        close_callback = function() menu = nil end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    UIManager:show(menu)
end

--- A picture just made, on the whole screen: the newest of its book's, whose
--- others are behind it (of the pictures without a book for one that has none).
--- Asked for from the full-screen view, it comes into that view.
--- @param name string its file name
--- @param on_close function|nil what follows once the reader has closed it
---   (it gets the name of the picture shown last)
--- @param image table|nil the picture as it was decoded for its thumbnail
---   (the view frees it)
function ImageBrowser.showNew(name, on_close, image)
    if open_view and UIManager:getTopmostVisibleWidget() == open_view and open_view:readAgain(name, image) then
        if on_close then on_close(name) end
        return
    end
    local entry = ImageGenerator.readIndex()[name]
    local book = type(entry) == "table" and type(entry.book_file) == "string" and entry.book_file or nil
    showSet({ key = book or "none", title = book and entry.book_title or "" }, on_close, { name = name, image = image })
end

return ImageBrowser
