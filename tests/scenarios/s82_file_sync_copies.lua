--[[
A file sync of the reader's own (Syncthing and the like) carries a book's folder from
device to device, and two devices had changed the same files before it ran: it keeps one
version and puts the other beside it, under a name with "conflict" in it. When the book is
opened, what is in such a copy joins what the book has (koassistant/storage/book_sync.lua,
takeCopies). No cloud folder is set up here: none of our own sync is on.

The other device's version is made by the plugin's own writers, from the same files:

  1. A chat that went on in both places is two chats, a new one comes, one that was deleted
     on one side alone is there again. Of two recaps the one that reaches further stays, the
     other is a pinned answer. The X-Ray that reaches further shows, the other is among its
     earlier versions. Names, pinned answers and the notebook have what both had.
  2. The copies are gone then, but the one of the book's own settings: the file sync's own
     choice stands there, and its copy is the reader's.
  3. The next opening finds nothing to do and says nothing.
  4. The other device has the same two versions of each file, and comes to the same: what
     the file sync then compares is no new conflict that never ends.
  5. A copy that is cut off, and one that comes while a chat is open, wait.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ provider = "anthropic", enable_streaming = false, enable_book_text_extraction = true,
    _privacy_ask_migrated = true })

local lfs = require("libs/libkoreader-lfs")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSync = require("koassistant.storage.book_sync")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local Notebook = require("koassistant.chat.notebook")
local PinnedManager = require("koassistant.artifacts.pinned_manager")
local WriteBack = require("koassistant.xray.artifact_writeback")
local json = require("json")
local FERRY = "The Ferry"

S.open(FERRY)
local book = S.ui.document.file
local dir = book:gsub("%.epub$", ".sdr")

local function bytes(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end
local function put(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end
-- { [name] = what is in it } of our files beside the book
local function files()
    local out = {}
    for name in lfs.dir(dir) do
        if name:find("^koassistant_") and not name:find("%.old$") then out[name] = bytes(dir .. "/" .. name) end
    end
    return out
end
local function putAll(all)
    for name in pairs(files()) do os.remove(dir .. "/" .. name) end
    for name, text in pairs(all) do put(dir .. "/" .. name, text) end
    require("koassistant.storage.book_store").invalidate(book)
end
local function copies()
    local out = {}
    for name in pairs(files()) do
        if name:find("conflict", 1, true) then out[#out + 1] = name end
    end
    table.sort(out)
    return table.concat(out, " ")
end
local function conflictName(name)
    return (name:gsub("%.(%w+)$", ".sync-conflict-20261228-170312-ABCDEFG.%1"))
end

-- A chat with these lines, a question and an answer by turns
local function chat(id, title, ...)
    local h = MessageHistory:new(nil, nil)
    for i, line in ipairs({ ... }) do
        if i % 2 == 1 then h:addUserMessage(line) else h:addAssistantMessage(line, "claude-haiku-5-5") end
    end
    h.conversation_id = id
    Manager:new():saveConversation(h, { path = book, ui = S.ui, title = title,
        config = { provider = "anthropic", features = {} } })
end
local function chats() return Manager:new():readStore(book) end
local function idsOf()
    local ids = {}
    for id in pairs(chats()) do ids[#ids + 1] = id end
    table.sort(ids)
    return table.concat(ids, " ")
end
local function recap(text, at)
    assert(ActionCache.set(book, "recap", text, at, { model = "fixture", used_book_text = true }))
end
local function pin(id, text)
    assert(PinnedManager.addPin(book, { id = id, name = text, result = text, timestamp = 1767000000, context_type = "book" }))
end
-- The book's X-Ray gone on to a place, with one more person in it
local function xray(at, name)
    local entry = ActionCache.getXrayCache(book)
    local data = json.decode(entry.result)
    table.insert(data.characters or data.key_figures, { name = name, description = name .. " came late." })
    local meta = {}
    for k, v in pairs(entry) do meta[k] = v end
    meta.timestamp = 1767000000 + math.floor(at * 100)
    assert(WriteBack.commitXray(book, json.encode(data), at, meta, { limit = 3 }))
end
local function names(who, as)
    local all = ActionCache.getUserAliases(book)
    all[who] = { add = { as } }
    assert(ActionCache.setUserAliases(book, all) ~= false)
end

-- What the reader is told in passing
local told = {}
do
    local Notification = require("ui/widget/notification")
    local new = Notification.new
    Notification.new = function(class, o)
        if o and o.text then told[#told + 1] = o.text end
        return new(class, o)
    end
end
local function openAgain()
    S.closeAll()
    S.close()
    told = {}
    S.open(FERRY)
    S.settle(6)
    local lines = {}
    for _idx, text in ipairs(told) do
        if text:find("Received from", 1, true) then lines[#lines + 1] = text end
    end
    return table.concat(lines, " / ")
end

-- ── What both devices had ───────────────────────────────────────────────────
chat("c1", "The lamp", "Who keeps the lamp?", "The ferryman's sister.")
chat("c2", "The name", "What is the ferry called?", "It has no name.")
recap("The recap both had.", 0.2)
pin("pin_1", "Kept long ago")
assert(Notebook.appendSnippet(book, "An entry both had", { timestamp = "2026-12-01 10:00" }))
S.close()
local base = files()

-- ── The other device ────────────────────────────────────────────────────────
S.open(FERRY)
chat("c1", "The lamp", "Who keeps the lamp?", "The ferryman's sister.", "And after her?", "Nobody knows.")
chat("c3", "The orchard", "Where is the orchard?", "Past the landing.")
recap("The recap of the other device, which reaches less far.", 0.4)
pin("pin_2", "Kept on the other device")
xray(0.5, "Osric")
names("Ferryman", "the old man")
assert(Notebook.appendSnippet(book, "An entry of the other device", { timestamp = "2026-12-28 09:00" }))
S.close()
-- Its X-Rays with that person in them: the one it shows, and the one it kept itself when the
-- names from the group's other book came to it
local osric = { ActionCache.getXrayCache(book) }
for _idx, version in ipairs(ActionCache.getXrayCheckpoints(book)) do
    if version.result:find("Osric", 1, true) then osric[#osric + 1] = version end
end
local other = files()
other["koassistant_xray_index.lua"] = "return { a = 1 }"
other["koassistant_sync.lua"] = "return { key = 'another device' }"

-- ── This device, from the same files ────────────────────────────────────────
putAll(base)
S.open(FERRY)
chat("c1", "The lamp", "Who keeps the lamp?", "The ferryman's sister.", "Is it lit by day?", "Never.")
chat("c4", "The season", "Is it autumn?", "Late autumn.")
assert(Manager:new():deleteChat(book, "c2"))
recap("The recap of this device.", 0.6)
pin("pin_3", "Kept on this device")
xray(0.7, "Tamsin")
names("Sister", "the keeper")
assert(Notebook.appendSnippet(book, "An entry of this device", { timestamp = "2026-12-28 10:00" }))
S.close()
local mine = files()

-- ── The file sync has run: this device's version stands, the other one beside it ──
local both, changed = {}, 0
for name, text in pairs(mine) do both[name] = text end
for name, text in pairs(other) do
    if text ~= mine[name] then
        both[conflictName(name)] = text
        changed = changed + 1
    end
end
S.note("changed on both:", changed)
putAll(both)
S.check(changed >= 6 and copies():find("koassistant_chats.sync-conflict", 1, true) ~= nil, "the file sync put its copies beside: " .. copies())

local line = openAgain()
S.check(line:find("^Received from your other devices: Chats: 3, Saved results: %d$") ~= nil, "the reader is told in one line: " .. line)

-- 1. What the book has now
local function holds()
    local all, texts = chats(), {}
    for id, c in pairs(all) do texts[#texts + 1] = id .. "=" .. #c.messages .. "/" .. tostring(c.title) end
    table.sort(texts)
    return table.concat(texts, " | ")
end
local second
for id in idsOf():gmatch("%S+") do second = id:match("^c1%-%x+$") or second end
S.check(second ~= nil and #chats().c1.messages == 4 and #chats()[second].messages == 4, "the chat that went on in both places is two, each whole: " .. holds())
S.check(chats().c3 ~= nil and chats().c4 ~= nil and chats().c2 ~= nil, "both devices' new chats, and the one that was deleted on one of them alone")
local entry = ActionCache.get(book, "recap")
S.check(entry.result == "The recap of this device.", "the recap that reaches further stays")
local pins, by = PinnedManager.getPinnedForDocument(book), {}
for _idx, p in ipairs(pins) do by[p.result] = p.name end
S.check(by["Kept on this device"] and by["Kept on the other device"] and by["Kept long ago"] and #pins == 4
    and tostring(by["The recap of the other device, which reaches less far."]):find("other version", 1, true) ~= nil,
    "the pinned answers of both, and the other recap as one more")
local live = ActionCache.getXrayCache(book)
local earlier = {}
for _idx, version in ipairs(ActionCache.getXrayCheckpoints(book)) do
    if version.result:find("Osric", 1, true) then earlier[#earlier + 1] = version.progress_decimal end
end
S.check(live.result:find("Tamsin", 1, true) and live.progress_decimal == 0.7 and #earlier == #osric,
    "the X-Ray that reaches further shows, the other device's are among its earlier versions: " .. #earlier .. " of " .. #osric)
local aliases = ActionCache.getUserAliases(book)
S.check(aliases.Ferryman and aliases.Sister and aliases.Ferryman.add[1] == "the old man", "the names set on both")
local text = Notebook.read(book)
local _t, n = text:gsub("An entry both had", "")
S.check(n == 1 and text:find("An entry of this device", 1, true) and text:find("An entry of the other device", 1, true),
    "the notebook has every entry, each once")

-- 2. The copies
S.check(copies() == conflictName("koassistant_book_settings.lua") or copies() == "", "no copy is left but the settings' own: " .. copies())

-- 3. Once more
local had = files()
line = openAgain()
S.check(line == "" and files()["koassistant_chats.lua"] == had["koassistant_chats.lua"]
    and files()["koassistant_pinned.lua"] == had["koassistant_pinned.lua"], "the next opening finds nothing to do")
S.shot("the_book")
S.plugin:viewCache()
S.shot("saved_results")
S.closeAll()

-- 4. The other device: the same two versions lie there
local here = {}
for _idx, part in ipairs({ "chats", "results", "versions" }) do here[part] = BookSync.records(book, part) end
S.close()
putAll(both)
line = openAgain()
local function same(part)
    local a, b, wrong = here[part], BookSync.records(book, part), {}
    local print = BookSync._parts[part].print
    for id, record in pairs(a) do
        if not b[id] or print(id, b[id]) ~= print(id, record) then wrong[#wrong + 1] = id end
    end
    for id in pairs(b) do
        if not a[id] then wrong[#wrong + 1] = "+" .. id end
    end
    return wrong
end
local wrong = {}
for _idx, part in ipairs({ "chats", "results", "versions" }) do
    for _jdx, id in ipairs(same(part)) do wrong[#wrong + 1] = part .. " " .. id end
end
S.check(line ~= "" and #wrong == 0, "the other device comes to the same: " .. table.concat(wrong, ", "))
S.close()

-- 5. One that is cut off, and a chat that is open
putAll(base)
local name = conflictName("koassistant_chats.lua")
put(dir .. "/" .. name, other["koassistant_chats.lua"]:sub(1, 300))
line = openAgain()
S.check(line == "" and copies() == name and idsOf() == "c1 c2", "a copy that is cut off waits: " .. copies())
put(dir .. "/" .. name, other["koassistant_chats.lua"])
Manager:new():setLastOpenedChat(book, "c1")
S.plugin:onKOAssistantContinueLastOpened()
S.settle()
S.check(ChatHistoryDialog.current_chat_viewer ~= nil, "a chat is open")
S.plugin:_takeCopies(book)
S.check(copies() == name and #chats().c1.messages == 2, "while it is, the copy waits")
S.closeAll()
line = openAgain()
S.check(copies() == "" and idsOf() == "c1 c2 c3" and #chats().c1.messages == 4, "and is taken the next time: " .. line .. " / " .. holds())
S.finish()
