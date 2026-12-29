--[[--
What KOAssistant keeps about a book, as the sync between devices carries it
(B506). No network and no screen here: cloud_sync.lua has both.

A PLACE is a book, or one of the two chat stores that are no book's. It has up to
four PARTS, each a file of its own in the cloud folder, so that a small change
never sends everything again:

  chats     the saved chats
  ahead     the X-Ray's versions built ahead
  results   saved results, the X-Ray, pinned answers, the names the reader
            corrected in an X-Ray
  notebooks the book's notebook

A part is a set of records by id; how two devices' records become one is
sync_join.lua's. This file reads the records from their stores and writes them
back through the stores' own writers, and it says what happens to a record both
sides changed. Nothing a reader made or paid for is dropped there: a chat that
went on in two places becomes two chats, a result that was made twice is kept
twice, a replaced X-Ray goes among its earlier versions, a notebook has the lines
of both.

What stays on its device: settings (a book's own too), groups, pictures, the
X-Ray's earlier versions, the name index, API keys, where a book lies (to_cloud), a
notebook whose book is gone. An imported story guide is made anew from its file on each device. And
what the reader does not sync: a kind of data, a book (sync_choice.lua).

A backup holds the same parts as the same records, with the X-Ray's earlier
versions as one more, and brings them back through the same writers ("In a
backup", below; restore.lua). So does what an app that syncs whole files puts aside
("The copies a file sync puts aside").

@module koassistant.storage.book_sync
]]

local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local SyncChoice = require("koassistant.storage.sync_choice")
local SyncJoin = require("koassistant.storage.sync_join")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local BookSync = {}

BookSync.GENERAL, BookSync.LIBRARY = "__GENERAL_CHATS__", "__LIBRARY_CHATS__"
-- (the versions built ahead before the X-Ray: which of them shows is judged by
-- the joined list, Parts.results.same)
BookSync.PARTS = { "chats", "ahead", "results", "notebooks" }
-- What a backup has of a book's results: in this order, since an X-Ray that is replaced
-- goes among the earlier versions
BookSync.BACKUP_PARTS = { "ahead", "results", "versions" }
--- What a device remembers of its last sync: beside a book in its .sdr, and one
--- in the settings folder, which holds the cloud folder too. Neither is ever in a
--- backup: they are about this device
BookSync.MEMORY_FILE = "koassistant_sync.lua"

-- What is still to be synced where it is no place (waiting): a change of what is synced
BookSync.CHOICE = "__WHAT_TO_SYNC__"

local STORE_CODES = { [BookSync.GENERAL] = "general", [BookSync.LIBRARY] = "library" }
BookSync.STORE_CODES = STORE_CODES

local fingerprint = SyncJoin.fingerprint

-- ── This device's own file ───────────────────────────────────────────────────

local function readTable(file)
    local ok, data = pcall(dofile, file)
    return ok and type(data) == "table" and data or nil
end

local function writeTable(file, data)
    require("util").makePath(file:match("^(.*)/"))
    local out = io.open(file .. ".tmp", "w")
    if not out then return false end
    out:write("return ", require("dump")(data), "\n")
    return out:close() and os.rename(file .. ".tmp", file) or false
end

local function exists(file)
    return file ~= nil and lfs.attributes(file, "mode") == "file"
end

-- A store's file that is there and cannot be read. Its store then reads as
-- empty, and an empty store would look as if all in it had been deleted. (A notebook is
-- a text: Notebook.textOf says so itself)
local function broken(file)
    return exists(file) and file:sub(-4) == ".lua" and not readTable(file)
end

-- { id = this device's (thisDevice),
--   folder = the cloud folder and what the last sync saw there (cloud_sync.lua),
--   codes = { [path] = { code, size, time, what the list of the cloud folder said of it when
--   nothing was left to do there (noteDone) } }, places = { [store] = memory },
--   gone = { [path] = what stands for a book that is not here any more (to_cloud) },
--   notebooks = { [path] = { "deleted" | "begun", ... } } what was done with a notebook here
--   since its last sync, in its order (Parts.notebooks.read),
--   choice, choice_changed = what is synced (sync_choice.lua), and that it was changed
--   since the last sync,
--   left_out, by_hand = what cloud_backup.lua remembers in whatever folder }
local device
local function deviceFile()
    return require("datastorage"):getSettingsDir() .. "/" .. BookSync.MEMORY_FILE
end
--- This device's own file, as a table to read and to write into (saveDevice).
function BookSync.device()
    if not device then
        device = readTable(deviceFile()) or {}
        for _idx, name in ipairs({ "codes", "places", "gone", "notebooks" }) do device[name] = device[name] or {} end
    end
    return device
end
local deviceState = BookSync.device

local function memoryFile(path)
    return require("koassistant.storage.book_store").pathFor(path, BookSync.MEMORY_FILE)
end

--- A book, and the ones that have all that is kept with it in common: KOReader has one folder
--- for "ferry.epub" and "ferry.pdf" that lie side by side.
--- @return table paths, the book's own first
function BookSync.withTwins(path)
    local out, stem = { path }, path:match("^(.*%.)[^./]*$")
    for other in pairs(stem and deviceState().codes or {}) do
        if other ~= path and other:sub(1, #stem) == stem and not other:find("[./]", #stem + 1)
                and memoryFile(other) == memoryFile(path) then
            out[#out + 1] = other
        end
    end
    return out
end

-- { [path] = a code looked up in a child process }, nil outside of one
local learned

--- Write what was learned of this device's books and of the two stores.
--- @param only table|nil { [path] = true }: the codes worth keeping (after a look
---   at every book). Of a book that is gone its code alone stays: what names the
---   book here still means that one
function BookSync.saveDevice(only)
    if not device or learned then return end
    for path, known in pairs(device.codes) do
        if only and not only[path] then
            if not exists(path) then device.gone[path] = known[1] end
            device.codes[path] = nil
        end
    end
    writeTable(deviceFile(), device)
end

--- The next look reads the file again.
function BookSync.forgetDevice()
    device = nil
end

--- In a child process: this file is the app's to write, which goes on meanwhile. What is
--- learned from here on goes back with the child's result.
function BookSync.asChild()
    learned = {}
end

--- @return table the codes that were looked up since `asChild`, for `learn` in the app
function BookSync.learned()
    local codes = learned or {}
    learned = nil
    return codes
end

-- What a file is called that is there (again)
local function noteCode(path, known)
    local state = deviceState()
    state.codes[path], state.gone[path] = known, nil
end

function BookSync.learn(codes)
    if next(codes) == nil then return end
    for path, known in pairs(codes) do noteCode(path, known) end
    BookSync.saveDevice()
end

--- A book, or a folder, was moved or renamed in KOReader: what is noted here by its path goes
--- along, or the next sync would know nothing of it. (What waits for one is in an index, which
--- moves with the others: StorageRegistry.indexKeys)
function BookSync.followMove(old_path, new_path)
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local state, is_noted = deviceState(), false
    local function follow(list)
        local moved = {}
        for path, value in pairs(list) do
            local here = movedPath(path, old_path, new_path)
            if here then moved[here], list[path] = value, nil end
        end
        for here, value in pairs(moved) do list[here] = value end
        return moved
    end
    -- (a record that still says the old path means this book. A code can be looked up again: for
    -- it alone the file is not written, once for each of many books)
    for path, known in pairs(state.codes) do
        if movedPath(path, old_path, new_path) then state.gone[path] = known[1] end
    end
    for here in pairs(follow(state.codes)) do state.gone[here] = nil end
    local choice = state.choice or {}
    for _idx, list in ipairs({ state.notebooks, choice.books or {}, choice.picked or {} }) do
        is_noted = next(follow(list)) ~= nil or is_noted
    end
    if is_noted then BookSync.saveDevice() end
end

-- { [path] = true }: what something was written about here since its last sync. For what
-- the reader is told alone (cloud_sync.lua, state): a sync looks at the files themselves
local WAITING = "koassistant_sync_waiting"

-- { [path] = how often something of it was written since the app started }
local writes = {}

-- The file of the notebook a book has now, nil where it has none
local function notebookOf(path)
    local Notebook = require("koassistant.chat.notebook")
    return Notebook.exists(path) and Notebook.getPath(path) or nil
end

--- Something of a place was written on this device: its store's writer says so. (What waits of
--- the two stores that are no book's `waiting` asks the files.)
--- @param kind string "chats" | "results" | "notebooks"
--- @param what string|nil of a notebook: "deleted" by the reader, or "begun" where there was none
function BookSync.touched(path, kind, what)
    local state = deviceState()
    if not state.folder or state.folder.backups_only then return end
    path = path or BookSync.GENERAL
    local books, waits = BookSync.withTwins(path), {}
    for _idx, book in ipairs(books) do writes[book] = (writes[book] or 0) + 1 end
    if not SyncChoice.goesOfKind(kind) then return end
    for _idx, book in ipairs(books) do
        if what and (book == path or notebookOf(book) == notebookOf(path)) then
            state.notebooks[book] = state.notebooks[book] or {}
            table.insert(state.notebooks[book], what)
        end
        waits[book] = not STORE_CODES[book] or nil
    end
    if what then BookSync.saveDevice() end
    BookSync.saveWaiting(waits)
    if SyncChoice.goes(path, kind) then require("koassistant.storage.auto_sync").saved() end
end

--- What a sync knows of places it has just looked at. (At once: from then on a new write
--- counts again.)
--- @param waits table { [path] = whether something of it is still to be synced }
function BookSync.saveWaiting(waits)
    local waiting, changed = G_reader_settings:readSetting(WAITING) or {}, false
    for path, does in pairs(waits) do
        does = does or nil
        if waiting[path] ~= does then waiting[path], changed = does, true end
    end
    if changed then G_reader_settings:saveSetting(WAITING, waiting) end
end

--- After a look at every book: a book that is gone waits for nothing. One on a card that is
--- out does, and one whose file alone was taken away: what is kept with it is still there.
function BookSync.forgetGone()
    local function isGone(path)
        return not (STORE_CODES[path] or exists(path) or exists(memoryFile(path) or "")
            or require("koassistant.books.folder_settings").mayBeOut(path))
    end
    local waiting, gone = G_reader_settings:readSetting(WAITING) or {}, {}
    for path in pairs(waiting) do
        if isGone(path) then gone[path] = false end
    end
    BookSync.saveWaiting(gone)
    for path in pairs(deviceState().notebooks) do
        if isGone(path) then deviceState().notebooks[path] = nil end
    end
end

--- The books something was written about here since their last sync.
--- @return table { [path] = true }
function BookSync.written()
    return G_reader_settings:readSetting(WAITING) or {}
end

--- What a backup says of the device it was made on.
--- @return table { id = this device's, made once and never in a backup, so no other
---   device takes it over; name = what KOReader calls it, or nil }
function BookSync.thisDevice()
    local state = deviceState()
    if not state.id then
        state.id = require("koassistant.core.constants").newId("device_")
        BookSync.saveDevice()
    end
    local ok, Device = pcall(require, "device")
    local model = ok and type(Device) == "table" and Device.model
    return { id = state.id, name = type(model) == "string" and (model:gsub("_", " ")) or nil }
end

-- ── A book on every device ───────────────────────────────────────────────────

--- What a place is called on every device: a book by the code KOReader gives its
--- file (and keeps in the book's own settings, so a PDF that got highlights
--- written into it is the same book still), a store by its name.
--- @return string|nil nil = no such file
function BookSync.codeOf(path, ui)
    if STORE_CODES[path] then return STORE_CODES[path] end
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then return nil end
    local known = deviceState().codes[path]
    if known and known[2] == attr.size and known[3] == attr.modification then return known[1] end
    local ok, code = pcall(function()
        return require("koassistant.storage.doc_settings").resolve(path, ui):readSetting("partial_md5_checksum")
    end)
    if not ok or type(code) ~= "string" or code == "" then code = require("util").partialMD5(path) end
    if code then
        known = { code, attr.size, attr.modification }
        noteCode(path, known)
        if learned then learned[path] = known end
    end
    return code
end

--- Every book this device knows: the ones that were read, the latest first, the
--- ones with something saved, the members of a group.
--- @param also table|nil { [path] = true } more of them, where they are there
--- @return table paths
function BookSync.books(also)
    local seen, out = {}, {}
    local function add(path)
        if type(path) ~= "string" or path:sub(1, 2) == "__" or seen[path] then return end
        seen[path] = true
        if exists(path) then out[#out + 1] = path end
    end
    local ok, history = pcall(require, "readhistory")
    for _idx, item in ipairs(ok and type(history) == "table" and history.hist or {}) do add(item.file) end
    for _idx, index in ipairs({ "koassistant_chat_index", "koassistant_artifact_index", "koassistant_pinned_index",
            "koassistant_notebook_index" }) do
        for path in pairs(G_reader_settings:readSetting(index) or {}) do add(path) end
    end
    for _idx, group in ipairs(require("koassistant.books.book_groups").all()) do
        for _jdx, path in ipairs(group.books or {}) do add(path) end
    end
    for path in pairs(also or {}) do add(path) end
    return out
end

-- A book of another device in a record: "/koassistant.book/<its code>" stands
-- where that device had its path (B509: the links between the books of a group,
-- a chat's book). It begins as a path does, so what looks for paths finds it.
local TOKEN = "/koassistant.book/"

local to_tokens = setmetatable({}, { __index = function(_t, path)
    if type(path) ~= "string" or path:sub(1, #TOKEN) == TOKEN then return nil end
    local code = BookSync.codeOf(path)
    return code and TOKEN .. code or nil
end })

-- The same for the cloud folder, where no path of this device's ever goes (it says what the
-- reader's folders are called): a book that is not here any more goes by the code it had,
-- one this device never saw by a code made of its path
local to_cloud = setmetatable({}, { __index = function(_t, path)
    local token, gone = to_tokens[path], deviceState().gone
    if token or path:sub(1, #TOKEN) == TOKEN then return token end
    if not gone[path] then
        local known = deviceState().codes[path]
        gone[path] = known and known[1] or "gone-" .. fingerprint(path)
    end
    return TOKEN .. gone[path]
end })

-- (by the codes this device has looked up; a book that is gone from here gets the path it
-- had. One this device does not have, or has not seen yet, keeps its token: it reads as a
-- book that is not there, and stands so until that record is written anew)
local to_paths = setmetatable({}, { __index = function(_t, token)
    local code = type(token) == "string" and token:sub(1, #TOKEN) == TOKEN and token:sub(#TOKEN + 1)
    if not code then return nil end
    for path, known in pairs(deviceState().codes) do
        if known[1] == code and exists(path) then return path end
    end
    for path, known in pairs(deviceState().gone) do
        if known == code then return path end
    end
    return nil
end })

-- For a fingerprint: by which code a record names a book is no news. It changes by itself (a
-- deleted book is back, or was converted anew), and as a change it would bring back a chat
-- that was deleted on another device
local nameless = setmetatable({}, { __index = function(_t, token)
    return token:sub(1, #TOKEN) == TOKEN and "" or nil
end })

-- A book's path stands under one of these names, in a record as in an X-Ray's JSON. Much
-- else begins with "/" too: a place in an EPUB, how a word is said, a file a book is about
local PATH_KEYS = { file = true, document_path = true }

-- What stands for a book's path in the other form; nil = this is none
local function otherForm(text, moves, key)
    if text:sub(1, 1) ~= "/" then return nil end
    if PATH_KEYS[key] or text:sub(1, #TOKEN) == TOKEN or deviceState().codes[text] then return moves[text] end
    return nil
end

-- The same in a text with the JSON of an X-Ray that names other books, in its carried list or in
-- their lines on its entries. That is a saved X-Ray, or a chat about one: up to v0.26 the first
-- message of such a chat had these paths in it. They are of no use there, so the cloud folder
-- gets none, and two devices still read the same words
local function rewriteText(text, moves, key)
    if not text:find('"__dormant"', 1, true)
            and not (text:find('"background"', 1, true) and text:find('"background"%s*:%s*%[')) then
        return text
    end
    return (require("koassistant.xray.xray_merge").replacePaths(text, function(path, name)
        if key == "result" then return otherForm(path, moves, name) end
        return moves == to_cloud and PATH_KEYS[name] and "" or nil
    end))
end

-- A copy of a record with every book's path in the other form
local function rewrite(value, moves, key)
    if type(value) == "table" then
        local out = {}
        for k, v in pairs(value) do out[k] = rewrite(v, moves, k) end
        return out
    elseif type(value) == "string" then
        return otherForm(value, moves, key) or rewriteText(value, moves, key)
    end
    return value
end

local function printOf(record) return fingerprint(rewrite(record, nameless)) end

--- A book's title and author, for the list in the cloud folder.
function BookSync.nameOf(path, ui)
    if STORE_CODES[path] then return nil end
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local ds = SafeDocSettings.resolve(path, ui)
    local props = SafeDocSettings.effectiveProps(ds:readSetting("doc_props"), path, ui, { no_open = true }) or {}
    return props.title, props.authors
end

-- ── The parts ────────────────────────────────────────────────────────────────

local Parts = {}

local function otherVersion(name)
    return T(_("%1 (other version)"), name)
end

-- Which of two saved results stays where both sides made one: the one that
-- reaches further into the book, then the newer one
local function further(a, b)
    local function reach(entry)
        return entry.full_document and 1 or tonumber(entry.progress_decimal) or 0
    end
    local ra, rb = reach(a), reach(b)
    if math.abs(ra - rb) > 1e-6 then return ra > rb end
    return (tonumber(a.timestamp) or 0) >= (tonumber(b.timestamp) or 0)
end

-- What a store is read from: nil and true = its own file; the copy of it that a file sync
-- put aside; false = nothing, another one's copy is read (takeCopies)
local function sourceOf(ctx, file)
    if not ctx.copy then return nil, true end
    if ctx.copy.of == file then return ctx.copy.file, true end
    return nil, false
end

-- Chats: a record is the chat as it is stored, without its place

-- (one that is open in a window goes to the other devices as it is, and only what is new for
-- it waits: how.keeps)
Parts.chats = { goes_in_use = true }

function Parts.chats.files(path)
    local BookStore = require("koassistant.storage.book_store")
    return { require("koassistant.chat.chat_history_manager"):storeFile(path)
        or BookStore.pathFor(path, BookStore.CHATS_FILE) }
end

function Parts.chats.read(ctx)
    local records, chats = {}, nil
    if ctx.copy then
        chats = require("koassistant.storage.book_store").chatsIn(ctx.copy.file) or {}
    else
        chats = require("koassistant.chat.chat_history_manager"):new():readStore(ctx.path)
    end
    for id, chat in pairs(chats) do
        records[id] = rewrite(chat, ctx.names)
        records[id].document_path = nil
    end
    return records
end

function Parts.chats.apply(ctx, changes)
    local manager = require("koassistant.chat.chat_history_manager"):new()
    local chats = manager:readStore(ctx.path)
    for id, record in pairs(changes) do
        if not record then
            chats[id] = nil
        elseif type(record.messages) == "table" and type(record.timestamp) == "number" then
            local chat = rewrite(record, to_paths)
            chat.id, chat.document_path = id, ctx.path
            chats[id] = chat
        end
    end
    return manager:writeStore(ctx.path, chats, ctx.ui)
end

-- A chat that waits for an answer in the background, or has one nobody has seen:
-- the answer is still to be written behind the messages that are there now. And
-- one that is open in a window: it saves the messages it knows at its next answer
-- @return table { [id] = true }
function Parts.chats.inUse()
    local left = {}
    for id in pairs(require("koassistant.ui.background_tasks").held("chat")) do left[id] = true end
    for _idx, shown in ipairs(require("ui/uimanager")._window_stack or {}) do
        local history = type(shown.widget) == "table" and shown.widget.original_history
        if type(history) == "table" and history.chat_id then left[history.chat_id] = true end
    end
    return left
end

function Parts.chats.print(_id, chat)
    return printOf(chat)
end

-- What a chat is called: its title, its tags, its star
local function head(chat)
    local tags = {}
    for _idx, tag in ipairs(type(chat.tags) == "table" and chat.tags or {}) do tags[#tags + 1] = tag end
    table.sort(tags)
    return fingerprint({ chat.title or "", tags, chat.starred and true or false })
end

function Parts.chats.row(_id, chat)
    return head(chat)
end

local function goesOnFrom(chat, start)
    if #chat.messages < #start.messages then return false end
    for i, message in ipairs(start.messages) do
        local other = chat.messages[i]
        if message.role ~= other.role or (message.content ~= other.content
                -- (as the cloud folder has them: what came back from there has no path in it)
                and fingerprint(rewrite(message.content, to_cloud)) ~= fingerprint(rewrite(other.content, to_cloud))) then
            return false
        end
    end
    return true
end

function Parts.chats.settle(_ctx, id, a, b, row)
    local newer, older = a, b
    if (b.timestamp or 0) > (a.timestamp or 0) then newer, older = b, a end
    local stays = goesOnFrom(newer, older) and newer or goesOnFrom(older, newer) and older or nil
    if not stays then
        -- It went on in both places: two chats, the newer one under its own id
        local copy = {}
        for k, v in pairs(older) do copy[k] = v end
        copy.id = id .. "-" .. fingerprint(older.messages):sub(1, 6)
        copy.title = otherVersion(older.title or _("Chat"))
        return newer, { [copy.id] = copy }
    end
    -- The same conversation. A new title, a tag or a star given in one place
    -- goes with the messages that came in the other
    local out = {}
    for k, v in pairs(stays) do out[k] = v end
    local named = head(a) ~= row[3] and head(b) == row[3] and a or head(b) ~= row[3] and head(a) == row[3] and b
    if named then
        out.title, out.tags, out.starred = named.title, named.tags, named.starred
    elseif head(a) ~= head(b) then
        local tags, had = {}, {}
        for _idx, chat in ipairs({ a, b }) do
            for _jdx, tag in ipairs(type(chat.tags) == "table" and chat.tags or {}) do
                if not had[tag] then had[tag] = true; tags[#tags + 1] = tag end
            end
        end
        out.title, out.tags, out.starred = newer.title, tags, a.starred or b.starred
    end
    return out
end

-- Results. The ids: "x:xray" the live X-Ray, "r:<key>" any other saved result by
-- the name it is stored under, "p:<id>" a pinned answer, "n:<name>" what the
-- reader set for one name of the X-Ray, "l:<list>:<fingerprint>" one element of
-- the lists that lie among those names (pairs never to merge, and the like)

Parts.results = {}

local XRAY = "x:xray"
BookSync.XRAY = XRAY

local function nameLists()
    local ActionCache = require("koassistant.artifacts.action_cache")
    return { [ActionCache.NEVER_MERGE_KEY] = true, [ActionCache.DEDUP_OFFERED_KEY] = true,
        [ActionCache.REMOVED_STUBS_KEY] = true, [ActionCache.PROMOTED_STUBS_KEY] = true }
end

function Parts.results.files(path)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local pins = require("koassistant.artifacts.pinned_manager").getPath(path)
    if STORE_CODES[path] then return { pins } end
    return { pins, ActionCache.getPath(path), ActionCache.getUserAliasesPath(path) }
end

function Parts.results.read(ctx)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local PinnedManager = require("koassistant.artifacts.pinned_manager")
    local records, files = {}, Parts.results.files(ctx.path)
    local copy, looks = sourceOf(ctx, files[1])
    local pins = copy and (PinnedManager.readFile(copy) or {})
        or looks and PinnedManager.getPinnedForDocument(ctx.path) or {}
    for _idx, pin in ipairs(pins) do
        local record = rewrite(pin, ctx.names)
        record.document_path = nil
        if type(pin.id) == "string" and pin.id ~= "" then records["p:" .. pin.id] = record end
    end
    if STORE_CODES[ctx.path] then return records end
    copy, looks = sourceOf(ctx, files[2])
    local entries = looks and ActionCache.allEntries(ctx.path, copy) or {}
    local live = entries[ActionCache.XRAY_CACHE_KEY] or entries.xray
    entries[ActionCache.XRAY_CACHE_KEY], entries.xray = nil, nil
    if ActionCache.isStoryGuide(live) then
        -- (the file it was imported from is this device's: neither sent, nor
        -- written over, nor taken for a deleted X-Ray)
        ctx.left[XRAY] = true
    elseif type(live) == "table" and live.result then
        records[XRAY] = rewrite(live, ctx.names)
    end
    for key, entry in pairs(entries) do
        if type(entry) == "table" and entry.result then records["r:" .. key] = rewrite(entry, ctx.names) end
    end
    local lists = nameLists()
    copy, looks = sourceOf(ctx, files[3])
    for name, entry in pairs(looks and ActionCache.getUserAliases(ctx.path, copy) or {}) do
        if lists[name] then
            for _idx, element in ipairs(entry) do
                records["l:" .. name .. ":" .. fingerprint(element)] = { value = element }
            end
        else
            records["n:" .. name] = entry
        end
    end
    return records
end

local function applyXray(ctx, entry)
    local ActionCache = require("koassistant.artifacts.action_cache")
    if not entry then
        -- (the versions built ahead go with it; a backup says itself what there were of them)
        ActionCache.deleteXray(ctx.path, { keep_versions = true, keep_ladder = ctx.from_backup })
        require("koassistant.books.book_settings").clearXrayLineageState(
            require("koassistant.storage.doc_settings").resolve(ctx.path, ctx.ui))
        return true
    end
    -- The one it replaces goes among the earlier versions, as at an update; at
    -- least one place there when it was no older state of the same X-Ray. A backup
    -- pushes none of them out: the next update lets go what is more than the reader keeps
    local limit = ActionCache.checkpointLimitFromFeatures(ctx.features)
    if ctx.replaces_own then limit = math.max(limit, 1) end
    if ctx.from_backup then limit = #ActionCache.getXrayCheckpoints(ctx.path) + 1 end
    return require("koassistant.xray.artifact_writeback").commitXray(ctx.path, entry.result,
        entry.progress_decimal, entry, { limit = limit })
end

function Parts.results.apply(ctx, changes)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local PinnedManager = require("koassistant.artifacts.pinned_manager")
    local lists = nameLists()
    local entries, names, pins, xray = {}, nil, nil, nil
    local ok = true
    for id, record in pairs(changes) do
        local kind, key = id:match("^(%a):(.*)$")
        local value = record and rewrite(record, to_paths)
        if kind == "x" then
            xray = { value }
        elseif kind == "r" then
            if value then entries[key] = value else ok = ActionCache.clear(ctx.path, key) and ok end
        elseif kind == "n" or kind == "l" then
            names = names or ActionCache.getUserAliases(ctx.path)
            if kind == "n" then
                names[key] = value or nil
            else
                local list, print = key:match("^(.*):(%x+)$")
                local elements = {}
                for _idx, element in ipairs(lists[list] and names[list] or {}) do
                    if fingerprint(element) ~= print then elements[#elements + 1] = element end
                end
                if value then elements[#elements + 1] = value.value end
                if lists[list] then names[list] = elements end
            end
        elseif kind == "p" then
            if not pins then
                pins = PinnedManager.getPinnedForDocument(ctx.path)
                table.sort(pins, function(a, b) return (a.timestamp or 0) < (b.timestamp or 0) end)
            end
            local at = #pins + 1
            for i, pin in ipairs(pins) do
                if pin.id == key then at = i end
            end
            if value then
                value.document_path = ctx.path
                pins[at] = value
            elseif pins[at] then
                table.remove(pins, at)
            end
        end
    end
    if names then ok = ActionCache.setUserAliases(ctx.path, names) ~= false and ok end
    if pins then ok = PinnedManager.saveAll(ctx.path, pins) and ok end
    if next(entries) ~= nil then ok = ActionCache.putEntries(ctx.path, entries) and ok end
    if xray then ok = applyXray(ctx, xray[1]) and ok end
    return ok
end

-- An X-Ray says the same on two devices when its own entries do. What the books
-- of a group gave it (the carried list, their lines on its entries) each device
-- works out from its own groups, by itself and with a new time stamp: counted
-- in, two devices with different groups would send it back and forth
local function xrayPrint(entry)
    local XrayParser = require("koassistant.xray.xray_parser")
    local own = XrayParser.isJSON(entry.result) and XrayParser.parse(entry.result)
    if type(own) == "table" and not own.error then
        own[XrayParser.DORMANT_KEY] = nil
        require("koassistant.xray.xray_entry").strip(own)
        XrayParser.dropModelBackground(own)
    else
        own = entry.result
    end
    return fingerprint({ own, entry.progress_decimal or 0, entry.full_document or false, entry.intro or false,
        entry.merged_from_books or "", entry.scope_label or "" })
end

function Parts.results.print(id, record)
    if id == XRAY or id:sub(1, 16) == "r:_xray_section:" then return xrayPrint(record) end
    return printOf(record)
end

function Parts.results.knows(id)
    return id:match("^[xrpnl]:") ~= nil
end

-- One of the versions built ahead, as it was built or with what the books of a
-- group gave it since
local function isVersion(path, entry)
    local at = tonumber(entry.progress_decimal)
    for _idx, version in ipairs(at and require("koassistant.artifacts.action_cache").getXrayLadder(path) or {}) do
        if math.abs((tonumber(version.progress_decimal) or -1) - at) < 1e-6 then
            return version.timestamp == entry.timestamp or xrayPrint(version) == xrayPrint(entry)
        end
    end
    return false
end

-- An X-Ray made in checkpoints: which of the versions built ahead a device shows
-- goes by the reader's place there and by its spoiler protection. Both devices
-- have all of them, so neither's pick is news to the other
function Parts.results.same(ctx, id, a, b)
    return id == XRAY and isVersion(ctx.path, a) and isVersion(ctx.path, b)
end

-- A result under two names: a section's as a second section, any other text as a
-- pinned answer
local function besides(ctx, key, entry)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local print = fingerprint(entry.result):sub(1, 6)
    for _type, prefix in pairs(ActionCache.SECTION_PREFIXES) do
        if key:sub(1, #prefix) == prefix then
            local copy = {}
            for k, v in pairs(entry) do copy[k] = v end
            copy.scope_label = otherVersion(entry.scope_label or key:sub(#prefix + 1))
            return { ["r:" .. key .. "-" .. print] = copy }
        end
    end
    -- (a quiz is played, not read: the newer one stays)
    if key:sub(1, #ActionCache.WIKI_PREFIX) == ActionCache.WIKI_PREFIX or key == "quiz" then return nil end
    local name = ActionCache.ARTIFACT_NAMES[key] or key
    local title, author = BookSync.nameOf(ctx.path, ctx.ui)
    local id = "pin_" .. (tonumber(entry.timestamp) or 0) .. "_" .. print
    return { ["p:" .. id] = { id = id, action_id = key, action_text = name, name = otherVersion(name),
        result = entry.result, user_prompt = "", timestamp = entry.timestamp, model = entry.model,
        provider = entry.provider, used_book_text = entry.used_book_text, used_highlights = entry.used_highlights,
        used_annotations = entry.used_annotations, used_notebook = entry.used_notebook,
        context_type = "book", book_title = title, book_author = author } }
end

-- Two lists as one, each thing once
local function united(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a or b end
    local out, had = {}, {}
    for _idx, list in ipairs({ a, b }) do
        for _jdx, thing in ipairs(list) do
            local print = fingerprint(thing)
            if not had[print] then had[print] = true; out[#out + 1] = thing end
        end
    end
    return out
end

function Parts.results.settle(ctx, id, a, b)
    local kind, key = id:match("^(%a):(.*)$")
    if kind == "x" then
        if further(a, b) then return a end
        ctx.replaces_own = true
        return b
    elseif kind == "r" then
        if further(a, b) then return a, besides(ctx, key, b) end
        return b, besides(ctx, key, a)
    elseif kind == "n" then
        -- What was set for a name in two places: both, this device's own word
        -- where only one can count
        local out = {}
        for k, v in pairs(b) do out[k] = v end
        for k, v in pairs(a) do out[k] = v end
        for _idx, list in ipairs({ "add", "ignore", "typed" }) do out[list] = united(a[list], b[list]) end
        return out
    end
    return a
end

-- The versions of an X-Ray that lie beside it: one record, the whole list. A build adds
-- to it and the reader's own changes stamp it, so its versions' stamps say what it holds

-- @param id string the record's
-- @param ways table the names of ActionCache's functions for this list
local function listPart(id, ways)
    local kind = {}
    local function call(way, ...) return require("koassistant.artifacts.action_cache")[ways[way]](...) end
    function kind.files(path)
        if STORE_CODES[path] then return {} end
        return { call("file", path) }
    end
    function kind.read(ctx)
        if STORE_CODES[ctx.path] then return {} end
        local rungs = call("get", ctx.path, ctx.copy and ctx.copy.file)
        for _idx, rung in ipairs(rungs) do
            if require("koassistant.artifacts.action_cache").isStoryGuide(rung) then ctx.left[id] = true end
        end
        if #rungs == 0 or ctx.left[id] then return {} end
        return { [id] = { rungs = rewrite(rungs, ctx.names) } }
    end
    function kind.apply(ctx, changes)
        local record = changes[id]
        if record == nil then return true end
        if not record then return call("clear", ctx.path) end
        return call("save", ctx.path, rewrite(record.rungs or {}, to_paths))
    end
    function kind.print(_id, record)
        local out = {}
        for _idx, rung in ipairs(record.rungs or {}) do
            out[#out + 1] = { rung.progress_decimal or 0, rung.timestamp or 0, rung.edited_at or 0 }
        end
        return fingerprint(out)
    end
    function kind.knows(key) return key == id end
    return kind
end

-- The ones built ahead

local LADDER = "ladder"

Parts.ahead = listPart(LADDER, { file = "getXrayLadderPath", get = "getXrayLadder", save = "saveXrayLadder",
    clear = "clearXrayLadder" })

-- The longer list, and what the other one has before its first and after its last: none
-- is lost that has no other one near its place. (Taken in turn out of both, two X-Rays
-- that call things by different names would show by turns as the reader goes on.)
function Parts.ahead.settle(_ctx, id, a, b)
    local function at(rung) return tonumber(rung.progress_decimal) or 0 end
    -- (which of two is the longer one is the same on both devices)
    local function rank(record)
        local last = record.rungs[#record.rungs]
        return { #record.rungs, at(last), tonumber(last.timestamp) or 0, Parts.ahead.print(id, record) }
    end
    local ra, rb, long, short = rank(a), rank(b), a.rungs, b.rungs
    for i = 1, #ra do
        if ra[i] ~= rb[i] then
            if rb[i] > ra[i] then long, short = short, long end
            break
        end
    end
    local near = require("koassistant.artifacts.action_cache").LADDER_TOLERANCE
    local out, first, last = {}, at(long[1]), at(long[#long])
    for _idx, rung in ipairs(short) do
        if at(rung) < first - near then out[#out + 1] = rung end
    end
    for _idx, rung in ipairs(long) do out[#out + 1] = rung end
    for _idx, rung in ipairs(short) do
        if at(rung) > last + near then out[#out + 1] = rung end
    end
    return { rungs = out }
end

-- The earlier ones, in a backup alone

local EARLIER = "earlier"

Parts.versions = listPart(EARLIER, { file = "getXrayCheckpointsPath", get = "getXrayCheckpoints",
    save = "saveXrayCheckpoints", clear = "clearXrayCheckpoints" })

local function versionId(version)
    return string.format("%s %.6f", tostring(version.timestamp), tonumber(version.progress_decimal) or 0)
end

-- Both sides', the one that was replaced last first
function Parts.versions.settle(_ctx, _id, a, b)
    local out, place = {}, {}
    for _idx, list in ipairs({ a.rungs, b.rungs }) do
        for _jdx, version in ipairs(list) do
            if not place[versionId(version)] then
                out[#out + 1] = version
                place[versionId(version)] = #out
            end
        end
    end
    local function when(version) return tonumber(version.archived_at) or 0 end
    table.sort(out, function(x, y)
        if when(x) ~= when(y) then return when(x) > when(y) end
        return place[versionId(x)] < place[versionId(y)]
    end)
    return { rungs = out }
end

-- The notebook: one record, what is written into it. The lines at its top are each device's
-- own (Notebook.textOf). What is remembered of it says it line by line (NotebookJoin.prints)

local NOTEBOOK = "notebook"

Parts.notebooks = { goes_in_use = true }

function Parts.notebooks.files(path)
    if STORE_CODES[path] then return {} end
    return { require("koassistant.chat.notebook").fileOf(path) }
end

-- Whether a notebook is an older copy of itself: another program brought it back, or it lies
-- under a card that is out
local function isOlder(path, record, known)
    local held, at = known.held and known.held[NOTEBOOK], tonumber((known.stamp or ""):match("^(%d+):"))
    if not (held and at) then return false end
    local now = lfs.attributes(Parts.notebooks.files(path)[1] or "", "modification")
    return now ~= nil and now < at - 3 and Parts.notebooks.print(NOTEBOOK, record) ~= held[1]
end

-- Only Delete Notebook deletes one on the other devices. Where it is gone for another reason (a
-- file manager, a card that is not in), was begun anew after that, lies in another folder by now
-- or is an older copy, nothing that is not in it counts as taken out: what the last sync saw is
-- forgotten, and all of it comes back. What was done with it first tells: one that was deleted
-- and begun anew was deleted; one that went missing was not, whatever became of the one begun
-- after it
function Parts.notebooks.read(ctx)
    local Notebook = require("koassistant.chat.notebook")
    local text, why = Notebook.textOf(ctx.path)
    if why then return nil, why end
    local known, done = ctx.known or {}, deviceState().notebooks[ctx.path] or {}
    local record = text and { text = text }
    ctx.seen, ctx.n_done = text, #done
    ctx.where = Notebook.getBaseDir() and Notebook.fileOf(ctx.path) or nil
    ctx.forgets = done[1] ~= "deleted" and (not text or done[1] == "begun" or known.where ~= ctx.where
        or isOlder(ctx.path, record, known))
    -- (one that nothing was ever written into is no news to anybody)
    if not text or not (text:find("%S") or known.held and known.held[NOTEBOOK]) then return {} end
    return { [NOTEBOOK] = record }
end

function Parts.notebooks.apply(ctx, changes)
    local Notebook, record = require("koassistant.chat.notebook"), changes[NOTEBOOK]
    if record then
        local is_there, has_more = Notebook.setText(ctx.path, record.text, ctx.seen)
        ctx.has_more = ctx.has_more or has_more
        return is_there
    end
    if record == false then Notebook.remove(ctx.path) end
    return true
end

--- The app moved a notebook to another place, at the reader's word: what they took out of it since
--- its last sync is taken out still.
--- @param from string|nil its file in a folder of notebooks (nil = beside the book), and to
function BookSync.notebookMoved(path, from, to)
    local file, is_noted = memoryFile(path), false
    local all = file and readTable(file) or {}
    for _code, memory in pairs(all.parts and { all } or all) do
        local known = (memory.parts or {}).notebooks
        if known and known.where == from then known.where, is_noted = to, true end
    end
    if is_noted then writeTable(file, all) end
end

function Parts.notebooks.inUse(path)
    return { [NOTEBOOK] = not STORE_CODES[path] and require("koassistant.chat.notebook").isBeingEdited(path) or nil }
end

-- What a record says, piece by piece, taken once
local says = setmetatable({}, { __mode = "k" })
function Parts.notebooks.row(_id, record)
    says[record] = says[record] or require("koassistant.chat.notebook_join").prints(record.text)
    return says[record]
end

function Parts.notebooks.print(id, record)
    return fingerprint(Parts.notebooks.row(id, record))
end

function Parts.notebooks.settle(_ctx, _id, a, b, row)
    return { text = require("koassistant.chat.notebook_join").join(a.text, b.text, row[3]) }
end

function Parts.notebooks.knows(id) return id == NOTEBOOK end

-- { [a run] = { path = its book, ids = { [record] = true } } }: answers on their way that are to
-- be saved with a book. (Weak: a run that ends without a word, a question of it left unanswered,
-- holds nothing for long)
local making = setmetatable({}, { __mode = "k" })

--- An answer is on its way that is to be saved with a book: what lies there under its name stays
--- as it is until then, on every way out of here. The answer is made from it, and is written
--- over whatever lies there then: one that another device had made would be lost.
--- @param names table keys of ActionCache; "xray" = the X-Ray, with its versions built ahead
--- @return function to be called once it is saved, or is not to come
function BookSync.holdResults(path, names)
    local run, ids = {}, {}
    for _idx, name in ipairs(names) do
        if name == "xray" then ids[XRAY], ids[LADDER] = true, true else ids["r:" .. name] = true end
    end
    making[run] = { path = path, ids = ids }
    return function() making[run] = nil end
end

-- The records of a book that are being made. A build in checkpoints writes both, the list and the
-- X-Ray it installs from it, and has its pauses
local function beingMade(path)
    local out = {}
    if STORE_CODES[path] then return out end
    local samePath = require("koassistant.storage.doc_settings").samePath
    local function isOf(book)
        for _idx, its in ipairs(BookSync.withTwins(path)) do
            if samePath(book, its) then return true end
        end
        return false
    end
    for _run, held in pairs(making) do
        if isOf(held.path) then
            for id in pairs(held.ids) do out[id] = true end
        end
    end
    local XrayAuto = require("koassistant.xray.xray_auto")
    local build = XrayAuto.ladderBuild()
    local file = build and build.file or XrayAuto.isInFlight() and XrayAuto.inFlightFile()
    if file and isOf(file) then out[XRAY], out[LADDER] = true, true end
    return out
end

function Parts.ahead.inUse(path)
    return { [LADDER] = beingMade(path)[LADDER] }
end

function Parts.results.inUse(path)
    local out = beingMade(path)
    out[LADDER] = nil
    return out
end

-- ── What a device remembers ──────────────────────────────────────────────────

-- A part's files as they are now: an untouched one costs no reading
local function stampOf(path, part)
    local out, any = {}, false
    for _idx, file in ipairs(Parts[part].files(path)) do
        local attr = lfs.attributes(file)
        any = any or attr ~= nil
        out[#out + 1] = attr and attr.modification .. ":" .. attr.size or "-"
    end
    return any and table.concat(out, " ") or nil
end

--- What this device remembers of a place's last sync. (The file beside a book has it by the
--- book's code: twins share that file. One of before 2026-12-29 has one memory, and no code)
--- @param key string the folder it syncs with: what was remembered of another
---   one, or before a backup was restored, counts for nothing
--- @return table { key, parts = { [part] = { mark, stamp, held, where = the file of a notebook that
---   is kept in a folder } } }
function BookSync.memoryOf(path, key)
    local memory
    if STORE_CODES[path] then
        memory = deviceState().places[path]
    else
        local file = memoryFile(path)
        if file and not exists(file) then
            require("koassistant.storage.storage_registry").migrateSidecarFile(path, file, BookSync.MEMORY_FILE)
        end
        memory = file and readTable(file)
        if memory and not memory.parts then memory = memory[BookSync.codeOf(path) or ""] end
    end
    if type(memory) ~= "table" or memory.key ~= key or type(memory.parts) ~= "table" then
        memory = { key = key, parts = {} }
    end
    return memory
end

function BookSync.saveMemory(path, memory)
    if STORE_CODES[path] then
        deviceState().places[path] = memory
        return
    end
    -- (it was deleted or moved a moment ago: this would make it a folder of its own again)
    local code = BookSync.codeOf(path)
    local file = code and memoryFile(path)
    local all, there = { [code or ""] = memory }, file and readTable(file) or {}
    for other, its in pairs(there.parts and {} or there) do
        if other ~= code and its.key == memory.key then all[other] = its end
    end
    if file and not writeTable(file, all) then
        logger.warn("KOAssistant sync: what was synced could not be noted, the next sync looks at it all again")
    end
end

--- The parts of a place that a sync has to look at: changed here since the last
--- one, or, by the marks in the folder's list, changed there.
--- @param marks table|nil { [part] = mark } the list's
--- @param goes function(part) whether it is synced at all
function BookSync.pending(path, memory, marks, goes)
    local out = {}
    for _idx, part in ipairs(BookSync.PARTS) do
        local known = memory.parts[part] or {}
        if goes(part) and (stampOf(path, part) ~= known.stamp or (marks or {})[part] ~= known.mark) then
            out[#out + 1] = part
        end
    end
    return out
end

-- What the list in the cloud folder says of a book, in short
-- @param marks table|nil { [part] = mark }
local function saying(marks)
    local out = {}
    for i, part in ipairs(BookSync.PARTS) do out[i] = tostring(marks and marks[part] or "-") end
    return table.concat(out, " ")
end

--- Whether the list says something of a book that this device has not looked at yet: found
--- without opening a file of the book.
--- @param marks table|nil the list's
function BookSync.isNews(path, marks)
    local known = deviceState().codes[path]
    return known ~= nil and (known[4] or saying()) ~= saying(marks)
end

--- A sync has nothing left to do for a book.
--- @param marks table|nil what the list says of it from now on
--- @return boolean whether this is news to the device's file
function BookSync.noteDone(path, marks)
    if not BookSync.isNews(path, marks) then return false end
    deviceState().codes[path][4] = saying(marks)
    return true
end

--- Whether something of a place was written here that its last sync did not see.
--- @param goes function(part) see pending
function BookSync.isBehind(path, memory, goes)
    for _idx, part in ipairs(BookSync.PARTS) do
        if goes(part) and stampOf(path, part) ~= (memory.parts[part] or {}).stamp then return true end
    end
    return false
end

--- What is still to be synced, as far as this device knows: a change of what is synced
--- (CHOICE), the two stores that are no book's, then books.
--- @param key string see memoryOf
--- @return table paths
function BookSync.waiting(key)
    local marked, out = G_reader_settings:readSetting(WAITING) or {}, {}
    if deviceState().choice_changed then out[1] = BookSync.CHOICE end
    for _idx, store in ipairs({ BookSync.GENERAL, BookSync.LIBRARY }) do
        local function goes(part) return SyncChoice.goes(store, part) end
        if SyncChoice.goes(store)
                and (marked[store] or BookSync.isBehind(store, BookSync.memoryOf(store, key), goes)) then
            out[#out + 1] = store
        end
    end
    local books = {}
    for path in pairs(marked) do
        if not STORE_CODES[path] and exists(path) and SyncChoice.goes(path) then books[#books + 1] = path end
    end
    table.sort(books)
    for _idx, path in ipairs(books) do out[#out + 1] = path end
    return out
end

-- How the join treats a part's records (SyncJoin.join)
local function waysOf(kind, ctx)
    return {
        print = kind.print,
        row = kind.row,
        settle = function(...) return kind.settle(ctx, ...) end,
        same = kind.same and function(...) return kind.same(ctx, ...) end,
        leave = function(id) return ctx.left[id] or (kind.knows ~= nil and not kind.knows(id)) end,
    }
end

--- A place's part as sync_join.exchange takes it. A sync goes on beside the app, so all of this
--- is asked anew at each look: the book can be gone by then, opened or closed, a chat of it be
--- open in a window. After it `in_use` says whether something had to be left for that reason:
--- a later sync looks again.
--- @param memory table memoryOf's: what is to be remembered is written into it
--- @param opts table { ui, features } as they are now, each time they are read
function BookSync.store(path, part, memory, opts)
    local kind = Parts[part]
    local known = memory.parts[part]
    local ctx = { path = path, left = {}, names = to_cloud, known = known }
    local store = { memory = known and known.mark and known or nil, how = waysOf(kind, ctx) }
    local busy, stamp, written = {}, nil, nil
    -- (of a result that is being made all waits)
    local is_sent = kind.goes_in_use
    store.how.keeps = function(id) return is_sent and busy[id] end
    function store.read()
        -- (without its files all that is in the cloud folder would look deleted here)
        if not (STORE_CODES[path] or exists(path)) then return nil, "in_use" end
        ctx.ui, ctx.features, ctx.left = opts.ui, opts.features, {}
        busy = kind.inUse and kind.inUse(path) or {}
        for id in pairs(is_sent and {} or busy) do ctx.left[id] = true end
        stamp, written = stampOf(path, part), writes[path]
        for _idx, file in ipairs(kind.files(path)) do
            if broken(file) then return nil, "unreadable_here" end
        end
        local records, why = kind.read(ctx)
        store.forgets = ctx.forgets
        return records, why
    end
    function store.apply(changes)
        if kind.apply(ctx, changes) then return true end
        return nil, "not_saved"
    end
    function store.remember(mark, held, left)
        store.in_use = false
        for id in pairs(left) do store.in_use = store.in_use or busy[id] or false end
        if store.take_only then return end
        -- (a notebook has more than the join knew of: that counts as written since)
        if ctx.has_more and held[NOTEBOOK] then held[NOTEBOOK][1] = held[NOTEBOOK][2] end
        -- (what was written while the file was on its way: its time and size need not tell)
        local again = store.in_use or writes[path] ~= written or ctx.has_more
        memory.parts[part] = { mark = mark, stamp = again and "again" or stamp, held = held, where = ctx.where }
        -- (what was done with it after the last look is the next sync's)
        local done = (ctx.n_done or 0) > 0 and deviceState().notebooks[path]
        if done then
            for _i = 1, ctx.n_done do table.remove(done, 1) end
            if #done == 0 then deviceState().notebooks[path] = nil end
            BookSync.saveDevice()
        end
    end
    return store
end

--- What a reader calls a record: "chat", "result", "notebook", or nil for what goes along
--- unnamed (corrected names, versions built ahead).
function BookSync.thing(part, id)
    if part == "chats" then return "chat" end
    if part == "notebooks" then return "notebook" end
    if part == "results" and id:match("^[xrp]:") then return "result" end
    return nil
end

-- ── In a backup ──────────────────────────────────────────────────────────────

--- Whether the files of a part can be read. (KOReader keeps the last whole copy of some
--- of them, ".old", and their stores read it where the file is torn. The sync does not go by
--- it: what is missing in the copy would look deleted.)
function BookSync.readable(path, part)
    for _idx, file in ipairs(Parts[part].files(path)) do
        if broken(file) and not readTable(file .. ".old") then return false end
    end
    return true
end

--- What a place has of a part, as a sync would send it.
--- @return table|nil { [id] = record }; nil = one of its files cannot be read
function BookSync.records(path, part, ui)
    if not BookSync.readable(path, part) then return nil end
    return Parts[part].read({ path = path, ui = ui, left = {}, names = to_tokens })
end

-- As long as the files under the home folder are looked through, at the most: seconds
local SEARCH = 60

--- Where a backup's books are on this device: under the path they had, where that is still
--- the same file, else by the file itself, among the books this device knows and then among
--- the files under KOReader's home folder (on a device they were just copied to, none has
--- been opened yet). Of those only the ones of a wanted size are read. Where the book is
--- nowhere, another file at its path counts for it: one that was converted anew.
--- @param books table { [path there] = { code, size } } (an older backup has neither)
--- @return table { [path there] = its path here }
function BookSync.find(books)
    local found, wanted, sizes = {}, {}, {}
    for path, book in pairs(books) do
        local code = type(book) == "table" and book.code
        if exists(path) and (not code or BookSync.codeOf(path) == code) then
            found[path] = path
        elseif code then
            wanted[code] = wanted[code] or {}
            table.insert(wanted[code], path)
        end
    end
    local function look(here)
        local code = BookSync.codeOf(here)
        for _idx, path in ipairs(code and wanted[code] or {}) do found[path] = here end
        if code then wanted[code] = nil end
    end
    for _idx, here in ipairs(next(wanted) and BookSync.books() or {}) do look(here) end
    for _code, paths in pairs(wanted) do
        for _idx, path in ipairs(paths) do sizes[books[path].size or 0] = true end
    end
    local home = next(sizes) and (G_reader_settings:readSetting("home_dir") or require("device").home_dir)
    if home then
        local files, enough = {}, os.time() + SEARCH
        require("koassistant.books.library_scanner").scanFolder(home, files, {}, nil, nil,
            { stop = function() return os.time() > enough end })
        for _idx, here in ipairs(files) do
            if sizes[lfs.attributes(here, "size")] then look(here) end
        end
    end
    for path in pairs(books) do
        if not found[path] and exists(path) then found[path] = path end
    end
    return found
end

--- A record a backup holds with its books' paths in it, as `records` gives them.
--- @param place function(path there) -> its path here, or nil
function BookSync.fromPaths(record, place)
    return rewrite(record, setmetatable({}, { __index = function(_t, path)
        local here = path:sub(1, #TOKEN) ~= TOKEN and place(path)
        return here and to_tokens[here] or nil
    end }))
end

-- The files that bringing a part here may write. One can still lie where it was before the
-- reader changed "Book metadata location", from where its store fetches it at the next look:
-- it comes here first, or it would pass for one that was not there
local function filesOf(path, part)
    local files = Parts[part].files(path)
    if STORE_CODES[path] then return files end
    local BookStore = require("koassistant.storage.book_store")
    if part == "chats" then
        files[#files + 1] = BookStore.pathFor(path, require("koassistant.chat.chat_pictures").FILE)
    elseif part == "results" then
        files[#files + 1] = Parts.ahead.files(path)[1]
        files[#files + 1] = Parts.versions.files(path)[1]
        files[#files + 1] = BookStore.pathFor(path, BookStore.SETTINGS_FILE)
    end
    for _idx, file in ipairs(files) do
        if not exists(file) then
            require("koassistant.storage.storage_registry").migrateSidecarFile(path, file, file:match("[^/]+$"))
        end
    end
    return files
end

-- For a Merge: the X-Ray a backup has, among its earlier versions, unless it is the one
-- that shows here now. Where this device's goes further it would be lost otherwise
local function withXray(path, records, xray)
    local live = require("koassistant.artifacts.action_cache").getXrayCache(path)
    if not xray or (live and xrayPrint(rewrite(live, to_tokens)) == xrayPrint(xray)) or isVersion(path, xray) then
        return records
    end
    local version = {}
    for key, value in pairs(xray) do version[key] = value end
    version.archived_at = xray.timestamp
    return { [EARLIER] = Parts.versions.settle(nil, EARLIER, records[EARLIER] or { rungs = {} },
        { rungs = { version } }) }
end

--- Bring a part a backup holds here.
--- @param records table as `records` gave them, on this device or on another one
--- @param opts table merge = as in a sync: what only this device has stays, and where
---   both have a thing nothing of it is lost; else the place has what the backup
---   has, and an X-Ray that goes is kept among the earlier versions. ui, features,
---   xray = for the part "versions", the X-Ray the backup has of the book,
---   before(files) = called before those files are written, when there is something new
--- @return boolean whether it was saved, table { [id] = record, or false: taken out } what was new
function BookSync.restore(path, part, records, opts)
    local kind = Parts[part]
    local ctx = { path = path, ui = opts.ui, features = opts.features, from_backup = true, names = to_tokens,
        left = kind.inUse and kind.inUse(path) or {} }
    local mine, how, changes = kind.read(ctx), waysOf(kind, ctx), {}
    if opts.merge then
        if part == "versions" then records = withXray(path, records, opts.xray) end
        changes = SyncJoin.join(mine, records, nil, how).apply
    else
        for id in pairs(mine) do
            if records[id] == nil and not how.leave(id) then changes[id] = false end
        end
        for id, record in pairs(records) do
            if not how.leave(id) and not (mine[id] and how.print(id, mine[id]) == how.print(id, record)) then
                changes[id] = record
            end
        end
    end
    if next(changes) == nil then return true, changes end
    if opts.before then opts.before(filesOf(path, part)) end
    return kind.apply(ctx, changes) == true, changes
end

-- ── The copies a file sync puts aside ────────────────────────────────────────

-- Syncthing, Nextcloud's app, Dropbox and the like carry whole files. Of one that was
-- changed on two devices they keep one and put the other beside it, on every device, under
-- a name with "conflict" in it: koassistant_chats.sync-conflict-20261228-170312-ABCDEFG.lua
-- (Dropbox writes it in the reader's language: "conflit", "Konflikt")

-- @param files table paths of files of ours, all in one folder
-- @return table { [file] = the copies of it, in the order of their names }
local function copiesOf(files)
    local dir, out = files[1] and files[1]:match("^(.*)/"), {}
    if not dir or lfs.attributes(dir, "mode") ~= "directory" then return out end
    for name in lfs.dir(dir) do
        for _idx, file in ipairs(name:lower():find("[ck]onfli[ck]?t") and files or {}) do
            local stem, ending = file:match("([^/]+)(%.%w+)$")
            if name:sub(1, #stem) == stem and name:sub(-#ending) == ending then
                out[file] = out[file] or {}
                table.insert(out[file], dir .. "/" .. name)
            end
        end
    end
    for _file, copies in pairs(out) do table.sort(copies) end
    return out
end

-- One of them joined with what the book has, as two devices' that never synced.
-- @param came table { chat = n, result = n } what came is counted into it
-- @return boolean whether all that is in it is there now
local function takeCopy(path, part, file, copy, opts, came)
    local kind = Parts[part]
    if broken(copy) or broken(file) then return false end
    if kind.inUse and next(kind.inUse(path)) then return false end
    local theirs = kind.read({ path = path, ui = opts.ui, left = {}, names = to_tokens,
        copy = { of = file, file = copy } })
    local how = { merge = true, ui = opts.ui, features = opts.features }
    if theirs[XRAY] then
        -- (a story guide lets no other X-Ray in: the copy waits until it is gone)
        local ActionCache = require("koassistant.artifacts.action_cache")
        if ActionCache.isStoryGuide(ActionCache.getXrayCache(path)) then return false end
    end
    local saved, new = BookSync.restore(path, part, theirs, how)
    if saved and theirs[XRAY] then
        -- (where the book's own X-Ray goes further, this one is among the earlier versions)
        saved = BookSync.restore(path, "versions", {}, { merge = true, xray = theirs[XRAY], ui = opts.ui,
            features = opts.features })
    end
    if not saved then return false end
    -- (looked at once more: only then the copy goes)
    local _saved, missing = BookSync.restore(path, part, theirs, how)
    for id, record in pairs(new) do
        local thing = record and not missing[id] and BookSync.thing(part, id)
        if thing then came[thing] = (came[thing] or 0) + 1 end
    end
    return next(missing) == nil
end

--- What lies in such copies beside a book joins what the book has: nothing of either side is
--- lost, and a copy goes once all of it is there. One that cannot be read yet, or that is
--- about something in use, waits for the next time.
--- @param opts table { ui, features }
--- @return table|nil { chat = n, result = n } what came; nil = there was no copy
function BookSync.takeCopies(path, opts)
    local files, ways, came = {}, {}, {}
    local function add(file, way)
        if file then files[#files + 1], ways[file] = file, way end
    end
    local pathFor = require("koassistant.storage.book_store").pathFor
    local ChatPictures = require("koassistant.chat.chat_pictures")
    local Notebook = require("koassistant.chat.notebook")
    for _idx, part in ipairs({ "chats", "ahead", "results", "versions" }) do
        for _jdx, own in ipairs(Parts[part].files(path)) do
            add(own, function(copy) return takeCopy(path, part, own, copy, opts, came) end)
        end
        if part == "chats" then
            local own = pathFor(path, ChatPictures.FILE)
            add(own, function(copy)
                local pictures = not broken(own) and readTable(copy)
                return pictures and ChatPictures.join(path, pictures)
            end)
        end
    end
    -- (one in a folder of the reader's own is theirs to look after)
    local notebook = Notebook.getPath(path)
    if notebook and notebook == pathFor(path, notebook:match("[^/]+$")) then
        add(notebook, function(copy) return Notebook.take(path, copy) end)
    end
    -- What each device finds again by itself: nothing of the reader's is in it
    for _idx, entry in ipairs(require("koassistant.storage.storage_registry").byLocation("sidecar_file")) do
        if entry.rebuildable then add(pathFor(path, entry.ref), function() return true end) end
    end
    local copies = copiesOf(files)
    if next(copies) == nil then return nil end
    for _idx, file in ipairs(files) do
        for _jdx, copy in ipairs(copies[file] or {}) do
            if ways[file](copy) then
                os.remove(copy)
            else
                logger.dbg("KOAssistant: a file sync's copy waits for the next time:", file:match("[^/]+$"))
            end
        end
    end
    return came
end

BookSync._parts = Parts  -- (the tests: what each kind does with a record changed on both sides)
BookSync._copiesOf = copiesOf

return BookSync
