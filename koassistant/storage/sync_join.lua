--[[--
How what two devices have becomes one (sync between devices, B506). Pure: no
KOReader, no network, no screen.

A file in the cloud folder holds RECORDS by their id (a chat, a saved result, a
pinned answer). A device that syncs reads the file, joins it with its own
records, takes what is new, and sends the joined file back. What makes the join
right is what the device remembers of its last sync: for each record two
fingerprints, its own and the file's. With them it can tell who changed a
record since:

  * only the other side did: that one is taken;
  * only this device did: that one is sent;
  * both did: the kind's own rule settles it (`how.settle`), and nothing a
    reader made is lost by it;
  * a record that was in both places and is gone from one: it was deleted there,
    and goes from the other too, unless that one was changed since;
  * a record nobody remembers: it is new, and goes where it is missing.

A device that remembers nothing takes both sides together and deletes nothing.
That is the safe way whenever the memory cannot be trusted, so each file carries
the MARKS of its last uploads: a device's memory counts only while the mark it
saw last is among them. A cloud that lets two devices write over each other
(Dropbox, FTP) can lose an upload; its mark is then missing, the device joins
without its memory, and what was lost is sent again.

@module koassistant.storage.sync_join
]]

local SyncJoin = {}

--- The newest shape of the files this version reads: 2 has a list of books that says what
--- is synced (sync_choice.lua), which a version that knows nothing of it must not write to;
--- all others have 1. One with a higher number was written by a newer KOAssistant: it is
--- left alone, and the reader is told to update.
SyncJoin.VERSION = 2

-- How many uploads a file remembers: a device that was away for more of them
-- joins without its memory
local MARKS_KEPT = 200
-- How often a sync starts over because another device wrote in between
local ROUNDS = 5

-- ── Fingerprints ─────────────────────────────────────────────────────────────

-- A value as text that is the same on every device: keys in order, strings with
-- their length, numbers written one way
local function spell(v, out)
    local kind = type(v)
    if kind == "table" then
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b)
            if type(a) ~= type(b) then return type(a) < type(b) end
            return a < b
        end)
        out[#out + 1] = "{"
        for _idx, k in ipairs(keys) do
            spell(k, out)
            spell(v[k], out)
        end
        out[#out + 1] = "}"
    elseif kind == "string" then
        out[#out + 1] = "s" .. #v .. ":"
        out[#out + 1] = v
    elseif kind == "number" then
        out[#out + 1] = string.format("n%.14g;", v)
    else
        out[#out + 1] = tostring(v) .. ";"
    end
end

--- @return string 16 characters
function SyncJoin.fingerprint(value)
    local out = {}
    spell(value, out)
    return (require("ffi/sha2").md5(table.concat(out)):sub(1, 16))
end

--- A mark no other upload has, on whatever device.
function SyncJoin.newMark()
    return SyncJoin.fingerprint({ os.time(), os.clock(), tostring({}), math.random(1, 2 ^ 30), math.random(1, 2 ^ 30) })
end

-- ── The files ────────────────────────────────────────────────────────────────

--- A file of the cloud folder as a table. It is read as text alone (never
--- compiled code), and it finds nothing of KOReader's or of ours to call.
--- @return table|nil data, string|nil why "unreadable" | "newer"
function SyncJoin.decode(text)
    local chunk = type(text) == "string" and load(text, "=sync", "t", {})
    local ok, data = pcall(chunk or error)
    if not (chunk and ok and type(data) == "table" and type(data.v) == "number") then return nil, "unreadable" end
    if data.v > SyncJoin.VERSION then return nil, "newer" end
    return data
end

function SyncJoin.encode(data)
    data.v = data.v or 1
    return "-- KOAssistant: written by its sync, not to be edited\nreturn " .. require("dump")(data) .. "\n"
end

-- Whether a file has everything a device saw in it at its last sync
local function follows(file, mark)
    for _idx, seen in ipairs(type(file.seen) == "table" and file.seen or {}) do
        if seen == mark then return true end
    end
    return false
end

-- ── The join ─────────────────────────────────────────────────────────────────

local function idsOf(mine, theirs)
    local ids = {}
    for id in pairs(mine) do ids[#ids + 1] = id end
    for id in pairs(theirs) do
        if mine[id] == nil then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

--- Bring two sets of records together.
--- @param mine table { [id] = record } what this device has
--- @param theirs table { [id] = record } what the file has
--- @param held table|nil { [id] = { mine's, the file's fingerprint, ... } } as of the last sync
--- @param how table the kind's own ways:
---   print(id, record) -> its fingerprint
---   settle(id, mine, theirs, row) -> the record that stays, { [id] = record } kept beside it | nil
---   leave(id) -> true for a record this sync must not touch (it is in use here,
---     or of a kind this version does not know)
---   same(id, mine, theirs) -> true where two that differ need no settling: which
---     of them is there is each device's own matter
--- @return table { apply = { [id] = record, or false: take it out } for this device,
---   joined = what the file holds from now on, send = whether that is news to it,
---   given = { [id] = true } what changes in the file, prints = { [id] = mine's fingerprint },
---   came, went, gone, removed = lists of ids: taken, sent, deleted here, deleted there }
function SyncJoin.join(mine, theirs, held, how)
    held = held or {}
    local r = { apply = {}, joined = {}, send = false, given = {}, prints = {},
        came = {}, went = {}, gone = {}, removed = {} }
    for id, record in pairs(theirs) do r.joined[id] = record end
    local function take(id, record)
        r.apply[id] = record
        r.came[#r.came + 1] = id
    end
    local function give(id, record)
        r.joined[id], r.given[id], r.send = record, true, true
        r.went[#r.went + 1] = id
    end
    for _idx, id in ipairs(idsOf(mine, theirs)) do
        local a, b, row = mine[id], theirs[id], held[id] or {}
        if not (how.leave and how.leave(id)) then
            local fa, fb = a and how.print(id, a), b and how.print(id, b)
            r.prints[id] = fa
            if a and b then
                if fa ~= fb and not (how.same and how.same(id, a, b)) then
                    local mine_changed, theirs_changed = fa ~= row[1], fb ~= row[2]
                    if mine_changed and theirs_changed then
                        local stays, beside = how.settle(id, a, b, row)
                        local fs = how.print(id, stays)
                        if fs ~= fa then take(id, stays) end
                        if fs ~= fb then give(id, stays) end
                        for other, record in pairs(beside or {}) do
                            if mine[other] == nil then take(other, record) end
                            if theirs[other] == nil then give(other, record) end
                        end
                    elseif theirs_changed then
                        take(id, b)
                    elseif mine_changed then
                        give(id, a)
                    end
                end
            elseif a then
                if fa == row[1] then
                    r.apply[id] = false
                    r.gone[#r.gone + 1] = id
                else
                    give(id, a)
                end
            elseif fb == row[2] then
                r.joined[id], r.given[id], r.send = nil, true, true
                r.removed[#r.removed + 1] = id
            else
                take(id, b)
            end
        end
    end
    return r
end

-- What to remember: for each record in both places the two fingerprints (and
-- what else the kind wants kept, how.row). `pending`: the file does not have
-- what this device gave it yet, so those rows stay as they were
local function rowsOf(r, records, mine, held, how, pending)
    held = held or {}
    local rows = {}
    for id, record in pairs(records) do
        if (how.leave and how.leave(id)) or (pending and r.given[id]) then
            rows[id] = held[id]
        elseif mine[id] ~= nil then
            local fa = r.apply[id] == nil and r.prints[id] or how.print(id, mine[id])
            rows[id] = { fa, how.print(id, record), how.row and how.row(id, record) or nil }
        end
    end
    return rows
end

-- A file of the folder; one that is not there is an empty one. One that cannot
-- be read was cut off: on its way here (then it comes whole the second time), or
-- on its way there (FTP). Every device still has what it put into that one: it
-- is started anew (`damaged`), the piece kept beside it
-- @param no_copy boolean|nil true = the piece is not kept
local function fetch(door, name, no_copy)
    local text, etag
    for _try = 1, 2 do
        local state
        state, text, etag = door.get(name)
        if not state then return nil, text end
        if state == "absent" then return {} end
        local file, why = SyncJoin.decode(text)
        if file then return file, etag end
        if why ~= "unreadable" then return nil, why end
    end
    if no_copy then return {}, etag end
    local kept, why = door.put(SyncJoin.damagedName(name), text)
    if not kept then return nil, why end
    return { damaged = true }, etag
end

--- Where what is left of a file that was cut off lies, beside the new one, which says so
--- (`damaged`).
function SyncJoin.damagedName(name)
    return (name:gsub("%.lua$", "") .. "_damaged.lua")
end

--- Change a file of the folder that other devices write too.
--- @param door table the way to the folder:
---   get(name) -> "there", text, etag | "absent" | nil, why
---   put(name, text, etag) -> "done" | "changed" (another device wrote since) | nil, why
--- @param name string the file
--- @param change function(file) -> what the file is to hold | nil (leave it as it is)
---   | nil, why (stop); called again with what is there by then each time another
---   device wrote in between
--- @param no_copy boolean|nil true = of a file that was cut off nothing is kept
--- @return boolean|nil true, string|nil why
function SyncJoin.write(door, name, change, no_copy)
    local refused
    for _round = 1, ROUNDS do
        local file, etag = fetch(door, name, no_copy)
        if not file then return nil, etag end
        local data, why = change(file)
        if not data then
            if why then return nil, why end
            return true
        end
        -- A server that refuses the very tag it gave a moment ago does not know
        -- its own tags: written without one, the marks watch over it
        local put
        put, why = door.put(name, SyncJoin.encode(data), etag ~= refused and etag or nil)
        if not put then return nil, why end
        if put == "done" then return true end
        refused = etag
    end
    return nil, "busy"
end

--- One file of the cloud folder and what this device has, brought together.
--- @param door table, name string: see write
--- @param store table this device's side:
---   how = see join; memory = { mark, held } | nil, the last sync's when it counts
---   read() -> { [id] = record } | nil, why
---   apply(changes) -> true | nil, why
---   remember(mark, held)
---   v = the shape of the file (see VERSION), where it is not the one it had
---   no_copy = see write
---   take_only = true: what is new in the file comes here, and it stays as it is
--- @return table|nil what the join did (see join) with `mark` and `file`, the file as it
---   was; string|nil why
function SyncJoin.exchange(door, name, store)
    local how, memory = store.how, store.memory
    local file, mine, held, r
    local came = {}
    local ok, why = SyncJoin.write(door, name, function(found)
        -- Another device wrote in between. What came from the file as it was is
        -- known by now; what this device has to give is still to be given
        if r then
            memory = file.mark and { mark = file.mark, held = rowsOf(r, file.records, mine, held, how, true) } or nil
        end
        file = found
        file.records = type(file.records) == "table" and file.records or {}
        local failed
        mine, failed = store.read()
        if not mine then return nil, failed end
        held = memory and follows(file, memory.mark) and memory.held or nil
        r = SyncJoin.join(mine, file.records, held, how)
        -- (what an earlier round took or deleted here is told with the last one's)
        for id, record in pairs(came) do
            local list = record and r.came or r.gone
            if r.apply[id] == nil then list[#list + 1] = id end
        end
        if next(r.apply) ~= nil then
            local saved
            saved, failed = store.apply(r.apply)
            if not saved then return nil, failed end
            mine, failed = store.read()
            if not mine then return nil, failed end
            for id, record in pairs(r.apply) do came[id] = record end
        end
        r.mark, r.file = file.mark, file
        if store.take_only then
            r.went, r.removed = {}, {}
            return nil
        end
        if not r.send then return nil end
        r.mark = SyncJoin.newMark()
        local seen = { r.mark }
        for _idx, mark in ipairs(type(file.seen) == "table" and file.seen or {}) do
            if #seen < MARKS_KEPT then seen[#seen + 1] = mark end
        end
        -- (whatever else the file holds stays in it: the list of books)
        local data = {}
        for key, value in pairs(file) do data[key] = value end
        data.v, data.mark, data.seen, data.records = store.v or file.v, r.mark, seen, r.joined
        return data
    end, store.no_copy)
    if not ok then return nil, why end
    store.remember(r.mark, rowsOf(r, r.joined, mine, held, how))
    return r
end

return SyncJoin
