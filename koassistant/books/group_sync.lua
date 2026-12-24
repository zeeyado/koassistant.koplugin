--[[--
Groups that keep in step with a folder or a KOReader collection (B105,
docs/folder_groups_plan.md section 4): the look, and the words for it.

What a group follows is a record of the groups store (book_groups.lua,
"A group that follows a folder or a collection": `group.follow` and its three
lists). A LOOK compares the names in the folder with the group's books and
lets in what is new, at the end of the list. It reads names only: no book is
opened, nothing is asked of a model, and a group never shrinks by it (a book
that is gone from the folder stays, marked, until the reader takes it out; a
folder that cannot be read changes nothing).

When a group is looked at: its hub opens, the Groups list opens (every group
that follows something, one after the other, once the page is on the screen),
a book opens that lies in a followed place and is not in the group yet, or a
door of such a book that names its groups is used (onBook). Never on a timer
and never when KOReader starts.

A book that joins this way takes the group's settings with nobody there to
ask: GroupSettings.joinQuietly says which.
]]

local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

local GroupSync = {}

local function groups() return require("koassistant.books.book_groups") end
local function picker() return require("koassistant.ui.book_picker") end

-- What the last look of this session found, by group id: "here", "empty"
-- (the place is there, no book in it) or "away" (it cannot be read)
local found = {}

--- The state the last look left ("here" | "empty" | "away"); nil = not
--- looked at in this session.
function GroupSync.stateOf(group_id)
    return found[group_id]
end

--- Is the folder or the collection gone, or its card out? One question to the
--- file system, no walk.
--- @param follow table a group's `follow`
function GroupSync.isAway(follow)
    if follow.kind == "collection" then
        local _names, ReadCollection = picker().collectionNames()
        return not (ReadCollection and type(ReadCollection.coll) == "table" and ReadCollection.coll[follow.name])
    end
    return require("libs/libkoreader-lfs").attributes(follow.path, "mode") ~= "directory"
end

--- Every book the followed place holds now: a collection's in its own order,
--- a folder's as they are found (the ones that join are put in file name
--- order then, which a look that finds nothing new is spared).
--- @return table|nil paths (nil = nothing to go by), string "here" | "empty" | "away"
function GroupSync.list(follow)
    if GroupSync.isAway(follow) then return nil, "away" end
    local paths, read
    if follow.kind == "collection" then
        paths, read = picker().collectionBooks(follow.name), true
    else
        local _err
        paths, _err, read = picker().listFolderBooks(follow.path, { flat = not follow.subfolders, unsorted = true })
    end
    if paths and #paths > 0 then return paths, "here" end
    return nil, read and "empty" or "away"
end

--- Look at what a group follows and let in what is new.
--- @param host table|nil { plugin, ui }
--- @return table the paths that joined, in order
--- @return string|nil "here" | "empty" | "away" (nil = the group follows nothing)
function GroupSync.look(group_id, host)
    local BookGroups = groups()
    -- No hand stands behind this write: the file as it is on disk first
    BookGroups.freshen()
    local follow = BookGroups.followOf(group_id)
    if not follow then return {}, nil end
    local list, state = GroupSync.list(follow)
    found[group_id] = state
    if not list then
        logger.dbg("KOAssistant GroupSync: nothing to go by for", group_id, state)
        return {}, state
    end
    local joined = BookGroups.joinFromSource(group_id, list,
        follow.kind ~= "collection" and picker().sortByName or nil)
    logger.dbg("KOAssistant GroupSync: looked at", group_id, #list, "books,", #joined, "new")
    if #joined > 0 then
        logger.info("KOAssistant GroupSync:", #joined, "new book(s) joined", group_id)
        if follow.settings ~= false then
            require("koassistant.books.group_settings").joinQuietly(group_id, joined, host)
        end
    end
    return joined, state
end

--- A book is opened, or a door of its that names its groups: a group that
--- follows the place it lies in and does not have it yet is looked at first.
--- The whole look, not this one book: of three new volumes the third may be
--- the one opened, and they are to stand in order. Nothing to do = names
--- compared in memory, no folder read.
--- @param path string|nil
--- @param host table|nil { plugin, ui }
--- @return table { { id = group id, joined = { path, ... } }, ... }
function GroupSync.onBook(path, host)
    local out, due = {}, {}
    if type(path) ~= "string" or path == "" then return out end
    local BookGroups = groups()
    for _idx, group in ipairs(BookGroups.all()) do
        local follow = group.follow
        if type(follow) == "table" and not BookGroups.positionOf(group, path)
            and not (follow.out and follow.out[path]) and BookGroups.sourceHolds(follow, path) then
            due[#due + 1] = group.id
        end
    end
    for _idx, id in ipairs(due) do
        local joined = GroupSync.look(id, host)
        if #joined > 0 then out[#out + 1] = { id = id, joined = joined } end
    end
    return out
end

--- A book is opened, or one of its doors that names its groups (Group, the
--- Book Hub, Book Settings): onBook, and a word when books joined.
function GroupSync.bookSeen(path, host)
    local ok, out = pcall(GroupSync.onBook, path, host)
    if not ok then
        logger.warn("KOAssistant GroupSync: a followed place could not be looked at:", tostring(out))
        return
    end
    for _idx, came in ipairs(out) do
        require("ui/uimanager"):show(require("ui/widget/notification"):new{
            text = GroupSync.joinedText(came.id, came.joined, path),
        })
    end
end

--- How many of a group's books lie in `new_dir` under the names they had in
--- `old_dir`: a folder renamed or moved outside KOReader looks like that.
--- @return number found there, number books the group has from the old folder
function GroupSync.movedCount(group, old_dir, new_dir)
    local BookGroups = groups()
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local there, had = 0, 0
    for _idx, path in ipairs(group and group.books or {}) do
        local to = movedPath(path, old_dir, new_dir)
        if to then
            had = had + 1
            if BookGroups.fileExists(to) then there = there + 1 end
        end
    end
    return there, had
end

-- ---------------------------------------------------------------- the words
--- The folder's or the collection's name, short enough for one line.
function GroupSync.sourceName(follow, max_chars)
    local name
    if follow.kind == "collection" then
        name = picker().collectionLabel(follow.name)
    else
        name = follow.path:match("([^/]+)$") or follow.path
    end
    return groups().shortName(name, max_chars or 30)
end

--- "In sync with the folder "X"": the hub's row and its popup say it one way.
function GroupSync.label(follow)
    if follow.kind == "collection" then
        return T(_("In sync with the collection \"%1\""), GroupSync.sourceName(follow))
    end
    return T(_("In sync with the folder \"%1\""), GroupSync.sourceName(follow))
end

--- The mark on a book that is no longer where the group's books come from.
function GroupSync.goneMark(follow)
    if follow.kind == "collection" then return _("not in the collection") end
    return _("not in the folder")
end

--- What joined, for a short notice. `path` = the book the reader just opened.
function GroupSync.joinedText(group_id, joined, path)
    local name = groups().shortName(require("koassistant.books.book_groups_ui").displayName(groups().byId(group_id)))
    if #joined == 1 then
        if joined[1] == path then return T(_("This book joined the group \"%1\"."), name) end
        return T(_("1 new book joined the group \"%1\"."), name)
    end
    return T(_("%1 new books joined the group \"%2\"."), #joined, name)
end

return GroupSync
