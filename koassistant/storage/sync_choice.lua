--[[--
What the sync between devices carries, and of which books (B1129): the reader's
choice, one answer for all their devices.

On a device it lies where its other settings do:

  * for a book: its own value under KEY, or what a group it follows or its folder
    gives (true = it is synced, false = it is not, nothing = as for all books). So it
    is in a backup, and a file sync of the reader's own carries it too;
  * for all books, and for the two chat stores that are no book's: in this device's own
    file (BookSync.device().choice).

In the cloud folder it is records in the list of books (cloud_sync.lua), brought
together as the chats are (sync_join.lua): what is turned off on one device is off on
the others, whoever changed something last is heard, and an upload that got lost turns
nothing on again. Where two devices say different things and nobody knows which came
later, the answer that sends less stays. The records name a book by its code alone, so
a book that is left out has no title there.

An answer stands until the reader picks another one for that book, its group or its folder.
One that is merely not there any more (a folder renamed on a computer, a book that left the
folder or the group, a backup from before, a file sync's older copy) takes nothing back: the
book gets it as its own. Nor does an older one that comes back that way turn a book on.

    mode       { value = "chosen" }   only the books that say so; no record = all books
    chats      { value = false }      no chats, of whatever book
    results    { value = false }      no X-Rays, saved results, pinned answers
    notebooks  { value = true }       the notebooks too; as shipped they stay where they are
    b:<code>   { value = true, false or "none" }   one book, or a store ("general",
               "library"); "none" = as for all books, after it had another answer

@module koassistant.storage.sync_choice
]]

local SyncChoice = {}

--- What a book, a group or a folder says for itself.
SyncChoice.KEY = "koassistant_book_sync"

-- The kind of data each part of a place is (BookSync.PARTS)
local KIND_OF = { chats = "chats", ahead = "results", results = "results", notebooks = "notebooks" }
--- The kinds, and whether one is synced where nothing was picked for it. (A notebook is the
--- reader's own writing: only their word sends it)
SyncChoice.SHIPPED = { chats = true, results = true, notebooks = false }
-- The records that speak of all books
local ALL_BOOKS = { mode = true, chats = true, results = true, notebooks = true }
-- A book's record once the reader has put it back to what counts for all books. It stays in the
-- list: an older list that comes back would else have the last word, and turn the book on
local AS_ALL = "none"

local function bookSync() return require("koassistant.storage.book_sync") end
local function bookStore() return require("koassistant.storage.book_store") end

local function settingsOf(path)
    return bookStore().settings(path, nil, { no_migrate = true })
end
-- @param folder string as the file system spells it
local function isIn(path, folder)
    return require("koassistant.storage.doc_settings").inFolder(require("koassistant.books.folder_settings").realOf(path), folder)
end

-- ── On this device ───────────────────────────────────────────────────────────

-- { mode = "chosen", chats = false, results = false, notebooks = true|false, general = true|false,
--   library = true|false,
--   books = { [path] = true } those that were given an answer here,
--   picked = { [path] = { its answer }, [folder] = true } what the reader picked something for
--     since the last sync of all books }
local function picks()
    local device = bookSync().device()
    device.choice = device.choice or {}
    return device.choice
end

--- What was picked for all books ("mode", "chats", "results", "notebooks") or for a chat store
--- ("general", "library"); nil = nothing.
function SyncChoice.picked(name) return picks()[name] end

--- @param value any nil = back to what is shipped
function SyncChoice.pick(name, value)
    -- (a kind that is off as shipped is then off by the reader's word: without one, an upload
    -- that got lost would turn it on again)
    if value == nil and SyncChoice.SHIPPED[name] == false then value = false end
    picks()[name] = value
    SyncChoice.changed()
end

--- The reader changed on this device what is synced, wherever: the next sync looks at every
--- book, whichever one it was started for.
--- @param paths table|nil the books it was picked for
--- @param folder string|nil the folder it was picked for
function SyncChoice.changed(paths, folder)
    local all = picks()
    all.books, all.picked = all.books or {}, all.picked or {}
    -- (with its answer: an older copy of the book's settings may come over it before the sync)
    for _idx, picked in ipairs(paths or {}) do
        -- (twins have one file of settings: it was picked for all of them)
        for _jdx, path in ipairs(bookSync().withTwins(picked)) do
            all.books[path], all.picked[path] = true, { SyncChoice.saidOf(path) }
        end
    end
    if folder then
        all.picked[folder] = true
        -- (what a book of it says is the folder's later word, or its own as before)
        for path in pairs(all.picked) do
            if isIn(path, folder) then all.picked[path] = true end
        end
    end
    bookSync().device().choice_changed = require("koassistant.storage.sync_join").newMark()
    bookSync().saveDevice()
end

--- This device's word on a place: what the reader picked for it since the last sync, for itself
--- or for its folder; without a pick what it says now.
--- @return boolean|nil its answer, boolean whether it was picked
function SyncChoice.wordOf(path)
    local said, picked = SyncChoice.saidOf(path), picks().picked or {}
    -- (what a chat store has changes by a pick alone)
    if bookSync().STORE_CODES[path] or picked[path] == true then return said, true end
    if next(picked) == nil then return said, false end
    if picked[path] then return picked[path][1], true end
    local at = require("koassistant.books.folder_settings").realOf(path)
    while at do
        if picked[at] then return said, true end
        at = at:match("^(.+)/[^/]*$")
    end
    return said, false
end

--- A sync of all books is through.
--- @param mark string|nil device().choice_changed as it was when it began: what was changed
---   meanwhile waits for the next
function SyncChoice.settled(mark)
    local device = bookSync().device()
    if device.choice_changed ~= mark then return end
    -- (the word on what is on a card that is out waits for the card)
    local left = {}
    for path, word in pairs(picks().picked or {}) do
        if not require("libs/libkoreader-lfs").attributes(path, "mode")
                and require("koassistant.books.folder_settings").mayBeOut(path) then
            left[path] = word
        end
    end
    device.choice_changed, picks().picked = nil, next(left) and left or nil
end

--- Back to what is shipped for all books, on a device whose sync has ended (a fresh start).
--- What a book, a group or a folder says stays with it, as their other settings do.
function SyncChoice.reset()
    local device = bookSync().device()
    if next(picks()) == nil and not device.choice_changed then return end
    device.choice, device.choice_changed = { books = picks().books }, nil
    bookSync().saveDevice()
end

--- The own answer of some books, picked by the reader.
--- @param paths table
function SyncChoice.say(paths, value)
    for _idx, path in ipairs(paths) do
        local settings = settingsOf(path)
        if settings then settings:saveSetting(SyncChoice.KEY, value) end
    end
    SyncChoice.changed(paths)
end

--- The books of this device whose answer the others have to hear, though one may never have
--- been opened here: those that were given one, and all that lie in a folder with one, or in
--- one whose answer was picked since the last sync (it may have been taken back).
--- @return table paths
function SyncChoice.answered()
    local out, seen = {}, {}
    for path in pairs(picks().books or {}) do out[#out + 1] = path end
    local folders, FolderSettings = {}, require("koassistant.books.folder_settings")
    for path in pairs(picks().picked or {}) do
        if require("libs/libkoreader-lfs").attributes(path, "mode") == "directory" then folders[path] = true end
    end
    for _idx, folder in ipairs(FolderSettings.list()) do
        if folder.here and type(FolderSettings.get(folder.path, SyncChoice.KEY)) == "boolean" then folders[folder.path] = true end
    end
    for path in pairs(folders) do
        require("koassistant.books.library_scanner").scanFolder(path, out, seen, nil, nil, { books_only = true })
    end
    return out
end

--- How many of the books in a folder stay on when it is turned off: a book's own setting, its
--- group's and a nearer folder's count first.
--- @param folder string as the file system spells it
function SyncChoice.staysOn(folder)
    local inFolder = require("koassistant.storage.doc_settings").inFolder
    local n = 0
    for _idx, path in ipairs(bookSync().books(picks().books)) do
        local settings = isIn(path, folder) and settingsOf(path)
        if settings then
            local value, layer, source = settings:lookup(SyncChoice.KEY)
            if value == true and (layer ~= "folder" or source ~= folder and inFolder(source, folder)) then n = n + 1 end
        end
    end
    return n
end

--- What this device says of a place itself: the book's own value, its group's or its
--- folder's, or the pick for a chat store.
--- @return boolean|nil nil = nothing: as for all books
function SyncChoice.saidOf(path)
    local store, value = bookSync().STORE_CODES[path], nil
    if store then
        value = picks()[store]
    else
        local settings = settingsOf(path)
        if settings then value = settings:lookup(SyncChoice.KEY) end
    end
    if type(value) == "boolean" then return value end
    return nil
end

-- @param value any what was picked for a kind
local function isOn(kind, value)
    return value == true or value ~= false and SyncChoice.SHIPPED[kind]
end

-- @param is_on boolean whether that kind of data is synced at all
local function verdict(said, mode, is_on)
    if not is_on then return false end
    if type(said) == "boolean" then return said end
    return mode ~= "chosen"
end

--- Whether a part of a place goes to the cloud folder, by what this device knows.
--- @param part string|nil BookSync.PARTS; nil = any of them
function SyncChoice.goes(path, part)
    local is_on = false
    for kind in pairs(SyncChoice.SHIPPED) do
        if not part or KIND_OF[part] == kind then is_on = is_on or SyncChoice.goesOfKind(kind) end
    end
    return verdict(SyncChoice.saidOf(path), picks().mode, is_on)
end

--- Whether a kind of data (SHIPPED) goes there at all.
function SyncChoice.goesOfKind(kind) return isOn(kind, picks()[kind]) end

-- ── In the cloud folder ──────────────────────────────────────────────────────

local function valueIn(records, id)
    local record = records[id]
    if type(record) == "table" then return record.value end
    return nil
end

--- The same by the records all devices share.
function SyncChoice.goesBy(records, code, part)
    local kind = KIND_OF[part]
    return verdict(valueIn(records, "b:" .. code), valueIn(records, "mode"), isOn(kind, valueIn(records, kind)))
end

-- Another device's answer for a place. It is the book's own from here on, whatever its
-- group or its folder says on this device
-- @return boolean whether it is another one than it had
local function take(path, value)
    if SyncChoice.saidOf(path) == value then return false end
    local store = bookSync().STORE_CODES[path]
    if store then
        picks()[store] = value
        return true
    end
    local settings = settingsOf(path)
    if not settings then return false end
    local BookStore = bookStore()
    if value == nil and settings:folderValue(SyncChoice.KEY) ~= nil then value = BookStore.globalMarker() end
    BookStore.suppress_marker_hook = true
    if value == nil then settings:delSetting(SyncChoice.KEY) else settings:saveSetting(SyncChoice.KEY, value) end
    BookStore.suppress_marker_hook = false
    -- (what could not be written is not there at the next start, and must not look as if
    -- the reader had taken it back)
    if settings.dirty then BookStore.invalidate(path) end
    return true
end

--- What of it another device changed since the last sync, so that a sync need not look at every
--- book to find out.
--- @param records table the list's
--- @param memory table|nil what `remember` was given then
--- @return boolean|table true = something that is about all books; else { [code] = true }
function SyncChoice.newsIn(records, memory)
    local print = require("koassistant.storage.sync_join").fingerprint
    local held, codes, ids = memory and memory.held or {}, {}, {}
    for id, record in pairs(records) do
        if (held[id] or {})[2] ~= print(record) then ids[#ids + 1] = id end
    end
    for id in pairs(held) do
        if records[id] == nil then ids[#ids + 1] = id end
    end
    for _idx, id in ipairs(ids) do
        if ALL_BOOKS[id] then return true end
        codes[id:sub(3)] = true
    end
    return codes
end

--- This device's side of it, as sync_join.exchange takes it for the list of books.
--- @param o table look = function() -> this device's places { { path, code }, ... } | nil, why;
---   word = function(path), see wordOf; dropped = { [code] = true }, books this device
---   does not have whose data the reader took out of the cloud folder here; memory = what
---   `remember` was given after the last sync; remember = function({ mark, held } | nil)
--- @return table with `news` = whether another device's answer changed something on this one
function SyncChoice.store(o)
    local print = require("koassistant.storage.sync_join").fingerprint
    local here  -- { ["b:" .. code] = the paths of that book on this device }
    local heard = {}  -- { [id] = its value }: what another device said, in this sync
    local side = { v = 2, memory = o.memory, no_copy = true, news = false }
    local value_of = {}  -- { [a record's fingerprint] = its value }
    for _idx, value in ipairs({ true, false, AS_ALL }) do value_of[print({ value = value })] = value end
    -- What the list had for a book at this device's last sync
    local function had(id)
        local row = o.memory and o.memory.held[id]
        return row and value_of[row[2]]
    end
    local function look()
        local places, why = o.look()
        if not places then return nil, why end
        here = {}
        for code in pairs(o.dropped or {}) do here["b:" .. code] = {} end
        for _idx, place in ipairs(places) do
            local id = "b:" .. place.code
            here[id] = here[id] or {}
            table.insert(here[id], place.path)
            if o.dropped and o.dropped[place.code] then take(place.path, false) end
        end
        return here
    end
    -- This device's word on a book: what the reader picked for it since the last sync. Without a
    -- pick the last sync's answer stands, for whatever else changes a book's settings (a folder
    -- renamed, a backup from before, a file sync's older copy) is not the reader's word on it.
    -- That can turn the book off, never on
    -- @return any true, false, AS_ALL, or nil: it has never had an answer
    local function wordOn(id, paths)
        if #paths == 0 then return false end
        -- (the same file twice on this device is one book, with one answer: what was picked
        -- just now, else the one that sends less)
        local said, is_picked = nil, false
        for _idx, path in ipairs(paths) do
            local value, is_new = o.word(path)
            if is_new and not is_picked then
                said, is_picked = value, true
            elseif is_new == is_picked and (said == nil or value == false) then
                said = value
            end
        end
        local was = had(id)
        if said == false or was == nil then return said end
        if is_picked then return said or AS_ALL end
        return was
    end
    side.how = {
        print = function(_id, record) return print(record) end,
        settle = function(_id, mine, theirs)
            for _idx, value in ipairs({ false, AS_ALL }) do
                if mine.value == value then return mine end
                if theirs.value == value then return theirs end
            end
            return mine
        end,
        -- (a book this device does not have, or was not asked about, is the others' matter;
        -- what a newer version put there too)
        leave = function(id) return not (ALL_BOOKS[id] or here[id]) end,
    }
    function side.read()
        if not here then
            local ok, why = look()
            if not ok then return nil, why end
        end
        local records = {}
        for name in pairs(ALL_BOOKS) do
            if picks()[name] ~= nil then records[name] = { value = picks()[name] } end
        end
        local ids, words = {}, {}
        for id, paths in pairs(here) do
            local word = heard[id]
            if word == nil then word = wordOn(id, paths) end
            if word ~= nil then records[id] = { value = word } end
            ids[#ids + 1], words[id] = id, word
        end
        -- (twins have one file of settings. What was just heard is written last: at the next sync it
        -- counts for the other one too, where it sends less. Else what sends more: that turns
        -- nothing on, where the other answer would turn both off)
        local function weight(id)
            return (heard[id] ~= nil and 3 or 0) + (words[id] == true and 2 or words[id] == false and 0 or 1)
        end
        table.sort(ids, function(a, b) return weight(a) < weight(b) end)
        for _idx, id in ipairs(ids) do
            local word = words[id]
            if word == AS_ALL then word = nil end
            for _jdx, path in ipairs(here[id]) do
                if take(path, word) and heard[id] ~= nil then side.news = true end
            end
        end
        return records
    end
    -- (a book gets its answer at the look that follows)
    function side.apply(changes)
        for id, record in pairs(changes) do
            local value = nil
            if record then value = record.value end
            if ALL_BOOKS[id] then
                picks()[id], side.news = value, true
            elseif record then
                -- (what this version cannot read sends nothing; one that is gone from the list
                -- takes nothing back: this device puts it there again)
                if value ~= true and value ~= AS_ALL then value = false end
                heard[id] = value
            end
        end
        return true
    end
    function side.remember(mark, held) o.remember(mark and { mark = mark, held = held } or nil) end
    return side
end

-- ── What there is to show ────────────────────────────────────────────────────

--- Every folder, group and book on this device that has an answer of its own.
--- @return table { { kind = "folder" | "group" | "book", value, path, name, here } | { kind, value, group } }
---   `name`, `here` = a folder's: FolderSettings.list
function SyncChoice.own()
    local out = {}
    local function add(kind, value, more)
        if type(value) ~= "boolean" then return end
        more.kind, more.value = kind, value
        out[#out + 1] = more
    end
    local FolderSettings = require("koassistant.books.folder_settings")
    for _idx, folder in ipairs(FolderSettings.list()) do
        add("folder", FolderSettings.get(folder.path, SyncChoice.KEY), folder)
    end
    local BookGroups = require("koassistant.books.book_groups")
    for _idx, group in ipairs(BookGroups.all()) do
        add("group", BookGroups.getSetting(group.id, SyncChoice.KEY), { group = group })
    end
    for _idx, path in ipairs(bookSync().books(picks().books)) do
        local settings = settingsOf(path)
        local raw = settings and settings:readRaw(SyncChoice.KEY)
        -- ("as for all books", said of a book in a folder that says otherwise)
        if bookStore().isGlobalMarker(raw) and settings:folderValue(SyncChoice.KEY) ~= nil then
            raw = picks().mode ~= "chosen"
        end
        add("book", raw, { path = path })
    end
    return out
end

return SyncChoice
