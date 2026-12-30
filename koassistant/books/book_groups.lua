--[[--
Book groups (xray_ecosystem_plan.md item 46, ref #90).

A group is a named list of documents. By default it is ORDERED — the order is
the reading/spoiler order and the single ordering truth for every consumer:
merge suggestions (earlier feeds later), prev/next artifact navigation, and
the future series X-Ray ("build through volume N").

An UNORDERED group (`ordered = false`, round 27 — maintainer: "a group that
isn't forced to be a series") is the same object with the sequence semantics
switched off: no predecessors, so no carry seed, no pre-create fold ask, no
series chain, no "comes LATER" direction warning. Everything else — shared
navigation, per-member merges, the group as a library-chat launch surface —
is identical. `predecessorsOf` is the ONE chokepoint the sequence features
read, so the gate lives there rather than in each caller.

Storage: settings_dir/koassistant_book_groups.lua via LuaSettings —
{ version = 1, next_id = N, groups = { { id, name, ordered, books = {…} } } }.
An id is the time and a number (Constants.newId). Until v0.27 it was "g" and a
number counted up in `next_id`, so an old one may stand for another group on
another device (settings_join.lua); `next_id` is kept for an older version.
`ordered` is absent on every pre-round-27 group and nil means TRUE — existing
groups keep series behavior untouched.
A settings-dir FILE (not a G_reader_settings key) because groups are
user-authored data the backup manager must cover; global keys are
rebuildable-index territory. Registered in koassistant/storage/storage_registry.lua.

Path identity: file paths, re-keyed on MOVE by the DocSettings.updateLocation
patch (main.lua). COPY does not join groups (a duplicate file is not a series
member); DELETE keeps the entry — missing files show "(missing)" and are
removed manually, never auto-pruned (a book on a removed SD card must not
fall out of its series). Index rebuild/prune must NOT touch groups.

A group can keep in step with folders, KOReader collections, and series, authors
or keywords that books name themselves (B105), as many of them as the reader
likes (B1200): the `follow` record, its upkeep on every change of the books and
on every move is here ("What a group follows", below); looking at the places and
adding what is new is koassistant/books/group_sync.lua. A look only ever ADDS: a
book that is gone from its folder stays a member, marked, until the reader takes
it out.

Pure-loadable: UI-free; disk access goes through LuaSettings lazily.
]]

local logger = require("koassistant.core.logger")

local BookGroups = {}

local settings  -- lazy LuaSettings handle
local stamp     -- the file as this session last read or wrote it (freshen)
local as_lists  -- the groups of that handle have their sources in lists (listSources)

local function fileStamp()
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    local a = ok and lfs.attributes(BookGroups.filePath())
    return type(a) == "table" and (tostring(a.modification) .. ":" .. tostring(a.size)) or "-"
end

local function store()
    if not settings then
        local LuaSettings = require("luasettings")
        stamp = fileStamp()
        settings, as_lists = LuaSettings:open(BookGroups.filePath()), nil
    end
    return settings
end

--- The groups file was replaced on disk (a restore): drop the session's
--- handle, so the next read opens the file as it is now. Kept, the handle
--- still held the groups from before the restore and the next group change
--- wrote those back over the restored file (audit 2026-11-12).
function BookGroups.reload()
    settings = nil
end

--- The groups file as it is on disk now, if something else wrote it since
--- this session last did (a sync tool, a second reader of the same folder).
--- For a write no hand stands behind: a group that keeps in step with a
--- folder calls this before it looks. Every change is saved at once, so
--- there is nothing of ours to lose.
function BookGroups.freshen()
    if settings and stamp and fileStamp() ~= stamp then settings = nil end
end

--- Test seam: inject a fake LuaSettings-like handle (readSetting/saveSetting/flush).
function BookGroups._setStoreForTests(s)
    settings, stamp, as_lists = s, nil, nil
end

-- One thing a group follows, as `follow.sources` holds it ("What a group follows")
local SOURCE_FIELDS = { "kind", "path", "subfolders", "name", "field", "value" }

--- A group of the days (2026-12-24 to 30, never released) when it could follow
--- one thing alone, kept in `follow` itself: from here on a list of one.
function BookGroups.listSources(group)
    local follow = group.follow
    if type(follow) ~= "table" or type(follow.sources) == "table" then return end
    local source = {}
    for _idx, name in ipairs(SOURCE_FIELDS) do source[name], follow[name] = follow[name], nil end
    follow.sources = { source }
end

local function load()
    local data = store():readSetting("book_groups")
    if type(data) ~= "table" or type(data.groups) ~= "table" then
        data = { version = 1, next_id = 1, groups = {} }
    end
    data.next_id = tonumber(data.next_id) or 1
    if not as_lists then
        as_lists = true
        for _idx, group in ipairs(data.groups) do BookGroups.listSources(group) end
    end
    return data
end

local function save(data)
    store():saveSetting("book_groups", data)
    store():flush()
    if stamp then stamp = fileStamp() end
end

--- All groups, in creation order. Returns the live stored array — treat as
--- read-only; mutate through the API below.
--- @return table Array of { id, name, books }
function BookGroups.all()
    return load().groups
end

function BookGroups.byId(id)
    for _idx, group in ipairs(load().groups) do
        if group.id == id then return group end
    end
    return nil
end

--- @return table The created group
function BookGroups.create(name)
    local data = load()
    local taken = {}
    for _idx, group in ipairs(data.groups) do taken[group.id] = true end
    local group = {
        id = require("koassistant.core.constants").newId("g", taken),
        name = (type(name) == "string" and name ~= "") and name or "?",
        books = {},
    }
    data.groups[#data.groups + 1] = group
    save(data)
    return group
end

function BookGroups.rename(id, name)
    if type(name) ~= "string" or name == "" then return false end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            group.name = name
            save(data)
            return true
        end
    end
    return false
end

-- Group KINDS (round 30). Two independent capabilities are in play — is there
-- an ORDER (predecessors, spoiler clamp, chain folds, carry seed) and is
-- cross-book KNOWLEDGE SHARING wanted (fold offers, group-level artifacts) —
-- and only three of the four combinations are useful, so this is one 3-way
-- choice rather than two switches:
--   series  = order + sharing   (the default, and every pre-existing group)
--   project = sharing, no order (siblings on a shared subject: fan-in folds,
--             no "earlier feeds later", no spoiler direction)
--   plain   = neither           (navigation and manual per-book merges only)
BookGroups.KIND_SERIES = "series"
BookGroups.KIND_PROJECT = "project"
BookGroups.KIND_PLAIN = "plain"

local VALID_KINDS = {
    [BookGroups.KIND_SERIES] = true,
    [BookGroups.KIND_PROJECT] = true,
    [BookGroups.KIND_PLAIN] = true,
}

--- This group's kind, resolved for groups written before the field existed.
--- Absent kind + absent `ordered` = SERIES (what every group has always been).
--- Absent kind + `ordered = false` = PLAIN: round 27's switch turned the
--- sequence features off and granted nothing in return, so it must NOT silently
--- become a project and start offering folds it never offered.
--- @param group table|nil
--- @return string kind
function BookGroups.kindOf(group)
    if not group then return BookGroups.KIND_SERIES end
    if VALID_KINDS[group.kind] then return group.kind end
    if group.ordered == false then return BookGroups.KIND_PLAIN end
    return BookGroups.KIND_SERIES
end

--- Does this group carry a reading ORDER? THE sequence chokepoint's input —
--- predecessorsOf reads it, so every sequence feature follows from here.
--- @param group table|nil
--- @return boolean
function BookGroups.isOrdered(group)
    return BookGroups.kindOf(group) == BookGroups.KIND_SERIES
end

--- Does this group share knowledge across its members (fold offers)?
--- @param group table|nil
--- @return boolean
function BookGroups.sharesKnowledge(group)
    local kind = BookGroups.kindOf(group)
    return kind == BookGroups.KIND_SERIES or kind == BookGroups.KIND_PROJECT
end

--- Change hook (S4, ref #90): main.lua registers a function(group_id) that
--- re-seeds the members' carried lists after a membership, order or kind
--- change (setOrdered delegates to setKind, so it is covered). Called AFTER
--- the store write; a failing hook never reaches the caller.
BookGroups.on_change = nil
local function notify(group_id)
    if type(BookGroups.on_change) == "function" then
        pcall(BookGroups.on_change, group_id)
    end
end

-- Which series counts for each book that is in more than one (seriesOf), by
-- the list's order as it stands
local function seriesPicks(data)
    local first, picks = {}, {}
    for _idx, group in ipairs(data.groups) do
        for _idx2, path in ipairs(BookGroups.isOrdered(group) and group.books or {}) do
            if first[path] then picks[path] = first[path] else first[path] = group.id end
        end
    end
    return picks
end

-- The list was put in another order: a series that now counts in place of
-- another one gives its books their carried lists anew
local function notifyPicks(before, data)
    local told = {}
    for path, id in pairs(seriesPicks(data)) do
        if before[path] ~= id and not told[id] then
            told[id] = true
            notify(id)
        end
    end
end

--- Set the group's kind (round 30).
--- @param id string
--- @param kind string One of KIND_SERIES / KIND_PROJECT / KIND_PLAIN
--- @return boolean changed
function BookGroups.setKind(id, kind)
    if not VALID_KINDS[kind] then return false end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            -- `kind` is the truth. `ordered` is written alongside purely as a
            -- back-compat mirror for anything (or any older build) still
            -- reading the round-27 field; kindOf prefers `kind`, so the two
            -- can never be consulted in the wrong order.
            group.kind = kind
            if kind == BookGroups.KIND_SERIES then
                group.ordered = nil
            else
                group.ordered = false
            end
            save(data); notify(id)
            return true
        end
    end
    return false
end

--- Round 27 API kept for callers that only care about the sequence switch:
--- true → series, false → plain. Delegates so there is ONE write path.
--- @return boolean changed
function BookGroups.setOrdered(id, ordered)
    return BookGroups.setKind(id,
        ordered == false and BookGroups.KIND_PLAIN or BookGroups.KIND_SERIES)
end

function BookGroups.remove(id)
    local data = load()
    for i, group in ipairs(data.groups) do
        if group.id == id then
            local books = {}
            for j, p in ipairs(group.books) do books[j] = p end
            table.remove(data.groups, i)
            save(data)
            -- G1: the members' follow-group markers for this group die with it
            if type(BookGroups.on_removed) == "function" then
                pcall(BookGroups.on_removed, id, books)
            end
            return true
        end
    end
    return false
end

-- ── Group-level settings (G1, docs/group_hub_plan.md §2.1) ──────────────────
-- `group.settings = { [sidecar key] = value }`: the value every member that
-- FOLLOWS the group reads (the book side holds a follow-group marker, see
-- koassistant/storage/book_store.lua). The same keys and values as the per-book
-- settings — nothing new is defined here. Display order/membership hooks do
-- not fire for these: nothing about the books changes at write time; the
-- apply step (koassistant/books/group_settings.lua) writes the markers.

--- @return any The group's value for the key (nil = not set / unknown group)
function BookGroups.getSetting(id, key)
    local group = BookGroups.byId(id)
    local gs = group and group.settings
    if type(gs) ~= "table" then return nil end
    return gs[key]
end

--- Set (nil = clear) the group's value for a key. @return boolean changed
function BookGroups.setSetting(id, key, value)
    if type(key) ~= "string" or key == "" then return false end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            group.settings = group.settings or {}
            if group.settings[key] == value and type(value) ~= "table" then return false end
            group.settings[key] = value
            if next(group.settings) == nil then group.settings = nil end
            save(data)
            return true
        end
    end
    return false
end

--- Copy of the group's settings table ({} when none).
function BookGroups.settingsOf(id)
    local out = {}
    local group = BookGroups.byId(id)
    for k, v in pairs(group and group.settings or {}) do out[k] = v end
    return out
end

--- Hooks: on_leave(group_id, path) after a book leaves a group,
--- on_removed(group_id, books) after a group is deleted — main.lua turns the
--- book's markers for that group into follow-global.
BookGroups.on_leave = nil
BookGroups.on_removed = nil

--- The groups file (a stamp for memos that depend on group values).
function BookGroups.filePath()
    local DataStorage = require("datastorage")
    return DataStorage:getSettingsDir() .. "/koassistant_book_groups.lua"
end

--- Position of a group in the list (G0 round 3: the Groups list's manual
--- order). @return integer|nil index, integer count
function BookGroups.groupIndex(id)
    local list = load().groups
    for i, group in ipairs(list) do
        if group.id == id then return i, #list end
    end
    return nil, #list
end

--- Move a group to an absolute 1-based position in the list, clamped. The
--- books stay as they are; a series that now counts for a book of two
--- (seriesOf) fires on_change.
--- @return boolean moved
function BookGroups.moveGroupTo(id, pos)
    local n = tonumber(pos)
    if not n then return false end
    local data = load()
    for i, group in ipairs(data.groups) do
        if group.id == id then
            local j = math.max(1, math.min(#data.groups, math.floor(n)))
            if j == i then return false end
            local picks = seriesPicks(data)
            table.remove(data.groups, i)
            table.insert(data.groups, j, group)
            save(data)
            notifyPicks(picks, data)
            return true
        end
    end
    return false
end

--- Move a group by delta positions (-1 = up, 1 = down), clamped.
--- @return boolean moved
function BookGroups.moveGroup(id, delta)
    local i = BookGroups.groupIndex(id)
    if not i then return false end
    return BookGroups.moveGroupTo(id, i + (tonumber(delta) or 0))
end

--- Sort the list once (G0 rounds 4+6, maintainer: sorting is an ACTION on
--- the stored order, not a second state — groups can still be moved by hand
--- afterwards). mode "name" = by name; "kind" = series, project, plain, then
--- name. Case-insensitive, ties by id so the result is stable. name_fn(group)
--- → the display name (the UI's canon; nil = raw name). on_change as for
--- moveGroupTo.
function BookGroups.sortGroups(mode, name_fn)
    local rank = { [BookGroups.KIND_SERIES] = 1, [BookGroups.KIND_PROJECT] = 2, [BookGroups.KIND_PLAIN] = 3 }
    local data = load()
    local picks = seriesPicks(data)
    table.sort(data.groups, function(a, b)
        if mode == "kind" then
            local ra, rb = rank[BookGroups.kindOf(a)] or 9, rank[BookGroups.kindOf(b)] or 9
            if ra ~= rb then return ra < rb end
        end
        local na = (name_fn and name_fn(a) or a.name or ""):lower()
        local nb = (name_fn and name_fn(b) or b.name or ""):lower()
        if na ~= nb then return na < nb end
        return tostring(a.id) < tostring(b.id)
    end)
    save(data)
    notifyPicks(picks, data)
end

--- One line's worth of a name for a dialog title (ButtonDialog titles WRAP,
--- they never truncate — a long book or group name used to push the buttons
--- down the screen). UTF-8 safe; trailing spaces dropped before the ellipsis.
function BookGroups.shortName(text, max_chars)
    if type(text) ~= "string" then return "" end
    max_chars = max_chars or 40
    local n, cut = 0, nil
    for pos in text:gmatch("()[\1-\127\194-\244][\128-\191]*") do
        n = n + 1
        if n > max_chars then cut = pos break end
    end
    if not cut then return text end
    return (text:sub(1, cut - 1):gsub("%s+$", "")) .. "\u{2026}"
end

local function indexOf(group, path)
    for i, p in ipairs(group.books or {}) do
        if p == path then return i end
    end
    return nil
end

-- ── What a group follows (B105, B1200) ──────────────────────────────────────
-- `group.follow`, absent on a group that follows nothing:
--   sources = { source, ... }, as the reader added them, each one of
--     kind = "folder", path, subfolders = true (or absent)
--     kind = "collection", name (KOReader's own name for it)
--     kind = "data", field = "series" | "authors" | "keywords", value, and where
--          to look: path (a folder, always with its subfolders) or name (a
--          collection): the books there that say so of themselves
--          (koassistant/books/book_details.lua)
--   own  = { [path] = true }  members that came from no source: added by hand,
--          or in the group before it followed anything. Never marked as gone
--   out  = { [path] = true }  books of a source the reader took out of the
--          group. No look at any source brings them back; adding one by hand does
--   new  = { [path] = true }  joined by themselves since the reader last
--          opened the group's hub
--   settings = false          a book that joins by itself takes none of the
--          group's settings (absent = it does)
-- A path or a name is this device's; a group that a backup or a sync tool
-- brought to another device follows a folder of the same path there, and
-- nothing where there is none.

-- A path as the file system spells it (Android knows one folder by two
-- names); nil when there is no such file to ask about.
local function realOf(path)
    local ok, ffiutil = pcall(require, "ffi/util")
    if not ok or type(ffiutil.realpath) ~= "function" then return nil end
    local ok_real, real = pcall(ffiutil.realpath, path)
    return ok_real and real or nil
end

-- KOReader's list of a collection; nil when there is none of that name
local function collectionOf(name)
    local ok, ReadCollection = pcall(require, "readcollection")
    local coll = ok and type(ReadCollection.coll) == "table" and ReadCollection.coll[name]
    return type(coll) == "table" and coll or nil
end

--- Does this path lie in the place a source is or looks in, by its name alone?
--- A folder: the file lies in it; a collection: it is on KOReader's list. No
--- folder is read, so a file deleted from the folder still counts
--- (GroupSync.isGone asks for the file as well).
--- @param source table one of a group's sources, or a place { path } or { name }
--- @return boolean
function BookGroups.placeHolds(source, path)
    if type(source) ~= "table" or type(path) ~= "string" then return false end
    local function held(p)
        if source.name then
            local coll = collectionOf(source.name)
            return coll ~= nil and coll[p] ~= nil
        end
        if not require("koassistant.storage.doc_settings").inFolder(p, source.path) then return false end
        return source.kind == "data" or source.subfolders == true or p:find("/", #source.path + 2, true) == nil
    end
    if held(path) then return true end
    local real = realOf(path)
    return real ~= nil and real ~= path and held(real)
end

--- Does the source hold this book? The place does, and where the group goes by
--- a series, an author or a keyword, the book says so.
--- @param source table one of a group's sources
--- @return boolean|nil nil = the place holds it, and what it says of itself was
---   not read yet
function BookGroups.sourceHolds(source, path)
    if not BookGroups.placeHolds(source, path) then return false end
    if source.kind ~= "data" then return true end
    local BookDetails = require("koassistant.books.book_details")
    local details = BookDetails.of(path) or BookDetails.of(realOf(path) or path)
    if not details then return nil end
    return BookDetails.says(details, source.field, source.value)
end

-- Does any source hold it? (nil = none is known to, and one could not say yet)
local function anyHolds(follow, path)
    local answer = false
    for _idx, source in ipairs(follow.sources) do
        local holds = BookGroups.sourceHolds(source, path)
        if holds then return true end
        if holds == nil then answer = nil end
    end
    return answer
end

local function setIn(follow, name, path, value)
    follow[name] = follow[name] or {}
    follow[name][path] = value
    if next(follow[name]) == nil then follow[name] = nil end
end

-- The reader put a book into the group: one they had taken out may stay
-- again, and one that no source holds is theirs
local function noteAdded(group, path)
    local follow = group.follow
    if type(follow) ~= "table" then return end
    setIn(follow, "out", path, nil)
    if not anyHolds(follow, path) then setIn(follow, "own", path, true) end
end

-- The reader took a book out: it stays out while a source holds it
local function noteRemoved(group, path)
    local follow = group.follow
    if type(follow) ~= "table" then return end
    setIn(follow, "own", path, nil)
    setIn(follow, "new", path, nil)
    if anyHolds(follow, path) ~= false then setIn(follow, "out", path, true) end
end

-- The three lists beside the members know the books by path too.
-- rename(path) -> its new path, or nil when it did not move
local function rekeyFollow(group, rename)
    local follow = group.follow
    if type(follow) ~= "table" then return false end
    local changed = false
    for _idx, name in ipairs({ "own", "out", "new" }) do
        local moved = {}
        for p in pairs(follow[name] or {}) do
            local to = rename(p)
            if to and to ~= p then moved[p] = to end
        end
        for from, to in pairs(moved) do
            follow[name][from] = nil
            follow[name][to] = true
            changed = true
        end
    end
    return changed
end

--- What a group follows, as stored (read it, never write it); nil = nothing.
function BookGroups.followOf(id)
    local group = BookGroups.byId(id)
    return group and type(group.follow) == "table" and group.follow or nil
end

--- The things a group follows, as stored ({} = none).
--- @param group table|nil
function BookGroups.sourcesOf(group)
    return group and type(group.follow) == "table" and group.follow.sources or {}
end

--- The groups that follow this very folder (not one above it, nor what some of
--- the books in it say of themselves), in the order of the groups list.
function BookGroups.followersOf(folder)
    local out = {}
    local real = type(folder) == "string" and (realOf(folder) or folder):gsub("/+$", "") or nil
    for _idx, group in ipairs(real and load().groups or {}) do
        for _s, source in ipairs(BookGroups.sourcesOf(group)) do
            if source.kind == "folder" and source.path == real then
                out[#out + 1] = group
                break
            end
        end
    end
    return out
end

-- A source as a group keeps it; nil when it names nothing
local function sourceOf(given)
    local source = { kind = given.kind }
    if given.kind == "data" then
        if type(given.field) ~= "string" or not BookGroups.normalizeSeries(given.value) then return nil end
        source.field, source.value = given.field, given.value
    end
    if given.kind == "collection" or given.name ~= nil then
        if type(given.name) ~= "string" or given.name == "" then return nil end
        source.name = given.name
        return source
    end
    if type(given.path) ~= "string" then return nil end
    source.path = (realOf(given.path) or given.path):gsub("/+$", "")
    if source.path == "" then return nil end
    if given.kind ~= "data" then
        source.kind, source.subfolders = "folder", given.subfolders and true or nil
    end
    return source
end

-- That folder, that collection, or that series, author or keyword, looked for in
-- the same place
local function sameSource(a, b)
    if a.kind ~= b.kind or a.name ~= b.name or a.path ~= b.path then return false end
    local fold = BookGroups.normalizeSeries
    return a.kind ~= "data" or a.field == b.field and fold(a.value) == fold(b.value)
end

local function sourceAt(follow, source)
    for i, one in ipairs(type(follow) == "table" and follow.sources or {}) do
        if sameSource(one, source) then return i end
    end
end

--- Does the group follow this already? Subfolders do not count.
--- @param source table as addSource takes it
--- @return table|nil the source as the group keeps it
function BookGroups.hasSource(id, source)
    local follow, wanted = BookGroups.followOf(id), sourceOf(source)
    return follow and wanted and follow.sources[sourceAt(follow, wanted)] or nil
end

--- The group that is made of this series, author or keyword already, looking in
--- the same place: it follows that and nothing else.
--- @param source table { kind = "data", field, value, path or name }
function BookGroups.followerOf(source)
    local wanted = sourceOf(source)
    for _idx, group in ipairs(wanted and load().groups or {}) do
        local sources = BookGroups.sourcesOf(group)
        if #sources == 1 and sameSource(sources[1], wanted) then return group end
    end
    return nil
end

-- What no source holds is the reader's own from here on (`all` = every member,
-- else those that are theirs already), what one holds is not
local function settleOwn(group, all)
    local follow = group.follow
    for _idx, p in ipairs(group.books) do
        local theirs = all or follow.own ~= nil and follow.own[p] == true
        setIn(follow, "own", p, theirs and not anyHolds(follow, p) or nil)
    end
end

local function withGroup(id, fn)
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            local result = fn(group)
            if result then save(data) end
            return result
        end
    end
end

--- Let a group follow one thing more. The books it has and no source holds count
--- as the reader's own. Nothing joins here: that is the next look.
--- @param source table { kind = "folder", path, subfolders },
---   { kind = "collection", name } or { kind = "data", field, value, path or name }
--- @return table|nil the source as the group keeps it; nil = it names nothing
function BookGroups.addSource(id, source)
    local new = sourceOf(source)
    return new and withGroup(id, function(group)
        local first = type(group.follow) ~= "table"
        if first then group.follow = { sources = {} } end
        local sources = group.follow.sources
        sources[sourceAt(group.follow, new) or #sources + 1] = new
        settleOwn(group, first)
        return new
    end) or nil
end

--- One of the things a group follows counts its subfolders from here on or no
--- longer does, or a series, an author or a keyword is looked for in another
--- place. What came from it goes on being its: the books of the subfolders are
--- gone from it once those do not count.
--- @param source table the source as it is now
--- @param to table as addSource takes it
--- @return table|nil the source as the group keeps it now
function BookGroups.changeSource(id, source, to)
    local new = sourceOf(to)
    return new and withGroup(id, function(group)
        local at = sourceAt(group.follow, source)
        if not at then return nil end
        local sources = group.follow.sources
        for i = #sources, 1, -1 do
            -- (looked for in that place already)
            if i ~= at and sameSource(sources[i], new) then
                table.remove(sources, i)
                if i < at then at = at - 1 end
            end
        end
        sources[at] = new
        settleOwn(group)
        return new
    end) or nil
end

--- A group stops following one thing. Its books stay, and those that nothing
--- else holds are the reader's own from here on.
--- @return boolean changed
function BookGroups.dropSource(id, source)
    return withGroup(id, function(group)
        local follow = group.follow
        local at = sourceAt(follow, source)
        if not at then return false end
        table.remove(follow.sources, at)
        if #follow.sources == 0 then
            group.follow = nil
            return true
        end
        settleOwn(group, true)
        -- (what nothing can bring any more is not left out of anything)
        for p in pairs(follow.out or {}) do
            if anyHolds(follow, p) == false then setIn(follow, "out", p, nil) end
        end
        return true
    end) == true
end

--- The reader chose some of a source's books and wants the new ones from here on:
--- those of `list` the group does not have count as taken out.
function BookGroups.leaveOut(id, list)
    return withGroup(id, function(group)
        local follow, any = group.follow, false
        if type(follow) ~= "table" then return false end
        for _l, p in ipairs(list or {}) do
            if not indexOf(group, p) and not (follow.out and follow.out[p]) then
                setIn(follow, "out", p, true)
                any = true
            end
        end
        return any
    end) == true
end

--- Whether a book that joins by itself takes the group's settings.
--- @return boolean changed
function BookGroups.setFollowSettings(id, on)
    return withGroup(id, function(group)
        local value = nil
        if on == false then value = false end
        if type(group.follow) ~= "table" or group.follow.settings == value then return false end
        group.follow.settings = value
        return true
    end) == true
end

-- A book the reader took out that no source lists any more: is it to be
-- forgotten, so that it counts as new when it comes back? Its file was deleted, or
-- the reader dropped it from a collection. A collection forgets a book whose card
-- is out, so there the file has to be there to say so; and what cannot be read now
-- says nothing.
local function isForgotten(follow, path)
    local in_folder, by_list = false, false
    for _idx, source in ipairs(follow.sources) do
        if source.name then
            if not collectionOf(source.name) or BookGroups.placeHolds(source, path) then return false end
            by_list = true
        elseif require("koassistant.storage.doc_settings").inFolder(path, source.path) then
            if require("libs/libkoreader-lfs").attributes(source.path, "mode") ~= "directory" then return false end
            in_folder = true
        end
    end
    if BookGroups.fileExists(path) then return by_list and not in_folder end
    return in_folder or not by_list
end

--- What a look at one source found: `list` = every book it holds now. The ones
--- the group lacks go to its end, in the list's order or in the one `sort` puts
--- them in, or each to its `place`, in one write (and one notify); never one
--- the reader took out, and never a second copy of a member that is stored
--- under another spelling of the same folder. A member leaves only by the
--- reader's hand. Nothing new = no write, but for the upkeep of the lists: a
--- taken-out book that is gone from everything is forgotten, and a book of the
--- reader's own that now lies in the source is the source's.
--- @param list table paths, as the source holds them (never of a source that
---   could not be read)
--- @param how table|nil { sort = function(paths) in place; place =
---   function(books, path) -> number|nil (nil = at the end); some = true: the
---   source may hold more than the list, so nothing follows from what it lacks }
--- @return table the paths that joined, in order
function BookGroups.joinFromSource(id, list, how)
    how = how or {}
    local joined = {}
    withGroup(id, function(group)
        local follow = group.follow
        if type(follow) ~= "table" then return false end
        local member, held, changed = {}, {}, false
        for _b, p in ipairs(group.books) do member[p] = true end
        for _l, p in ipairs(list) do held[p] = true end
        for p in pairs(follow.out or {}) do
            if not how.some and not held[p] and isForgotten(follow, p) then
                follow.out[p] = nil
                changed = true
            end
        end
        for p in pairs(follow.own or {}) do
            if held[p] then
                follow.own[p] = nil
                changed = true
            end
        end
        local fresh = {}
        for _l, p in ipairs(list) do
            if not member[p] and not (follow.out and follow.out[p]) then fresh[#fresh + 1] = p end
        end
        if #fresh > 0 then
            if how.sort then how.sort(fresh) end
            local same_file, any = {}, false
            local function known(p)
                local real = not held[p] and realOf(p)
                if real then same_file[real], any = true, true end
            end
            for _b, p in ipairs(group.books) do known(p) end
            for p in pairs(follow.out or {}) do known(p) end
            for _f, p in ipairs(fresh) do
                if not member[p] and not (any and same_file[realOf(p) or p]) then
                    member[p] = true
                    table.insert(group.books, how.place and how.place(group.books, p) or #group.books + 1, p)
                    joined[#joined + 1] = p
                    setIn(follow, "new", p, true)
                end
            end
        end
        for _n, name in ipairs({ "own", "out" }) do
            if follow[name] and next(follow[name]) == nil then follow[name] = nil end
        end
        return #joined > 0 or changed
    end)
    if #joined > 0 then notify(id) end
    return joined
end

--- How many books joined by themselves since the group's hub was last open.
function BookGroups.newCount(group)
    local n = 0
    for _p in pairs(group and type(group.follow) == "table" and group.follow.new or {}) do n = n + 1 end
    return n
end

--- The reader opens the group's hub: the books that joined by themselves
--- since the last time, and from here on they are no longer new.
--- @return table { [path] = true }
function BookGroups.takeNew(id)
    local new
    withGroup(id, function(group)
        if type(group.follow) ~= "table" or not group.follow.new then return false end
        new, group.follow.new = group.follow.new, nil
        return true
    end)
    return new or {}
end

--- Forget which books the reader took out: the next look brings them back.
--- @return number how many there were
function BookGroups.letBackIn(id)
    local n = 0
    withGroup(id, function(group)
        if type(group.follow) ~= "table" or not group.follow.out then return false end
        for _p in pairs(group.follow.out) do n = n + 1 end
        group.follow.out = nil
        return true
    end)
    return n
end

--- Which books of a group came from what it follows, where it also has some the
--- reader added: { [path] = true }, else nil (then there is nothing to tell apart).
function BookGroups.fromSources(group)
    local own = group and type(group.follow) == "table" and group.follow.own
    if not own then return nil end
    local came, some, theirs = {}, false, false
    for _idx, p in ipairs(group.books) do
        if own[p] then theirs = true else came[p], some = true, true end
    end
    return some and theirs and came or nil
end

--- KOReader renamed a collection: the groups that follow it follow it on.
--- @return number groups
function BookGroups.collectionRenamed(old_name, new_name)
    if type(old_name) ~= "string" or type(new_name) ~= "string" then return 0 end
    local data = load()
    local n = 0
    for _idx, group in ipairs(data.groups) do
        local any = false
        for _s, source in ipairs(BookGroups.sourcesOf(group)) do
            if source.name == old_name then source.name, any = new_name, true end
        end
        if any then n = n + 1 end
    end
    if n > 0 then save(data) end
    return n
end

--- Append a book (no duplicates; order = add order until reordered).
--- @return boolean added
function BookGroups.addBook(id, path)
    if type(path) ~= "string" or path == "" then return false end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            if indexOf(group, path) then return false end
            group.books[#group.books + 1] = path
            noteAdded(group, path)
            save(data); notify(id)
            return true
        end
    end
    return false
end

--- Add several books in one write (the sweep of 2026-11-06: the add flows
--- saved and notified once per book, a whole folder of fifty rewriting the
--- file fifty times). Books already in the group are skipped.
--- @param place function|nil (books, path) -> number|nil where one goes (nil = at
---   the end)
--- @return table the paths added, in order
function BookGroups.addBooks(id, paths, place)
    local added = {}
    if type(paths) ~= "table" then return added end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            for _p, path in ipairs(paths) do
                if type(path) == "string" and path ~= "" and not indexOf(group, path) then
                    table.insert(group.books, place and place(group.books, path) or #group.books + 1, path)
                    noteAdded(group, path)
                    added[#added + 1] = path
                end
            end
            if #added > 0 then save(data); notify(id) end
            return added
        end
    end
    return added
end

--- Put the group's books in this order, in one write: the listed paths
--- first, in the list's order, then the unlisted ones as they were.
--- @return boolean changed
function BookGroups.setOrder(id, ordered_paths)
    if type(ordered_paths) ~= "table" then return false end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            local present, placed = {}, {}
            for _b, p in ipairs(group.books) do present[p] = true end
            local books = {}
            for _p, path in ipairs(ordered_paths) do
                if present[path] and not placed[path] then
                    placed[path] = true
                    books[#books + 1] = path
                end
            end
            for _b, p in ipairs(group.books) do
                if not placed[p] then books[#books + 1] = p end
            end
            local changed = false
            for i = 1, #books do
                if books[i] ~= group.books[i] then changed = true end
            end
            if not changed then return false end
            group.books = books
            save(data); notify(id)
            return true
        end
    end
    return false
end

function BookGroups.removeBook(id, path)
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            local i = indexOf(group, path)
            if not i then return false end
            table.remove(group.books, i)
            noteRemoved(group, path)
            save(data); notify(id)
            if type(BookGroups.on_leave) == "function" then
                pcall(BookGroups.on_leave, id, path)
            end
            return true
        end
    end
    return false
end

--- Take several books out in one write (the ones that are gone from the
--- folder the group follows).
--- @return number taken out
function BookGroups.removeBooks(id, paths)
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            local taken = {}
            for _p, path in ipairs(paths or {}) do
                local i = indexOf(group, path)
                if i then
                    table.remove(group.books, i)
                    noteRemoved(group, path)
                    taken[#taken + 1] = path
                end
            end
            if #taken == 0 then return 0 end
            save(data); notify(id)
            for _t, path in ipairs(taken) do
                if type(BookGroups.on_leave) == "function" then
                    pcall(BookGroups.on_leave, id, path)
                end
            end
            return #taken
        end
    end
    return 0
end

--- Move a book to an absolute 1-based position, clamped (kenken QoL, #90:
--- "Vol 15 definitely goes to rank 15" on 30-book groups).
--- @return boolean moved
function BookGroups.moveBookTo(id, path, pos)
    local n = tonumber(pos)
    if not n then return false end
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            local i = indexOf(group, path)
            if not i then return false end
            local j = math.max(1, math.min(#group.books, math.floor(n)))
            if j == i then return false end
            table.remove(group.books, i)
            table.insert(group.books, j, path)
            save(data); notify(id)
            return true
        end
    end
    return false
end

--- Move a book by delta positions (-1 = up/earlier, 1 = down/later), clamped.
--- @return boolean moved
function BookGroups.moveBook(id, path, delta)
    local data = load()
    for _idx, group in ipairs(data.groups) do
        if group.id == id then
            local i = indexOf(group, path)
            if not i then return false end
            local j = math.max(1, math.min(#group.books, i + (tonumber(delta) or 0)))
            if j == i then return false end
            table.remove(group.books, i)
            table.insert(group.books, j, path)
            save(data); notify(id)
            return true
        end
    end
    return false
end

--- Every group containing the path, in the Groups list's order.
function BookGroups.groupsFor(path)
    local out = {}
    for _idx, group in ipairs(load().groups) do
        if indexOf(group, path) then out[#out + 1] = group end
    end
    return out
end

--- THE series a book goes by: the first in the Groups list of those it is in,
--- whatever other groups stand above it. What came before it, where its
--- carried list starts from and which later books its lookups may open are
--- read there. A second series of the same book counts for none of it: the
--- two may tell their books in two orders (B419).
--- @return table|nil group
function BookGroups.seriesOf(path)
    for _idx, group in ipairs(BookGroups.groupsFor(path)) do
        if BookGroups.isOrdered(group) then return group end
    end
    return nil
end

--- The projects a book is in, in the Groups list's order: EVERY one of them
--- gives it the X-Rays of its other books, beside a series too (B419).
--- @return table groups
function BookGroups.projectsOf(path)
    local out = {}
    for _idx, group in ipairs(BookGroups.groupsFor(path)) do
        if BookGroups.kindOf(group) == BookGroups.KIND_PROJECT then out[#out + 1] = group end
    end
    return out
end

--- The series that count in place of this one for books it holds: they stand
--- above it in the Groups list (seriesOf).
--- @return table list { { group, count = how many of its books }, ... }
function BookGroups.seriesAbove(group)
    local out, at = {}, {}
    for _idx, path in ipairs(BookGroups.isOrdered(group) and group.books or {}) do
        local series = BookGroups.seriesOf(path)
        if series and series.id ~= group.id then
            local row = at[series.id]
            if not row then
                row = { group = series, count = 0 }
                at[series.id] = row
                out[#out + 1] = row
            end
            row.count = row.count + 1
        end
    end
    return out
end

--- Is another book earlier or later than this one? A series that holds both
--- says it, whichever groups stand above it; where two series disagree, the
--- first of them in the Groups list does.
--- @return string|nil "earlier" | "later" (nil = no series holds both), table|nil the series
function BookGroups.directionOf(path, other)
    if path == other then return nil end
    for _idx, group in ipairs(BookGroups.groupsFor(path)) do
        local j = BookGroups.isOrdered(group) and indexOf(group, other)
        if j then
            return j < indexOf(group, path) and "earlier" or "later", group
        end
    end
    return nil
end

function BookGroups.positionOf(group, path)
    return indexOf(group, path)
end

--- The words a carried row gives the book it comes from (#116, B393): in a
--- series the book's number ("Book 3"), short enough to sit whole beside a
--- role; otherwise the source title. The X-Ray browser's carried rows and
--- the picture popup's entry list (B537) share it.
--- @param book_file string|nil the book holding the carried rows
--- @return function label(stub) -> string text, boolean short
function BookGroups.carriedSourceLabeler(book_file)
    local _ = require("koassistant.core.gettext")
    local T = require("ffi/util").template
    local pos = {}
    for _idx, g in ipairs(BookGroups.groupsFor(book_file or "")) do
        if BookGroups.kindOf(g) == BookGroups.KIND_SERIES then
            for i, p in ipairs(g.books or {}) do
                if pos[p] == nil then pos[p] = i end
            end
        end
    end
    return function(stub)
        local n = type(stub.file) == "string" and pos[stub.file]
        if n then return T(_("Book %1"), n), true end
        return type(stub.source) == "string" and stub.source or "", false
    end
end

--- Ordered neighbors of a book in its FIRST containing group (a book in
--- several groups navigates along the first one — documented limitation).
--- @return string|nil prev_path, string|nil next_path, table|nil group
function BookGroups.neighbors(path)
    local group = BookGroups.groupsFor(path)[1]
    if not group then return nil, nil, nil end
    local i = indexOf(group, path)
    return group.books[i - 1], group.books[i + 1], group
end

--- Paths BEFORE the book in the series it goes by (seriesOf), in the series'
--- order (book 1 first) — the "fold in all earlier books" input.
--- THE sequence chokepoint (round 27): a book in no series has no "earlier",
--- so this returns nothing and every sequence feature downstream — the carry
--- seed, the pre-create fold ask, the series chain, the predecessor-gap note
--- — stands down without needing its own gate.
--- @return table paths, table|nil the series
function BookGroups.predecessorsOf(path)
    local group = BookGroups.seriesOf(path)
    if not group then return {}, nil end
    local out = {}
    for _idx, p in ipairs(group.books) do
        if p == path then break end
        out[#out + 1] = p
    end
    return out, group
end

--- The books that come after this one in its series: a book two of them hold
--- is judged by the first in the Groups list, as directionOf does.
--- @return table set { [file] = true }
function BookGroups.laterThan(path)
    local judged, later = { [path] = true }, {}
    for _idx, group in ipairs(BookGroups.groupsFor(path)) do
        if BookGroups.isOrdered(group) then
            local past = false
            for _idx2, p in ipairs(group.books) do
                if p == path then past = true end
                if not judged[p] then
                    judged[p] = true
                    if past then later[p] = true end
                end
            end
        end
    end
    return later
end

--- Books whose X-Rays may answer a lookup for this book, each once, in rank
--- order (S4, ref #90; B419): the earlier books of the series it goes by
--- (seriesOf), nearest first; the other books of every project it is in
--- (projectsOf), in the list's order; then, only when `both_ways`, the later
--- books of that series, nearest first, and last those a project holds that
--- come later in any series of this book. A plain group gives none.
--- @param path string
--- @param both_ways boolean|nil
--- @param in_group table|nil one of the book's groups, read in place of them all
--- @return table rows { { file, direction = "earlier"|"later"|nil }, ... }, the later ones at the end
function BookGroups.lookupBooksFor(path, both_ways, in_group)
    local series, projects
    if in_group then
        if not indexOf(in_group, path) then return {} end
        local kind = BookGroups.kindOf(in_group)
        series = kind == BookGroups.KIND_SERIES and in_group or nil
        projects = kind == BookGroups.KIND_PROJECT and { in_group } or {}
    else
        series, projects = BookGroups.seriesOf(path), BookGroups.projectsOf(path)
    end
    local out, listed = {}, { [path] = true }
    local function add(file, direction)
        if not file or listed[file] then return end
        listed[file] = true
        out[#out + 1] = { file = file, direction = direction }
    end
    local i = series and indexOf(series, path) or 1
    for j = i - 1, 1, -1 do add(series.books[j], "earlier") end
    local later = #projects > 0 and BookGroups.laterThan(path) or {}
    for _idx, project in ipairs(projects) do
        for _idx2, p in ipairs(project.books) do
            if not later[p] then add(p) end
        end
    end
    if both_ways then
        for j = i + 1, series and #series.books or 0 do add(series.books[j], "later") end
        for _idx, project in ipairs(projects) do
            for _idx2, p in ipairs(project.books) do
                if later[p] then add(p, "later") end
            end
        end
    end
    return out
end

--- updateLocation hook (main.lua patch): MOVE re-keys memberships; COPY does
--- not join groups; DELETE keeps the entry (missing-file policy above).
function BookGroups.updateForMove(old_path, new_path, copy)
    if copy or not new_path or not old_path then return end
    local data = load()
    local changed = false
    for _idx, group in ipairs(data.groups) do
        local i = indexOf(group, old_path)
        if i then
            -- The new path may already be a member (odd overwrite-move): drop
            -- the old slot instead of duplicating
            if indexOf(group, new_path) then
                table.remove(group.books, i)
            else
                group.books[i] = new_path
            end
            changed = true
        end
        if rekeyFollow(group, function(p) return p == old_path and new_path or nil end) then changed = true end
    end
    if changed then
        save(data)
        logger.info("KOAssistant BookGroups: re-keyed moved book in groups")
    end
end

--- A folder moved or renamed in KOReader's file browser (B507): every member
--- inside it follows, in its place in the order. A member whose new path is
--- already in the group drops its old slot, as a book's move does. A group
--- that follows the folder, or one inside it, follows it on, with no member
--- left in it too.
--- @return number members re-keyed
function BookGroups.updateForFolderMove(old_dir, new_dir)
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local function renamed(p) return movedPath(p, old_dir, new_dir) end
    local data = load()
    local count, changed = 0, false
    for _idx, group in ipairs(data.groups) do
        if rekeyFollow(group, renamed) then changed = true end
        for _s, source in ipairs(BookGroups.sourcesOf(group)) do
            local followed = source.path and renamed(source.path)
            if followed then source.path, changed = followed, true end
        end
        local books = group.books or {}
        for i = #books, 1, -1 do
            local new_path = movedPath(books[i], old_dir, new_dir)
            if new_path then
                if indexOf(group, new_path) then
                    table.remove(books, i)
                else
                    books[i] = new_path
                end
                count = count + 1
            end
        end
    end
    if count > 0 or changed then
        save(data)
        logger.info("KOAssistant BookGroups: re-keyed", count, "member(s) of a moved folder")
    end
    return count
end

--- Does the file exist on disk? (Missing members stay listed, marked.)
function BookGroups.fileExists(path)
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok or not lfs then return true end
    return lfs.attributes(path, "mode") == "file"
end

--- Display title + authors for any group member (G0 round 2: the Group Hub
--- names the members' authors in its subtitle): AI metadata override >
--- doc_props (custom-metadata overlay) > filename for the title; authors
--- straight from the effective doc_props, nil when unknown. ONE sidecar
--- read serves both.
--- @return string title, string|nil authors
function BookGroups.displayProps(path, ui)
    local title, authors
    local ok, ds = pcall(function()
        return require("koassistant.storage.doc_settings").resolve(path, ui)
    end)
    if ok and ds then
        local props = require("koassistant.storage.doc_settings").effectiveProps(ds:readSetting("doc_props"), path, ui) or {}
        title = props.display_title or props.title
        authors = props.authors
        local ok_ov, ov_title = pcall(function()
            return require("koassistant.books.book_settings").getMetadataOverride(ds)
        end)
        if ok_ov and ov_title ~= nil then title = ov_title end
    end
    if not title or title == "" then
        title = path:match("([^/]+)%.[^.]+$") or path:match("([^/]+)$") or path
    end
    if type(authors) ~= "string" or authors == "" then authors = nil end
    return title, authors
end

--- Display title for any group member: AI metadata override > doc_props >
--- filename. Same identity rule as the merge picker.
function BookGroups.displayTitle(path, ui)
    return (BookGroups.displayProps(path, ui))
end

--- Members as {title, authors, file} rows for the library machinery
--- (item 48(a) launch surface). Existing files only; identity rule = AI
--- metadata override > doc_props > filename, same as the merge picker.
function BookGroups.booksInfoFor(group, ui)
    local out = {}
    for _idx, path in ipairs((group and group.books) or {}) do
        if BookGroups.fileExists(path) then
            local title, author
            local ok, ds = pcall(function()
                return require("koassistant.storage.doc_settings").resolve(path, ui)
            end)
            if ok and ds then
                local props = require("koassistant.storage.doc_settings").effectiveProps(ds:readSetting("doc_props"), path, ui) or {}
                title = props.display_title or props.title
                author = props.authors
                if type(author) == "string" and author:find("\n") then
                    author = author:gsub("\n", ", ")
                end
                local ov_t, ov_a = require("koassistant.books.book_settings").getMetadataOverride(ds)
                if ov_t ~= nil then title = ov_t end
                if ov_a ~= nil then author = ov_a end
            end
            if not title or title == "" then
                title = path:match("([^/]+)%.[^.]+$") or path:match("([^/]+)$") or path
            end
            out[#out + 1] = { title = title, authors = author or "", file = path }
        end
    end
    return out
end

--- A series, an author or a keyword as it is compared: books of one series write
--- it with other capitals and spaces, or an accented letter in one piece or in two.
--- @param s any
--- @return string|nil nil for empty/non-string
function BookGroups.normalizeSeries(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    if s == "" then return nil end
    return require("koassistant.xray.xray_parser").foldCase(s)
end

--- Order merge-picker candidates by group relation to the current book
--- (item 46 "earlier feeds later"): predecessors first, NEAREST predecessor
--- on top (book N-1, then N-2, …), then later group-mates in group order,
--- then everything else in the order given (caller pre-sorts alphabetically).
--- Annotates group-mates in place: group_name, group_pos, group_direction
--- ("before"/"after") — the confirm dialog's directional warning reads these.
--- UNORDERED group (round 27): mates still lead the list, in group order, but
--- carry NO group_pos and NO group_direction — there is no "book 3 of 5" and
--- no "comes LATER" to warn about, and the empty direction is what keeps the
--- series-chain row out of the picker.
--- Pure when `groups` is passed (tests); defaults to the stored groups.
--- @param candidates table Array of { file, ... } (mutated: annotations only)
--- @param current_path string The target book
--- @param groups table|nil Override for tests
--- @param group_id string|nil Order by THIS group (multi-group books pick a
---   lens in the merge flow); default = first group containing current_path
--- @return table New sorted array (same candidate tables)
function BookGroups.orderCandidates(candidates, current_path, groups, group_id)
    groups = groups or load().groups
    local group, cur_pos
    for _idx, g in ipairs(groups) do
        local i = indexOf(g, current_path)
        if i and (not group_id or g.id == group_id) then group, cur_pos = g, i break end
    end
    local ordered = BookGroups.isOrdered(group)
    local before, after, rest = {}, {}, {}
    for _idx, cand in ipairs(candidates or {}) do
        local pos = group and indexOf(group, cand.file)
        if pos then
            cand.group_name = group.name
            if ordered then
                cand.group_pos = pos
                cand.group_direction = pos < cur_pos and "before" or "after"
            else
                cand.group_pos = nil
                cand.group_direction = nil
                cand.group_order = pos  -- list order only, never shown
            end
            if ordered and pos < cur_pos then before[#before + 1] = cand
            else after[#after + 1] = cand end
        else
            rest[#rest + 1] = cand
        end
    end
    table.sort(before, function(a, b) return a.group_pos > b.group_pos end)
    table.sort(after, function(a, b)
        return (a.group_pos or a.group_order or 0) < (b.group_pos or b.group_order or 0)
    end)
    local out = {}
    for _idx, list in ipairs({ before, after, rest }) do
        for _idx2, cand in ipairs(list) do out[#out + 1] = cand end
    end
    return out
end

return BookGroups
