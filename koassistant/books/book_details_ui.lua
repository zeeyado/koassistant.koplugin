--[[--
Picking a series, an author or a keyword that a group is made of or keeps in
step with (B105): the window that asks which of the three and where to look,
the button for that place and its list, and the wait while the books are asked.
The list of values is a page of group_page.lua (GroupPage.showValues); what
becomes of a pick is the caller's (book_groups_ui.lua).

What the books say is koassistant/books/book_details.lua's. The window stays
under its page, and both under whatever the caller asks next: a Cancel there
comes back to the list, and only a pick that went through takes them away.
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local DetailsUI = {}

local function bookDetails() return require("koassistant.books.book_details") end
local function sync() return require("koassistant.books.group_sync") end
local function groupPage() return require("koassistant.books.group_page") end

-- Where the reader last looked, for the rest of the session
local last_place

local function isFolder(path)
    return type(path) == "string" and require("libs/libkoreader-lfs").attributes(path, "mode") == "directory"
end

-- KOReader's home folder; on a computer that has none set, the folder its file
-- browser showed last (the computer's own is everything somebody has there)
local function homeFolder()
    local Device = require("device")
    local path = G_reader_settings:readSetting("home_dir")
    if not isFolder(path) and Device.isDesktop and Device:isDesktop() then
        path = G_reader_settings:readSetting("lastdir")
    end
    if not isFolder(path) then path = Device.home_dir or require("datastorage"):getDataDir() end
    return (require("ffi/util").realpath(path) or path)
end

--- Where to look first: where the reader looked last, else the home folder.
--- @param book string|nil a book that has to be in it: else it is its own folder
function DetailsUI.startPlace(book)
    local home = { path = homeFolder() }
    if not book then return last_place or home end
    local BookGroups = require("koassistant.books.book_groups")
    for _idx, place in ipairs({ last_place or home, home }) do
        if BookGroups.placeHolds({ kind = "data", path = place.path, name = place.name }, book) then return place end
    end
    return { path = book:match("^(.+)/[^/]+$") or home.path }
end

--- A place in words, for a button and a page's second line.
--- @param place table { path } or { name }
function DetailsUI.placeLabel(place)
    if place.path == homeFolder() then return _("Home folder") end
    if place.name then return T(_("Collection: %1"), sync().placeName(place, 24)) end
    return sync().placeName(place, 24)
end

-- The list of places, hanging from the button that says where it looks
local function choosePlace(opts, on_place)
    local place, home = opts.place, homeFolder()
    local function picked(new)
        last_place = new
        on_place(new)
    end
    local function same() end
    local items = { {
        text = _("Home folder"),
        checked_func = function() return place.path == home end,
        opens_dialog = true,
        callback = place.path == home and same or function() picked({ path = home }) end,
    } }
    if place.path ~= home then
        items[2] = { text = DetailsUI.placeLabel(place), checked_func = function() return true end,
            opens_dialog = true, callback = same }
    end
    items[#items + 1] = {
        text = _("Another folder…"),
        opens_dialog = true,
        callback = function()
            require("koassistant.books.book_groups_ui").chooseFolder(function(folder)
                picked({ path = require("ffi/util").realpath(folder) or folder })
            end, same, place.path)
        end,
    }
    if require("koassistant.ui.book_picker").hasCollections() then
        items[#items + 1] = {
            text = _("A collection…"),
            opens_dialog = true,
            callback = function()
                require("koassistant.ui.book_picker").pickCollection(function(name) picked({ name = name }) end)
            end,
        }
    end
    opts.plugin:showQuickSettingsPopup(nil, items, true, nil, opts.anchor)
end

--- The button that says where the books are looked for: a list hangs from it.
--- @param opts table { plugin, place = { path } or { name }, dialog = function,
---   the window the button stands in }
--- @param on_place function({ path } or { name }): another place was picked, the
---   window is still open
function DetailsUI.placeButton(opts, on_place)
    return {
        id = "place",
        text = T(_("Look in: %1 ▾"), DetailsUI.placeLabel(opts.place)),
        callback = function()
            choosePlace({ plugin = opts.plugin, place = opts.place,
                anchor = function() return opts.dialog():getButtonById("place").dimen end }, on_place)
        end,
    }
end

--- Something that may have to ask the books what they say: then behind a
--- message that says how far it is, and that a tap stops.
--- @param run function(opts, over): GroupSync.read or lookAt, with { still,
---   progress } for it to take along
--- @param done function what `over` was called with
function DetailsUI.wait(run, done)
    local open, ended, message, read, of = true, false, nil, 0, nil
    run({
        still = function() return open end,
        progress = function(n, all) read, of = n, all end,
    }, function(...)
        ended = true
        if message and open then
            message.dismiss_callback = nil
            UIManager:close(message)
        end
        done(...)
    end)
    if ended then return end
    message = require("koassistant.ui.waiting").message{
        text = _("Reading the metadata of your books. This takes a while the first time. Tap to stop."),
        line = function()
            return of and T(_("%1 of %2"), read, of) or _("Looking for books")
        end,
        dismiss_callback = function() open = false end,
    }
    UIManager:show(message)
end

local function tell(text)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 })
end

-- Why there is nothing to pick from
local function tellNothing(place, state)
    local name = DetailsUI.placeLabel(place)
    if state == "away" then
        tell(T(_("\"%1\" is not there now."), name))
    elseif state == "empty" then
        tell(T(_("No books found in \"%1\"."), name))
    elseif state ~= "stopped" then
        tell(_("This could not be started just now. Try again in a moment."))
    end
end

local NOTHING = {
    series = function() return _("No book in \"%1\" names a series.") end,
    authors = function() return _("No book in \"%1\" names an author.") end,
    keywords = function() return _("No book in \"%1\" has keywords.") end,
}

--- Which series, author or keyword, and where to look for it.
--- @param opts table { plugin, ui, title = the window's words, place = where to
---   look first (startPlace); value = the series that is looked for, where it is
---   known already; on_pick = function(source, paths, finish, listed): source =
---   what a group follows, paths = its books in order; finish() takes the window
---   and its page away; listed = what GroupSync.read takes, so that nothing is
---   read a second time; back = function, on the way out without a pick }
function DetailsUI.pick(opts)
    local place = opts.place or DetailsUI.startPlace()
    local listed = {}
    local dialog, show

    local function finish()
        groupPage().closeValues({ silent = true })
        UIManager:close(dialog)
    end
    local function pick(field, value, paths)
        opts.on_pick({ kind = "data", field = field, value = value, path = place.path, name = place.name },
            bookDetails().ordered(paths), finish, listed)
    end
    local function read(after)
        DetailsUI.wait(function(how, over)
            how.listed = listed
            sync().read(place, { plugin = opts.plugin, ui = opts.ui }, how, over)
        end, function(paths, state, left)
            if not paths then return tellNothing(place, state) end
            after(paths, left)
        end)
    end
    local function showValues(field)
        read(function(paths, left)
            if left == 0 and #bookDetails().values(field, paths) == 0 then
                return tell(T(NOTHING[field](), DetailsUI.placeLabel(place)))
            end
            groupPage().showValues({
                plugin = opts.plugin, ui = opts.ui, field = field, place = place,
                books = function() return paths, left end,
                on_pick = function(value, own) pick(field, value, own) end,
                on_more = function()
                    read(function(now, still_left)
                        paths, left = now, still_left
                        groupPage().refreshValues()
                    end)
                end,
            })
        end)
    end
    -- (a stopped look says nothing about a series: its other volumes may be among
    -- the books that were not read)
    local function findKnown()
        read(function(paths, left)
            if left == 0 then pick("series", opts.value, bookDetails().matching(paths, "series", opts.value)) end
        end)
    end

    function show()
        local ButtonDialog = require("ui/widget/buttondialog")
        local rows
        if opts.value then
            rows = { { { text = _("Find its books"), callback = findKnown } } }
        else
            rows = { {
                { text = _("Series…"), callback = function() showValues("series") end },
                { text = _("Authors…"), callback = function() showValues("authors") end },
                { text = _("Keywords…"), callback = function() showValues("keywords") end },
            } }
        end
        rows[#rows + 1] = {}
        rows[#rows + 1] = { DetailsUI.placeButton({
            plugin = opts.plugin, place = place, dialog = function() return dialog end,
        }, function(new)
            place = new
            UIManager:close(dialog)
            show()
        end) }
        rows[#rows + 1] = { { text = _("Cancel"), callback = function()
            UIManager:close(dialog)
            opts.back()
        end } }
        dialog = ButtonDialog:new{
            title = opts.title,
            buttons = rows,
            tap_close_callback = opts.back,
        }
        UIManager:show(dialog)
    end
    show()
end

return DetailsUI
