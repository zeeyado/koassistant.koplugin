--[[--
The pictures of a chat about a book, after the session that took them (B085):
what the chat's saved messages say about each, which of them are kept in the
book's folder, and how one comes back to be looked at or sent again.

What the book's file can draw again is never stored. A picture of a PDF, a DjVu,
a comic or a picture file, a whole page or a part of one, is remembered by its
place (`record.at`, set where it was taken: page_capture.lua) and drawn again
from the file.

A page of an EPUB cannot be: where its lines stand is the screen's and the
font's. So a part of such a page, and a picture taken out of the book, are kept
beside the book's chats, in koassistant_chat_pictures.lua. Never a whole page,
and never a picture whose words are the chat's first answer (an action with
`picture_not_kept`: Read as Text, Translate).

A kept picture belongs to the chats that hold it and goes with the last of them.
Every write of a book's chats ends in BookStore.writeChats, which calls `follow`:
one chat deleted, all of them, a backup restored over them. A backup has the file
as it is, and a restore brings the pictures the book's chats then hold (`settle`).

Only pictures of the chat's own book come back. A general chat, a library chat
and a picture of another book keep the line that names the picture, no more:
what may be sent of a book is the reader's setting for that book, and the
question before a reply asks about the chat's own.

A saved record says in `kept` what was decided about it: true = its data is in
that file, false = it is not (it is drawn again where the record has `at`, and
gone where it has none). nil = not saved yet.

@module koassistant.chat.chat_pictures
]]

local BookStore = require("koassistant.storage.book_store")
local Pictures = require("koassistant.request.pictures")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")

local ChatPictures = {}

ChatPictures.FILE = "koassistant_chat_pictures.lua"

-- The most one book keeps (the pictures' own bytes): past it the oldest go. A
-- part of a page takes 5 to 60 KB, a photograph a few hundred. The file is read
-- and written whole, on readers with little memory.
ChatPictures.MOST_BYTES = 6 * 1000 * 1000

--------------------------------------------------------------------------------
-- The book's file
--------------------------------------------------------------------------------

-- Where it is, or nil when the book has none; and where it goes. (KOReader's
-- place for a book's data can have changed since: it is looked for there too.)
local function fileOf(path)
    local place = BookStore.pathFor(path, ChatPictures.FILE)
    if not place then return nil, nil end
    if lfs.attributes(place, "mode") == "file"
            or require("koassistant.storage.storage_registry").migrateSidecarFile(path, place, ChatPictures.FILE) then
        return place, place
    end
    return nil, place
end

-- { [picture id] = { mime, when = the time it was kept, chats = { [chat id] = true },
--   data = the picture in base64 } }
local function read(file)
    local ok, stored = pcall(dofile, file)
    if ok and type(stored) == "table" then return stored end
    logger.warn("KOAssistant: the pictures of a book's chats could not be read")
    return {}
end

-- Written to a file beside it and renamed over it: a write that is cut off
-- never tears what was there. Without a picture there is no file.
local function write(file, stored)
    if next(stored) == nil then
        os.remove(file)
        return true
    end
    require("util").makePath(file:match("^(.*)/"))
    local tmp = file .. ".tmp"
    local out = io.open(tmp, "w")
    if not out then return false end
    local ok = out:write("return {\n")
    for id, p in pairs(stored) do
        local chats = {}
        for chat_id in pairs(p.chats) do chats[#chats + 1] = string.format("[%q] = true", chat_id) end
        ok = ok and out:write(string.format("[%q] = { mime = %q, when = %d, chats = { %s },\ndata = \"",
            id, p.mime, p.when, table.concat(chats, ", ")), p.data, "\" },\n")
    end
    ok = ok and out:write("}\n")
    ok = out:close() and ok
    if not (ok and os.rename(tmp, file)) then
        os.remove(tmp)
        logger.warn("KOAssistant: the pictures of a chat could not be written")
        return false
    end
    return true
end

-- Which chats hold which picture, as last read or written: a book's chats are
-- written after every answer, and the file holds the pictures themselves
local seen = {}

local function stampOf(file)
    local attr = lfs.attributes(file)
    return attr and attr.modification .. ":" .. attr.size
end

local function remember(file, stored)
    local holders = {}
    for id, p in pairs(stored) do holders[id] = p.chats end
    seen[file] = { stamp = stampOf(file), holders = holders }
    return holders
end

local function holdersIn(file)
    local known = seen[file]
    if known and known.stamp == stampOf(file) then return known.holders end
    return remember(file, read(file))
end

-- The oldest go until the rest fits; the ones just added stay
local function trim(stored, added)
    local total, old = 0, {}
    for id, p in pairs(stored) do
        total = total + #p.data
        if not added[id] then old[#old + 1] = id end
    end
    table.sort(old, function(a, b)
        if stored[a].when ~= stored[b].when then return stored[a].when < stored[b].when end
        return a < b
    end)
    for _idx, id in ipairs(old) do
        -- (base64 makes four letters of three bytes)
        if total * 3 / 4 <= ChatPictures.MOST_BYTES then return end
        total = total - #stored[id].data
        stored[id] = nil
    end
end

--- The file with the pictures of a book's chats, nil when it has none.
function ChatPictures.fileOf(path)
    return (fileOf(path))
end

-- Whether each picture of one is in the other, for the same chats
local function covers(stored, other)
    for id, p in pairs(stored) do
        local there = other[id]
        if not there or there.data ~= p.data then return false end
        for chat_id in pairs(p.chats) do
            if not there.chats[chat_id] then return false end
        end
    end
    return true
end

--- After a restore of its chats: a book keeps the pictures they hold, out of its own
--- and those the backup has.
--- @param path string  the book
--- @param brought table  the backup's file of pictures, as a table
--- @param before function  called with the book's file before it is written
--- @return boolean  false = they could not be written
function ChatPictures.settle(path, brought, before)
    local file, place = fileOf(path)
    if not file and next(brought) == nil then return true end
    local mine, stored = file and read(file) or {}, {}
    for chat_id, chat in pairs(BookStore.readChats(path)) do
        for _idx, record in ipairs(ChatPictures.ofChat(chat.messages)) do
            local p = record.kept and (brought[record.id] or mine[record.id])
            if p then
                stored[record.id] = stored[record.id] or { mime = p.mime, when = p.when, data = p.data, chats = {} }
                stored[record.id].chats[chat_id] = true
            end
        end
    end
    trim(stored, {})
    if covers(stored, mine) and covers(mine, stored) then return true end
    before(place)
    if not write(place, stored) then return false end
    remember(place, stored)
    return true
end

--- Pictures of the same book from a copy of its file (BookSync.takeCopies), once the
--- chats are there.
--- @return boolean  whether all of them are in the book's file now
function ChatPictures.join(path, other)
    if not ChatPictures.settle(path, other, function() end) then return false end
    local file = fileOf(path)
    return covers(other, file and read(file) or {})
end

-- Puts pictures into the book's file as this chat's, and marks the records of
-- the ones that are in it
local function keep(path, chat_id, records)
    local file, place = fileOf(path)
    local holders = file and holdersIn(file) or {}
    local new = {}
    for _idx, record in ipairs(records) do
        local chats = holders[record.id]
        if chats and chats[chat_id] then
            record.kept = true
        elseif chats or Pictures.has(record) then
            new[#new + 1] = record
        end
    end
    if #new == 0 then return end
    local stored, added = file and read(file) or {}, {}
    for _idx, record in ipairs(new) do
        local p = stored[record.id]
        if not p and Pictures.has(record) then
            p = { mime = record.mime, when = os.time(), chats = {}, data = (require("mime").b64(Pictures.get(record))) }
            stored[record.id] = p
        end
        if p then p.chats[chat_id] = true end
        added[record.id] = true
    end
    trim(stored, added)
    if not write(place, stored) then return end
    remember(place, stored)
    for _idx, record in ipairs(new) do record.kept = stored[record.id] ~= nil end
end

--- The chats of a book as they were just written: a picture whose last chat is
--- gone goes too.
--- @param path string  the book
--- @param chats table  { [chat id] = chat }, all of them
function ChatPictures.follow(path, chats)
    local file = fileOf(path)
    if not file then return end
    local gone = false
    for _id, held_by in pairs(holdersIn(file)) do
        for chat_id in pairs(held_by) do gone = gone or chats[chat_id] == nil end
    end
    if not gone then return end
    local stored = read(file)
    for id, p in pairs(stored) do
        for chat_id in pairs(p.chats) do
            if chats[chat_id] == nil then p.chats[chat_id] = nil end
        end
        if next(p.chats) == nil then stored[id] = nil end
    end
    if write(file, stored) then remember(file, stored) end
end

--------------------------------------------------------------------------------
-- A chat that is saved
--------------------------------------------------------------------------------

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

-- Whether the first answer of a chat is its picture's own words
local function wordsAreTheAnswer(action_id)
    local action = action_id and require("koassistant.prompts.actions").getById(action_id)
    return action ~= nil and action.picture_not_kept == true
end

--- The messages of a chat as its store keeps them. What is to be kept of its
--- pictures is written here, before the chat is. The conversation's own records
--- stay as they are: the copies say what was decided.
--- @param path string  the store: a book's path, or the general or library one
--- @param chat_id string
--- @param messages table  the conversation's
--- @param action_id string|nil  the action the chat began with
--- @return table  the same list when there is nothing to say about a picture
function ChatPictures.forSaving(path, chat_id, messages, action_id)
    local a_book = BookStore.pathFor(path, ChatPictures.FILE) ~= nil
    local out, to_keep, first = nil, {}, true
    for i, message in ipairs(messages) do
        local pictures
        for j, record in ipairs(type(message.pictures) == "table" and message.pictures or {}) do
            if record.kept == nil then
                pictures = pictures or copy(message.pictures)
                local saved = copy(record)
                pictures[j] = saved
                saved.kept = false
                if not a_book or Pictures.bookOf(record) ~= path then
                    saved.at = nil
                elseif not saved.at and saved.kind ~= "page" and not (first and wordsAreTheAnswer(action_id)) then
                    to_keep[#to_keep + 1] = saved
                end
            end
        end
        if pictures then
            out = out or copy(messages)
            out[i] = copy(message)
            out[i].pictures = pictures
        end
        if message.role ~= "system" then first = false end
    end
    if #to_keep > 0 then keep(path, chat_id, to_keep) end
    return out or messages
end

--------------------------------------------------------------------------------
-- A picture that comes back
--------------------------------------------------------------------------------

--- The pictures of a chat in the order they were sent, each one once.
function ChatPictures.ofChat(messages)
    local list, met = {}, {}
    for _idx, message in ipairs(messages or {}) do
        for _i, record in ipairs(type(message.pictures) == "table" and message.pictures or {}) do
            if record.id and not met[record.id] then
                met[record.id] = true
                list[#list + 1] = record
            end
        end
    end
    return list
end

--- Whether a picture of a chat can be had: this session holds it, it is kept,
--- or the book's file is there to draw it from.
--- @param path string|nil  the chat's book
function ChatPictures.canBring(record, path)
    if Pictures.has(record) then return true end
    if record.kept then
        local file = fileOf(path)
        return file ~= nil and holdersIn(file)[record.id] ~= nil
    end
    return record.at ~= nil and path ~= nil and lfs.attributes(path, "mode") == "file"
end

--- Pictures of a chat back in this session's memory, each under its own id
--- (Pictures.has says which ones came).
--- @param records table  ofChat's, or some of them
--- @param path string|nil  the chat's book
--- @param ui table|nil  the reader, when a book is open: its own document is
---   drawn from when it is that book
function ChatPictures.bring(records, path, ui)
    local stored
    for _idx, record in ipairs(records) do
        if not Pictures.has(record) then
            if record.kept then
                if not stored then
                    local file = fileOf(path)
                    stored = file and read(file) or {}
                end
                local p = stored[record.id]
                if p then Pictures.restore(record, (require("mime").unb64(p.data)), p.mime) end
            elseif record.at and path then
                Pictures.restore(record, require("koassistant.ui.page_capture").again(record.at, path, ui))
            end
        end
    end
end

--- Test seam: what was read of the files is forgotten.
function ChatPictures._forget()
    seen = {}
end

return ChatPictures
