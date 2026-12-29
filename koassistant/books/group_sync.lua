--[[--
Groups that keep in step with a folder, a KOReader collection, or a series, an
author or a keyword that books name themselves (B105, docs/folder_groups_plan.md
section 4): the look, and the words for it.

What a group follows is a record of the groups store (book_groups.lua, "What a
group follows": `group.follow` and its three lists). A LOOK compares the names
in the folder with the group's books and lets in what is new, at the end of the
list. It reads names only: no book is opened, nothing is asked of a model, and
a group never shrinks by it (a book that is gone from the folder stays, marked,
until the reader takes it out; a folder that cannot be read changes nothing).

A group that goes by a series, an author or a keyword (kind "data") needs what
the books say of themselves. That is kept (book_details.lua), and a book it does
not know yet is read once, in a child process, as the folder itself is, which
may hold the whole library. So such a look ends later: lookAt. A new volume of a
series goes to the place its number gives it.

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
local function bookDetails() return require("koassistant.books.book_details") end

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
    if follow.name then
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
    if follow.name then
        paths, read = picker().collectionBooks(follow.name), true
    else
        local _err
        paths, _err, read = picker().listFolderBooks(follow.path,
            { flat = follow.kind ~= "data" and not follow.subfolders, unsorted = true })
    end
    if paths and #paths > 0 then return paths, "here" end
    return nil, read and "empty" or "away"
end

-- Books joined: they take the group's settings, where it hands them on
local function welcome(group_id, joined, host)
    if #joined == 0 then return end
    logger.info("KOAssistant GroupSync:", #joined, "new book(s) joined", group_id)
    if groups().followOf(group_id).settings ~= false then
        require("koassistant.books.group_settings").joinQuietly(group_id, joined, host)
    end
end

--- Look at what a group follows and let in what is new. (A group that goes by
--- what its books say is left as it is: lookAt.)
--- @param host table|nil { plugin, ui }
--- @return table the paths that joined, in order
--- @return string|nil "here" | "empty" | "away" (nil = the group follows nothing)
function GroupSync.look(group_id, host)
    local BookGroups = groups()
    -- No hand stands behind this write: the file as it is on disk first
    BookGroups.freshen()
    local follow = BookGroups.followOf(group_id)
    if not follow then return {}, nil end
    if follow.kind == "data" then return {}, found[group_id] end
    local list, state = GroupSync.list(follow)
    found[group_id] = state
    if not list then
        logger.dbg("KOAssistant GroupSync: nothing to go by for", group_id, state)
        return {}, state
    end
    local joined = BookGroups.joinFromSource(group_id, list,
        { sort = follow.kind ~= "collection" and picker().sortByName or nil })
    logger.dbg("KOAssistant GroupSync: looked at", group_id, #list, "books,", #joined, "new")
    welcome(group_id, joined, host)
    return joined, state
end

--- The books of a place, each asked what it says of itself (BookDetails.read:
--- in child processes, and only the ones it does not know).
--- @param place table { path } or { name }
--- @param opts table { still, progress (BookDetails.read), listed = a table for
---   several looks in a row: a place that was read whole is not read again }
--- @param done function(paths|nil, state, left)
function GroupSync.read(place, host, opts, done)
    local listed = opts.listed
    local key = place.name and "\0" .. place.name or place.path
    if listed and listed[key] then return done(listed[key], "here", 0) end
    bookDetails().read(function()
        return GroupSync.list({ kind = "data", path = place.path, name = place.name })
    end, { ui = host and host.ui, still = opts.still, progress = opts.progress, folder = place.path }, function(paths, state, left)
        if listed and paths and left == 0 then listed[key] = paths end
        done(paths, state, left)
    end)
end

--- The look at whatever a group follows: over at once for a folder or a
--- collection, later where the books have to be asked.
--- @param opts table as GroupSync.read takes them
--- @param done function(joined, state): as look returns them
function GroupSync.lookAt(group_id, host, opts, done)
    local BookGroups, BookDetails = groups(), bookDetails()
    local follow = BookGroups.followOf(group_id)
    if not follow or follow.kind ~= "data" then return done(GroupSync.look(group_id, host)) end
    GroupSync.read(follow, host, opts, function(paths, state, left)
        -- (minutes may lie between: what is on disk now, and what it follows now)
        BookGroups.freshen()
        local now = BookGroups.followOf(group_id)
        if not now or now.kind ~= "data" or now.path ~= follow.path or now.name ~= follow.name then
            return done({}, nil)
        end
        if paths or state == "empty" or state == "away" then found[group_id] = state end
        if not paths then return done({}, state) end
        local list = BookDetails.matching(paths, now.field, now.value)
        local joined = BookGroups.joinFromSource(group_id, list, {
            some = left > 0,
            sort = function(fresh)
                for i, path in ipairs(BookDetails.ordered(fresh)) do fresh[i] = path end
            end,
            place = now.field == "series" and function(books, path)
                return BookDetails.placeFor(books, BookDetails.quick(path, host and host.ui))
            end or nil,
        })
        logger.dbg("KOAssistant GroupSync: looked at", group_id, #paths, "books,", #list, "say so,", #joined, "new")
        welcome(group_id, joined, host)
        done(joined, state)
    end)
end

--- A book is opened, or a door of its that names its groups: a group that
--- follows the place it lies in and does not have it yet is looked at first.
--- The whole look, not this one book: of three new volumes the third may be
--- the one opened, and they are to stand in order. Nothing to do = names
--- compared in memory, no folder read. Where a group goes by what books say,
--- this one is asked and joins alone, a volume at the place of its number.
--- @param path string|nil
--- @param host table|nil { plugin, ui }
--- @return table { { id = group id, joined = { path, ... } }, ... }
function GroupSync.onBook(path, host)
    local out, due = {}, {}
    if type(path) ~= "string" or path == "" then return out end
    local BookGroups, BookDetails = groups(), bookDetails()
    local details
    for _idx, group in ipairs(BookGroups.all()) do
        local follow = group.follow
        if type(follow) == "table" and not BookGroups.positionOf(group, path)
            and not (follow.out and follow.out[path]) and BookGroups.placeHolds(follow, path) then
            local by_word = follow.kind == "data"
            if by_word then details = details or BookDetails.quick(path, host and host.ui) end
            if not by_word or BookDetails.says(details, follow.field, follow.value) then
                due[#due + 1] = { id = group.id, alone = by_word, series = follow.field == "series" }
            end
        end
    end
    for _idx, group in ipairs(due) do
        local joined
        if group.alone then
            BookGroups.freshen()
            joined = BookGroups.joinFromSource(group.id, { path }, { some = true,
                place = group.series and function(books) return BookDetails.placeFor(books, details) end or nil })
            welcome(group.id, joined, host)
        else
            joined = GroupSync.look(group.id, host)
        end
        if #joined > 0 then out[#out + 1] = { id = group.id, joined = joined } end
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
        require("ui/uimanager"):show(require("koassistant.ui.notice"):new{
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
--- The name of the folder or the collection the books lie in, short enough for
--- one line.
function GroupSync.placeName(place, max_chars)
    local name = place.name and picker().collectionLabel(place.name) or place.path:match("([^/]+)$") or place.path
    return groups().shortName(name, max_chars or 30)
end

--- The name of what a group follows: the folder, the collection, or the series,
--- the author or the keyword.
function GroupSync.sourceName(follow, max_chars)
    if follow.kind == "data" then return groups().shortName(follow.value, max_chars or 30) end
    return GroupSync.placeName(follow, max_chars)
end

--- "In sync with the folder "X"": the hub's row and its popup say it one way.
function GroupSync.label(follow)
    local text = _("In sync with the folder \"%1\"")
    if follow.kind == "collection" then
        text = _("In sync with the collection \"%1\"")
    elseif follow.kind == "data" then
        text = follow.field == "series" and _("In sync with the series \"%1\"")
            or follow.field == "authors" and _("In sync with the author \"%1\"")
            or _("In sync with the keyword \"%1\"")
    end
    return T(text, GroupSync.sourceName(follow))
end

--- The mark on a book that is no longer where the group's books come from.
function GroupSync.goneMark(follow, path)
    if follow.kind == "data" and groups().placeHolds(follow, path) then
        return follow.field == "series" and _("not in the series")
            or follow.field == "authors" and _("not by this author")
            or _("not with this keyword")
    end
    if follow.name then return _("not in the collection") end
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
