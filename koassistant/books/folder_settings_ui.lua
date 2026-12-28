--[[--
Where a reader meets the settings of a folder (B108): the buttons that lead to
them (a folder's long press in the file browser, Book Settings, Settings →
Reading & Library), the list of the folders that hold some, and what is asked
about a folder that is not there any more. The settings themselves are
koassistant/books/folder_settings.lua; their screen is the group's
(GroupSettings.show with `folder`).
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local FolderUI = {}

local function folders() return require("koassistant.books.folder_settings") end
local function chooseFolder(...) require("koassistant.books.book_groups_ui").chooseFolder(...) end

local function withCount(name, folder)
    local n = folders().count(folder)
    return n > 0 and T(_("%1 (%2 set)"), name, n) or name
end

-- A popup of rows, each closing it before it acts. rows: { text, fn }
local function popup(title, rows, on_close)
    local dialog
    local buttons = {}
    for i, row in ipairs(rows) do
        buttons[i] = {{ text = row[1], callback = function()
            UIManager:close(dialog)
            if row[2] then row[2]() end
        end }}
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = title, buttons = buttons, tap_close_callback = on_close,
    }
    UIManager:show(dialog)
end

-- ---------------------------------------------------------------- the doors
--- A folder's settings. opts: { plugin, ui, on_close }
--- @param path string as the caller names it
function FolderUI.open(path, opts)
    require("koassistant.books.group_settings").show{
        folder = folders().realOf(path), plugin = opts.plugin, ui = opts.ui, on_close = opts.on_close,
    }
end

--- The button of a folder's long press, with how many settings it holds.
function FolderUI.rowLabel(path)
    local n = folders().count(folders().realOf(path))
    return n > 0 and T(_("Folder Settings (%1)"), n) or _("Folder Settings")
end

-- The folder a book lies in, then those above it that hold settings
local function foldersOf(path)
    local real = folders().realOf(path)
    local own = real and real:match("^(.+)/[^/]*$")
    local out = { own }
    for _idx, folder in ipairs(folders().holding(real)) do
        if folder ~= own then out[#out + 1] = folder end
    end
    return out
end

--- Book Settings' button: the folder whose settings reach this book first, or
--- the one it lies in while none has any.
function FolderUI.bookRowLabel(path)
    local list = foldersOf(path)
    local first = list[1]
    for _idx, folder in ipairs(list) do
        if folders().count(folder) > 0 then
            first = folder
            break
        end
    end
    return first and withCount(folders().nameOf(first, 18), first) or "/"
end

--- ... and its tap: that folder's settings; asked which one when a folder above
--- the book's own holds some. opts: { plugin, ui, on_close }
function FolderUI.showForBook(path, opts)
    local list = foldersOf(path)
    if #list < 2 then return FolderUI.open(list[1], opts) end
    local rows = {}
    for i, folder in ipairs(list) do
        rows[i] = { withCount(folders().nameOf(folder), folder), function() FolderUI.open(folder, opts) end }
    end
    rows[#rows + 1] = { _("Close"), opts.on_close }
    popup(_("Which folder?") .. "\n" .. _("Where two of them set the same thing, the first in this list counts for the book."),
        rows, opts.on_close)
end

--- Every folder that holds settings, and one more to choose.
--- opts: { plugin, ui, on_close }
function FolderUI.showList(opts)
    local list = folders().list()
    local function again() FolderUI.showList(opts) end
    local screen = { plugin = opts.plugin, ui = opts.ui, on_close = again }
    local of_name = {}
    for _idx, e in ipairs(list) do of_name[e.name] = (of_name[e.name] or 0) + 1 end
    local rows = {}
    for i, e in ipairs(list) do
        local name = e.name
        -- (two of one name are told apart by the folder they lie in)
        local above = of_name[name] > 1 and e.path:match("^(.+)/[^/]*$")
        if above then name = folders().nameOf(above, 20) .. "/" .. name end
        if e.here then
            rows[i] = { withCount(name, e.path), function() FolderUI.open(e.path, screen) end }
        else
            rows[i] = { T(_("%1 (not there now)"), name), function() FolderUI.askGone(e.path, opts, again) end }
        end
    end
    rows[#rows + 1] = { _("Choose a folder…"), function()
        chooseFolder(function(folder) FolderUI.open(folder, screen) end, again)
    end }
    rows[#rows + 1] = { _("Close"), opts.on_close }
    popup(_("Folder Settings") .. "\n"
            .. _("What you set for a folder counts for every book in it and in its subfolders, the ones you add later too. A folder's long press in the file browser opens them as well."),
        rows, opts.on_close)
end

-- ---------------------------------------------------------------- a folder that is gone
-- The folder is at `picked` now. What the plugin keeps by path goes along when
-- books it knows from the old place lie there; else the settings alone do.
local function moveTo(folder, picked, plugin)
    local Registry = require("koassistant.storage.storage_registry")
    local new = folders().realOf(picked)
    if not new or new == folder then return end
    if Registry.holdsBooksOf(folder, new) then
        Registry.followFolderMove(folder, new, plugin and plugin.settings)
    else
        folders().updateForFolderMove(folder, new)
    end
    local GroupSettings = require("koassistant.books.group_settings")
    GroupSettings.afterApply({ plugin = plugin }, GroupSettings.keysOfFolder(new), nil, new)
    UIManager:show(require("ui/widget/notification"):new{
        text = T(_("The settings of \"%1\" count for \"%2\" now."), folders().nameOf(folder), folders().nameOf(new)),
    })
end

--- A folder with settings is not there: renamed or moved outside KOReader, or
--- its card is out. opts: { plugin, asked = the question came by itself, after a
--- look that ruled the card out }; on_done runs on every way out.
function FolderUI.askGone(folder, opts, on_done)
    local name = folders().nameOf(folder)
    local function done() if on_done then on_done() end end
    local text = T(_("The folder \"%1\" is not there now, so its settings (%2) count for no book."),
        name, folders().count(folder))
    if not opts.asked then text = text .. " " .. _("If its card is out, they count again when it is back.") end
    popup(text .. "\n" .. _("If you renamed or moved the folder, choose where it is now."), {
        { _("Choose where it is…"), function()
            chooseFolder(function(picked)
                moveTo(folder, picked, opts.plugin)
                done()
            end, function() FolderUI.askGone(folder, opts, on_done) end, folder:match("^(.+)/[^/]*$"))
        end },
        { _("Remove its settings"), function()
            folders().clear(folder)
            done()
        end },
        { opts.asked and _("Not now") or _("Close"), done },
    }, done)
end

return FolderUI
