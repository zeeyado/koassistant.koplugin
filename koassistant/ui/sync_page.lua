--[[--
The page What to Sync (B1129): what goes to the reader's cloud folder and so to their other
devices, and of which books. Opened from Settings → Sync Between Devices, from Privacy &
Data, from the tile Sync Now, and from the question before the first upload.

A tap changes a row at once; what takes something out of the sync asks first (it is deleted
in the cloud folder by the next one). What the rows mean and where each answer lies:
koassistant/storage/sync_choice.lua. One book's, group's or folder's own answer has the
picker their settings have (BookSettings.showSyncPicker).

@module koassistant.ui.sync_page
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local CloudSync = require("koassistant.storage.cloud_sync")
local ListRows = require("koassistant.ui.list_rows")
local SyncChoice = require("koassistant.storage.sync_choice")

local SyncPage = {}

local HELP = _("What is on is uploaded to your cloud folder, and your other devices get it from there. What is off stays on the devices that have it, and is deleted in the cloud folder at the next sync.")
    .. "\n\n" .. _("A notebook that was changed on two devices gets what was written on both. To delete a notebook on all your devices, use Delete Notebook: one that is only missing on a device comes back.")
    .. "\n\n" .. _("Your choices apply to all your devices. A book is recognized by its file: its name and its folder can be different on each device. A choice for a group or a folder applies to the books that are in it on this device.")
    .. "\n\n" .. _("An X-Ray can contain names and facts from the earlier books of its series. To leave those out too, turn off the whole group.")
    .. "\n\n" .. _("You can also choose this under Privacy & Data in the settings of a book, a group or a folder. The other rows there decide what an AI provider gets. This one decides what your own cloud folder gets.")

local function groups() return require("koassistant.books.book_groups") end
local function groupName(group) return require("koassistant.books.book_groups_ui").displayName(group) end

local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text }) end
local function ask(text, ok_text, go)
    UIManager:show(require("ui/widget/confirmbox"):new{ text = text, ok_text = ok_text, ok_callback = go })
end

-- A few rows in a small window: { text, callback }
local function popup(title, rows)
    local dialog
    local buttons = {}
    for i, row in ipairs(rows) do
        buttons[i] = { { text = row[1], callback = function()
            UIManager:close(dialog)
            if row[2] then row[2]() end
        end } }
    end
    dialog = require("ui/widget/buttondialog"):new{ title = title, buttons = buttons }
    UIManager:show(dialog)
end

local function onOff(on) return on and _("On") or _("Off") end

-- The books of other devices whose data is in the cloud folder: a tap takes one out of it
local function showOthers(plugin, on_close)
    local menu
    local function items()
        local rows = {}
        for i, book in ipairs(CloudSync.others()) do
            local function drop(on)
                CloudSync.drop(book.code, on)
                menu:switchItemTable(nil, items(), -1)
            end
            rows[i] = {
                text = book.title,
                list_row = { right = book.dropped and _("Deleted at the next sync") or nil, detail = book.author },
                callback = function()
                    if book.dropped then return drop(false) end
                    ask(T(_("Delete the synced data of \"%1\" in the cloud folder?"), book.title) .. "\n\n"
                        .. _("This is done at the next sync. The devices that have it keep it, and stop syncing this book."),
                        _("Delete"), function() drop(true) end)
                end,
            }
        end
        return rows
    end
    menu = ListRows.page{
        title = _("Books From Other Devices"), subtitle = _("Tap = delete in the cloud folder"),
        items = items(), plugin = plugin, on_close = on_close,
        on_hold = function(item) item.callback() end,
        rows = function() return {} end,
    }
end

--- The page.
--- @param plugin table the plugin's instance
--- @param on_close function|nil runs when the reader closes it
function SyncPage.show(plugin, on_close)
    local menu, draw
    local ui = plugin.ui
    -- (read once: the page is drawn again after each tap)
    local names = {}
    local function nameOf(path)
        if not names[path] then names[path] = { CloudSync.nameOfBook(path, ui) } end
        return names[path][1], names[path][2]
    end

    -- A row that is on or off for all books
    -- @param shipped what counts while nothing was picked
    local function switch(name, text, detail, question, shipped)
        local on = SyncChoice.picked(name)
        if on == nil then on = shipped end
        local function set(value)
            if value == shipped then value = nil end
            SyncChoice.pick(name, value)
            draw()
        end
        return {
            text = text, list_row = { right = onOff(on), detail = detail },
            callback = function()
                if not on then return set(true) end
                CloudSync.askOff(question, function() set(false) end, { of = "kind" })
            end,
        }
    end

    local function whichBooks(chosen)
        local function set(mode)
            SyncChoice.pick("mode", mode)
            draw()
        end
        return {
            text = _("Which Books"),
            list_row = {
                right = chosen and _("Only chosen ones") or _("All"),
                detail = chosen and _("Only those that are on below.") or _("All but those that are off below."),
            },
            callback = function()
                if not chosen then
                    return CloudSync.askOff(_("Sync only the books you choose?"), function() set("chosen") end,
                        { of = "others", ok_text = _("Only Chosen Books") })
                end
                if not CloudSync.folder() then return set(nil) end
                ask(_("Sync all books?") .. "\n\n"
                    .. T(_("These are uploaded to your cloud folder at the next sync, for every book that is not off: %1."), CloudSync.namesOf(true))
                    .. " " .. _("This applies to all your devices."), _("Sync All Books"), function() set(nil) end)
            end,
        }
    end

    local function facadeOf(folder)
        return require("koassistant.books.folder_settings").facade(folder, { on_write = function(keys)
            require("koassistant.books.group_settings").afterApply({ plugin = plugin }, keys, nil, folder)
        end })
    end

    -- A folder, a group or a book with an answer of its own; a tap opens its picker
    local function place(one)
        local opts = { plugin = plugin, ui = ui, on_close = draw, on_sync_page = true }
        local text, detail
        if one.kind == "folder" then
            text = one.name
            detail = T(_("Folder: %1"), require("apps/filemanager/filemanagerutil").abbreviate(one.path))
            opts.doc_settings, opts.scope = facadeOf(one.path), "folder"
        elseif one.kind == "group" then
            text, detail = groupName(one.group), T(_("Group: %1 book(s)"), #one.group.books)
            opts.doc_settings, opts.scope = require("koassistant.books.group_settings").facade(one.group.id,
                { plugin = plugin, ui = ui, refresh = draw }), "group"
        else
            text, detail = nameOf(one.path)
            opts.document_path = one.path
        end
        return {
            text = text, kind = one.kind,
            list_row = { right = one.here == false and _("Not there now") or onOff(one.value), detail = detail },
            callback = function()
                if one.here == false then
                    return require("koassistant.books.folder_settings_ui").askGone(one.path, { plugin = plugin }, draw)
                end
                require("koassistant.books.book_settings").showSyncPicker(opts)
            end,
        }
    end

    -- One more of them, with `value` as its answer
    local function add(value)
        local function give(question, write, more)
            local function go()
                write()
                draw()
            end
            if value then return go() end
            CloudSync.askOff(question, go, { more = more })
        end
        local rows = { { _("Books…"), function()
            require("koassistant.ui.book_picker"):show{ on_confirm = function(selected)
                local paths = {}
                for path in pairs(selected) do paths[#paths + 1] = path end
                give(#paths == 1 and _("Stop syncing this book?") or T(_("Stop syncing these %1 books?"), #paths),
                    function() SyncChoice.say(paths, value) end)
            end }
        end } }
        local all = {}
        for _idx, group in ipairs(groups().all()) do
            if #(group.books or {}) > 0 then all[#all + 1] = group end
        end
        if #all > 0 then
            rows[#rows + 1] = { _("Group…"), function()
                require("koassistant.books.book_groups_ui").chooseGroup(all, function(group)
                    if require("koassistant.books.group_settings").setSync(group.id, value, { plugin = plugin, refresh = draw }) then
                        draw()
                    end
                end)
            end }
        end
        rows[#rows + 1] = { _("Folder…"), function()
            require("koassistant.books.book_groups_ui").chooseFolder(function(folder)
                local FolderSettings = require("koassistant.books.folder_settings")
                local real = FolderSettings.realOf(folder)
                if not real then return end
                give(T(_("Stop syncing the books in the folder %1?"), FolderSettings.nameOf(real)), function()
                    facadeOf(real):saveSetting(SyncChoice.KEY, value)
                end, CloudSync.staysOnNote(real))
            end, function() end)
        end }
        rows[#rows + 1] = { _("Cancel") }
        popup(value and _("Turn on the sync for:") or _("Turn off the sync for:"), rows)
    end

    local function items()
        local chosen = SyncChoice.picked("mode") == "chosen"
        local called, shipped = CloudSync.KIND_NAMES, SyncChoice.SHIPPED
        local rows = {
            switch("chats", called.chats, nil, _("Stop syncing chats?"), shipped.chats),
            switch("results", called.results, _("X-Rays, pinned answers and corrected names too."),
                _("Stop syncing X-Rays, saved results and pinned answers?"), shipped.results),
            switch("notebooks", called.notebooks, _("With everything you wrote in them yourself."),
                _("Stop syncing notebooks?"), shipped.notebooks),
            { text = _("Books"), list_row = { heading = true } },
            whichBooks(chosen),
            switch("general", _("General Chats"), _("The chats without a book."), _("Stop syncing general chats?"), not chosen),
            switch("library", _("Library Chats"), _("The chats about several books."), _("Stop syncing library chats?"), not chosen),
        }
        local others = CloudSync.others()
        if #others > 0 then
            rows[#rows + 1] = {
                text = _("Books From Other Devices"),
                list_row = { right = #others .. " ▸", detail = _("In the cloud folder, not opened on this device.") },
                callback = function() showOthers(plugin, draw) end,
            }
        end
        rows[#rows + 1] = { text = _("With Their Own Setting"), list_row = { heading = true } }
        local own = {}
        for i, one in ipairs(SyncChoice.own()) do own[i] = place(one) end
        local KINDS = { folder = 1, group = 2, book = 3 }
        table.sort(own, function(a, b)
            if a.kind ~= b.kind then return KINDS[a.kind] < KINDS[b.kind] end
            return a.text:lower() < b.text:lower()
        end)
        for _idx, row in ipairs(own) do rows[#rows + 1] = row end
        rows[#rows + 1] = {
            text = chosen and _("Turn On for a Book, Group or Folder…") or _("Turn Off for a Book, Group or Folder…"),
            list_row = {}, callback = function() add(chosen) end,
        }
        rows[#rows + 1] = { text = _("How This Works…"), list_row = {}, callback = function() say(HELP) end }
        return rows
    end

    draw = function() menu:switchItemTable(nil, items(), -1) end
    menu = ListRows.page{
        title = _("What to Sync"),
        subtitle = CloudSync.folder() and _("Applies to all your devices") or _("Sync between devices is off"),
        items = items(), plugin = plugin, on_close = on_close,
        on_hold = function(item) if item.callback then item.callback() end end,
        rows = function()
            return { { text = CloudSync.syncLabel(), callback = function() CloudSync.sync(plugin, { done = draw }) end } }
        end,
    }
    return menu
end

return SyncPage
