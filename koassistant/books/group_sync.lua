--[[--
Groups that keep in step with folders, KOReader collections, and series, authors
or keywords that books name themselves (B105, B1200, docs/folder_groups_plan.md
section 4): the look, and the words for it.

What a group follows is a record of the groups store (book_groups.lua, "What a
group follows": `group.follow`, its sources and its three lists). A LOOK compares
the names in each folder with the group's books and lets in what is new, at the
end of the list. It reads names only: no book is opened, nothing is asked of a
model, and a group never shrinks by it (a book that is gone from its folder
stays, marked, until the reader takes it out; a folder that cannot be read
changes nothing).

A series, an author or a keyword (kind "data") needs what the books say of
themselves. That is kept (book_details.lua), and a book it does not know yet is
read once, in a child process, as the folder itself is, which may hold the whole
library. So such a look ends later: lookAt. A new volume of a series the group
follows goes to the place its number gives it, whichever source brought it.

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

-- What the last look of this session found, by group id and source: "here",
-- "empty" (the place is there, no book in it) or "away" (it cannot be read)
local found = {}

local function keyOf(source)
    return table.concat({ source.kind, source.field or "", source.value or "",
        source.name and "name" or "path", source.name or source.path }, "\0")
end

local function remember(group_id, source, state)
    found[group_id] = found[group_id] or {}
    found[group_id][keyOf(source)] = state
end

--- The state the last look at this source left ("here" | "empty" | "away"); nil
--- = not looked at in this session.
function GroupSync.stateOf(group_id, source)
    return found[group_id] and found[group_id][keyOf(source)]
end

--- Is the folder or the collection gone, or its card out? One question to the
--- file system, no walk.
--- @param source table one of a group's sources
function GroupSync.isAway(source)
    if source.name then
        local _names, ReadCollection = picker().collectionNames()
        return not (ReadCollection and type(ReadCollection.coll) == "table" and ReadCollection.coll[source.name])
    end
    return require("libs/libkoreader-lfs").attributes(source.path, "mode") ~= "directory"
end

--- How many of the things a group follows are not there now.
--- @param group table
function GroupSync.awayCount(group)
    local n = 0
    for _idx, source in ipairs(groups().sourcesOf(group)) do
        if GroupSync.isAway(source) then n = n + 1 end
    end
    return n
end

--- Is this member, which a source brought, in none of them any more? Its file is
--- gone or lies elsewhere, the collection dropped it, or it no longer names the
--- series, author or keyword. What cannot be read now, or was not read yet,
--- says nothing of the books it may have brought (with its card out, every book
--- looks gone): then no.
--- @param group table
function GroupSync.isGone(group, path)
    local BookGroups = groups()
    local follow = group.follow
    if type(follow) ~= "table" or follow.own and follow.own[path] then return false end
    local there = BookGroups.fileExists(path)
    for _idx, source in ipairs(follow.sources) do
        local holds = BookGroups.sourceHolds(source, path)
        if holds == nil or holds and there then return false end
        -- (a book that is there was dropped from a collection that is there, too)
        local sure = there and not (source.name and GroupSync.isAway(source))
        if not sure and (GroupSync.stateOf(group.id, source) ~= "here" or GroupSync.isAway(source)) then return false end
    end
    return true
end

--- The members that are gone from everything the group follows.
--- @return table paths
function GroupSync.goneFrom(group)
    local gone = {}
    if groups().sourcesOf(group)[1] then
        for _idx, path in ipairs(group.books) do
            if GroupSync.isGone(group, path) then gone[#gone + 1] = path end
        end
    end
    return gone
end

--- Every book a source holds now: a collection's in its own order, a folder's as
--- they are found (the ones that join are put in file name order then, which a
--- look that finds nothing new is spared). Of a series, an author or a keyword:
--- every book where they are looked for.
--- @return table|nil paths (nil = nothing to go by), string "here" | "empty" | "away"
function GroupSync.list(source)
    if GroupSync.isAway(source) then return nil, "away" end
    local paths, read
    if source.name then
        paths, read = picker().collectionBooks(source.name), true
    else
        local _err
        paths, _err, read = picker().listFolderBooks(source.path,
            { flat = source.kind ~= "data" and not source.subfolders, unsorted = true })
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

--- Where a book goes that joins a group: a volume of these series to the place its
--- number gives it.
--- @param series table their names
--- @return function|nil (books, path) -> number|nil, as BookGroups.addBooks and
---   joinFromSource take it (nil = at the end)
function GroupSync.byNumber(series, ui)
    if #series == 0 then return nil end
    local BookDetails = bookDetails()
    local asked = {}
    local function ask(path)
        asked[path] = asked[path] or BookDetails.quick(path, ui)
        return asked[path]
    end
    return function(books, path)
        for _idx, value in ipairs(series) do
            if BookDetails.says(ask(path), "series", value) then return BookDetails.placeFor(books, ask(path), ask) end
        end
    end
end

-- ... of the series a group follows, whichever of its sources brings a volume
local function placeOf(follow, host)
    local series = {}
    for _idx, source in ipairs(follow.sources) do
        if source.field == "series" then series[#series + 1] = source.value end
    end
    return GroupSync.byNumber(series, host and host.ui)
end

local function append(list, more)
    for _idx, one in ipairs(more) do list[#list + 1] = one end
    return list
end

--- Look at the folders and collections a group follows and let in what is new.
--- (What needs the books' own words is left out: lookAt.)
--- @param host table|nil { plugin, ui }
--- @return table the paths that joined, in order
function GroupSync.look(group_id, host)
    local BookGroups = groups()
    -- No hand stands behind this write: the file as it is on disk first
    BookGroups.freshen()
    local joined = {}
    local follow = BookGroups.followOf(group_id)
    local place = follow and placeOf(follow, host)
    for _idx, source in ipairs(follow and follow.sources or {}) do
        if source.kind ~= "data" then
            local list, state = GroupSync.list(source)
            remember(group_id, source, state)
            local new = list and BookGroups.joinFromSource(group_id, list, {
                sort = source.kind ~= "collection" and picker().sortByName or nil,
                place = place,
            }) or {}
            logger.dbg("KOAssistant GroupSync: looked at", group_id, source.kind, state, #(list or {}), "books,", #new, "new")
            append(joined, new)
        end
    end
    welcome(group_id, joined, host)
    return joined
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

--- The look at everything a group follows: over at once for folders and
--- collections, later where the books have to be asked.
--- @param opts table as GroupSync.read takes them
--- @param done function(joined): the paths, in order
function GroupSync.lookAt(group_id, host, opts, done)
    local BookGroups, BookDetails = groups(), bookDetails()
    local joined = GroupSync.look(group_id, host)
    local due = {}
    for _idx, source in ipairs(BookGroups.sourcesOf(BookGroups.byId(group_id))) do
        if source.kind == "data" then due[#due + 1] = source end
    end
    -- (a place several of them look in is read once)
    local how = { still = opts.still, progress = opts.progress, listed = opts.listed or {} }
    local function nextOne()
        local source = table.remove(due, 1)
        if not source or opts.still and not opts.still() then return done(joined) end
        GroupSync.read(source, host, how, function(paths, state, left)
            -- (minutes may lie between: what is on disk now, and what it follows now)
            BookGroups.freshen()
            local follow = BookGroups.followOf(group_id)
            if BookGroups.hasSource(group_id, source) then
                if paths or state == "empty" or state == "away" then remember(group_id, source, state) end
                local list = BookDetails.matching(paths or {}, source.field, source.value)
                local new = paths and BookGroups.joinFromSource(group_id, list, {
                    some = left > 0,
                    sort = function(fresh)
                        for i, path in ipairs(BookDetails.ordered(fresh)) do fresh[i] = path end
                    end,
                    place = placeOf(follow, host),
                }) or {}
                logger.dbg("KOAssistant GroupSync: looked at", group_id, source.field, #(paths or {}), "books,",
                    #list, "say so,", #new, "new")
                welcome(group_id, new, host)
                append(joined, new)
            end
            nextOne()
        end)
    end
    nextOne()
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
            and not (follow.out and follow.out[path]) then
            local whole, alone = false, false
            for _s, source in ipairs(follow.sources) do
                if BookGroups.placeHolds(source, path) then
                    if source.kind ~= "data" then
                        whole = true
                    else
                        details = details or BookDetails.quick(path, host and host.ui)
                        alone = alone or BookDetails.says(details, source.field, source.value)
                    end
                end
            end
            if whole or alone then due[#due + 1] = { id = group.id, whole = whole, alone = alone } end
        end
    end
    for _idx, group in ipairs(due) do
        local joined = {}
        if group.alone then
            BookGroups.freshen()
            local follow = BookGroups.followOf(group.id)
            append(joined, BookGroups.joinFromSource(group.id, { path },
                { some = true, place = follow and placeOf(follow, host) }))
            welcome(group.id, joined, host)
        end
        if group.whole then append(joined, GroupSync.look(group.id, host)) end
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

--- The name of a source: the folder, the collection, or the series, the author
--- or the keyword.
function GroupSync.sourceName(source, max_chars)
    if source.kind == "data" then return groups().shortName(source.value, max_chars or 30) end
    return GroupSync.placeName(source, max_chars)
end

--- What a group follows, by name: "A", "A, B" or "A, B + 3 more".
--- @param sources table one or more
function GroupSync.names(sources, max_chars)
    local names = {}
    for i = 1, math.min(2, #sources) do names[i] = GroupSync.sourceName(sources[i], max_chars) end
    local text = table.concat(names, ", ")
    if #sources > 2 then return T(_("%1 + %2 more"), text, #sources - 2) end
    return text
end

--- "In sync with the folder "X"": one source, in the hub's row and its own popup.
function GroupSync.label(source)
    local text = _("In sync with the folder \"%1\"")
    if source.kind == "collection" then
        text = _("In sync with the collection \"%1\"")
    elseif source.kind == "data" then
        text = source.field == "series" and _("In sync with the series \"%1\"")
            or source.field == "authors" and _("In sync with the author \"%1\"")
            or _("In sync with the keyword \"%1\"")
    end
    return T(text, GroupSync.sourceName(source))
end

--- A source in the list of all a group follows: its kind and its name.
function GroupSync.listLabel(source)
    local text = _("Folder: %1")
    if source.kind == "collection" then
        text = _("Collection: %1")
    elseif source.kind == "data" then
        text = source.field == "series" and _("Series: %1") or source.field == "authors" and _("Author: %1")
            or _("Keyword: %1")
    end
    return T(text, GroupSync.sourceName(source))
end

--- The mark on a book that is no longer where the group's books come from.
--- @param sources table all a group follows
function GroupSync.goneMark(sources, path)
    local source = sources[1]
    if #sources > 1 then return _("no longer in sync") end
    if source.kind == "data" and groups().placeHolds(source, path) then
        return source.field == "series" and _("not in the series")
            or source.field == "authors" and _("not by this author")
            or _("not with this keyword")
    end
    if source.name then return _("not in the collection") end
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
