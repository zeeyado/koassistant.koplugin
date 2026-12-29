--[[
The sync between devices beside the app, and by itself (B1165; koassistant/storage/
cloud_sync.lua, auto_sync.lua, koassistant/ui/waiting.lua): two devices and one cloud folder
(devices_lib.lua, what_syncs_lib.lua). Each request is made in a real child process, as on
every device but a Mac (there the app makes them: s75). KOReader's own events say when.

A1  the first sync with a server that takes its time: the app goes on meanwhile. Cancel, in the
    middle of an upload and of a download. The switch in the settings: a chat that was saved
    goes by itself; Sync Now meanwhile; at once before the sleep, and before Wi-Fi goes
B1  the first sync here
A2  a chat goes on, and the book is closed: that is sent
B2  without a connection nothing is asked; once there is one, one line says what came. A
    device that says only that it woke up; a book that closes
A3  a recap is made here
B3  the other device makes one that reaches further
A4  a sync comes while this device's recap is being written: it is left alone until it is saved,
    and both are kept. The reader clears all chats while others are on their way here: the sync,
    which is turned off by that, touches nothing any more
B4  the other device has its chats still
]]
local SITTING = os.getenv("KOA_SITTING")

if not SITTING then
    dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/devices_lib.lua"){
        steps = { "A1", "B1", "A2", "B2", "A3", "B3", "A4", "B4" } }
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
S.allowForks()
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
local H = dofile(S.PLUGIN .. "/tests/scenarios/what_syncs_lib.lua")(S, C)
C.log = S.RUN .. "/asked_" .. SITTING .. ".txt"
local lfs = require("libs/libkoreader-lfs")
local ffiutil = require("ffi/util")
local time = require("ui/time")
local Event = require("ui/event")
local CloudSync = require("koassistant.storage.cloud_sync")
local SyncJoin = require("koassistant.storage.sync_join")
local ActionCache = require("koassistant.artifacts.action_cache")
CloudSync.in_child = true
local FERRY = "The Ferry"
local OURS = S.HOME .. "/koassistant_sync"

local function event(name) S.UIManager:broadcastEvent(Event:new(name)) end
local function secondsOf(run)
    local before = time.now()
    run()
    return time.to_s(time.now() - before)
end
-- KOReader's loop until cond() holds; how long the longest of its turns took, in seconds
local function turns(what, cond, seconds)
    local longest, ends = 0, time.now() + time.s(seconds or 60)
    while not cond() do
        assert(time.now() < ends, "waited in vain: " .. what .. "; on top: " .. H.said())
        longest = math.max(longest, secondsOf(function() S.settle(1) end))
        ffiutil.usleep(20000)
    end
    return longest
end
local function isIdle() return not CloudSync.isRunning() end
local function isTold() return isIdle() and S.top() ~= S.ui end
local function chatsFile() return "koassistant_" .. H.codeOf(FERRY) .. "_chats.lua" end
-- What is slow at the server: the chats of the open book, one way
local function slow(way, seconds)
    local file = chatsFile()
    C.slow = way and function(method, name) return method == way and name == file and seconds or nil end or nil
end
-- The chats of the open book in the cloud: "half" while they are on their way
local function chatsThere()
    local data = SyncJoin.decode(C.read(chatsFile()) or "")
    if not data then return "half" end
    local ids = {}
    for id in pairs(data.records) do ids[#ids + 1] = id end
    table.sort(ids)
    return table.concat(ids, " ")
end
-- Whether the list names the book's chats as they are there now
local function isListed()
    local entry = H.list().books[H.codeOf(FERRY)]
    return entry ~= nil and entry.parts.chats == SyncJoin.decode(C.read(chatsFile())).mark
end
local function told() return (H.said():gsub("\n+", " / ")) end
-- One more chat of the open book in the cloud, from a device that is not here
local function fromAnother(id)
    local data = SyncJoin.decode(C.read(chatsFile()))
    data.records[id] = { id = id, title = "From a third device", timestamp = os.time(),
        messages = { { role = "user", content = "Q" }, { role = "assistant", content = "A" } } }
    data.mark = SyncJoin.newMark()
    table.insert(data.seen, 1, data.mark)
    C.write(chatsFile(), SyncJoin.encode(data))
    local list = H.list()
    list.books[H.codeOf(FERRY)].parts.chats = data.mark
    C.write("koassistant_books.lua", SyncJoin.encode(list))
end
local function recap()
    local entry = ActionCache.get(S.book(FERRY), "recap")
    return entry and entry.result or "none"
end
local function saveRecap(text, progress)
    assert(ActionCache.set(S.book(FERRY), "recap", text, progress, { model = "claude-haiku-5-5", used_book_text = true }))
end

local steps = {}

function steps.A1()
    -- (KOReader was ended once in the middle of a transfer)
    lfs.mkdir(OURS)
    lfs.mkdir(OURS .. "/3")
    local left = assert(io.open(OURS .. "/3/" .. chatsFile(), "w"))
    left:write("the chats of a book")
    left:close()
    S.open(FERRY)
    H.chat("a1", "The lamp is kept by the ferryman's sister.")
    H.pickFolder()
    slow("PUT", 3)
    -- (what the message says moves in a widget of its own)
    local Waiting = require("koassistant.ui.waiting")
    local message, moving = Waiting.message, nil
    Waiting.message = function(opts)
        local widget = message(opts)
        moving = Waiting.findTextWidget(widget, widget.text)
        return widget
    end
    S.tap("Sync Now")
    Waiting.message = message
    local lines, n = {}, 0
    local longest = turns("the first sync", function()
        if not lines[moving.text] then lines[moving.text], n = true, n + 1 end
        return isTold()
    end)
    S.note("told:", told())
    S.check(longest < 1.5 and chatsThere() == "a1", string.format(
        "an upload stood still for 3 s, and the app went on: its longest standstill was %.2f s", longest))
    S.check(n > 3, "the message moved meanwhile: " .. n .. " different ones")
    S.check(told():find("Uploaded to the cloud folder: / • Chats: 1", 1, true) ~= nil, "the reader is told what went")
    S.check(lfs.attributes(OURS) == nil, "no file on its way is left on the device, the old one is gone too")
    S.closeAll()

    -- Cancel
    H.chat("a2", "The ferry has no name.")
    H.chat("g1", "A ferry is a boat.", H.GENERAL)
    slow("PUT", 3)
    S.plugin:syncNow()
    turns("half of the upload", function() return chatsThere() == "half" end)
    S.shot("1_cancel")
    S.top():onTapClose()
    turns("the end", isTold)
    S.check(told():find("Sync cancelled.", 1, true) ~= nil and chatsThere() == "a1 a2" and isListed() and not H.inCloud("A ferry is"),
        "Cancel in the middle of an upload: that file arrives whole and the list has it, the next one does not go: " .. told())
    S.closeAll()
    fromAnother("c1")
    slow("GET", 20)
    C.asked()
    S.plugin:syncNow()
    turns("the download", function() return #C.asked() > 0 end)
    turns("a moment more", function() return CloudSync.isRunning() end)
    for _i = 1, 10 do S.settle(1) ffiutil.usleep(50000) end
    local took = secondsOf(function()
        S.top():onTapClose()
        turns("the end", isTold)
    end)
    S.check(took < 5 and H.chatsOf(FERRY) == "a1 a2", string.format("in the middle of a download of 20 s: that ends in %.1f s", took))
    S.closeAll()
    slow(nil)
    S.plugin:syncNow()
    turns("the next sync", isTold)
    S.check(H.chatsOf(FERRY) == "a1 a2 c1" and H.inCloud("A ferry is") ~= nil, "and the next sync brings it, and sends the rest: " .. told())
    S.closeAll()

    -- The switch
    H.chat("a3", "Nobody sends this one.")
    S.settle(6)
    S.check(isIdle() and chatsThere() == "a1 a2 c1", "nothing goes by itself as shipped")
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
    S.menuTap("Automatic Sync")
    S.shot("2_switch")
    S.closeAll()
    C.asked()
    H.chat("a4", "The landing is past the reeds.")
    local shown = false
    longest = turns("a chat that goes by itself", function()
        shown = shown or S.top() ~= S.ui
        return isIdle() and chatsThere() == "a1 a2 a3 a4 c1"
    end)
    S.check(isListed() and not shown, string.format("turned on, a chat that was saved goes by itself, without a word; longest standstill %.2f s", longest))
    S.note("the cloud was asked:", table.concat(C.asked(), ", "))

    -- Sync Now while one is under way that nobody asked for
    slow("PUT", 2)
    H.chat("a5", "The reeds are cut in autumn.")
    turns("half of the upload", function() return chatsThere() == "half" end)
    S.check(S.top() == S.ui, "nothing on the screen meanwhile")
    S.plugin:syncNow()
    S.check(H.said():find("tap to cancel", 1, true) ~= nil, "Sync Now: its message comes at once")
    turns("the end", isTold)
    S.check(chatsThere():find("a5", 1, true) ~= nil and isListed(), "and its end once the other one's upload is through: " .. told())
    S.closeAll()

    -- The sleep, and Wi-Fi that goes
    slow(nil)
    H.chat("a6", "The lamp is out.")
    event("Suspend")
    S.check(CloudSync.isRunning(), "the device goes to sleep: what was saved is on its way at once")
    turns("its end", isIdle)
    S.check(chatsThere():find("a6", 1, true) ~= nil, "and arrives")
    slow("PUT", 1)
    H.chat("a7", "The lamp is lit.")
    took = secondsOf(function() event("NetworkDisconnecting") end)
    S.check(isIdle() and chatsThere():find("a7", 1, true) ~= nil and isListed(), string.format(
        "Wi-Fi is about to go: KOReader waits until it is through, %.1f s", took))
    slow("PUT", 8)
    H.chat("a8", "The lamp is out again.")
    took = secondsOf(function() event("NetworkDisconnecting") end)
    S.check(took > 4 and took < 7.5 and CloudSync.isRunning(), string.format("with a server that takes longer, %.1f s and no more", took))
    turns("its end", isIdle)
    S.check(lfs.attributes(OURS) == nil, "nothing is left on the device")
end

function steps.B1()
    S.open(FERRY)
    H.pickFolder()
    S.tap("Sync Now")
    turns("the first sync", isTold)
    S.check(H.chatsOf(FERRY) == "a1 a2 a3 a4 a5 a6 a7 a8 c1", "the other device's chats came: " .. told())
    S.closeAll()
end

function steps.A2()
    S.open(FERRY)
    turns("the sync at the start", function() return #C.asked() > 0 end)
    turns("its end", isIdle)
    H.chat("a9", "The orchard is wide.")
    S.ui:onHome()
    turns("a book that closes", function() return isIdle() and chatsThere():find("a9", 1, true) ~= nil end)
    S.check(isListed(), "a book that is closed sends what was saved")
end

function steps.B2()
    S.features({ cloud_sync_auto = true })
    C.offline = true
    S.open(FERRY)
    S.settle(12)
    S.check(#C.asked() == 0 and S.top() == S.ui, "without a connection nothing is asked and nothing is said")
    C.offline = false
    event("NetworkConnected")
    local longest = turns("what is new", isTold)
    S.shot("came")
    S.check(told() == "Received from your other devices: Chats: 1" and H.chatsOf(FERRY):find("a9", 1, true) ~= nil,
        string.format("once there is one, what is new comes, and one line says so: %s (longest standstill %.2f s)", told(), longest))
    S.settle()
    S.check(S.top() == S.ui, "it goes by itself")
    S.note("the cloud was asked:", table.concat(C.asked(), ", "))

    -- a device that says that it woke up, and nothing once it is connected
    C.offline = true
    H.chat("b1", "The reeds are high.")
    event("Suspend")
    S.settle(4)
    S.check(#C.asked() == 0, "asleep without a connection: nothing is asked")
    event("Resume")
    S.settle(1)
    C.offline = false
    turns("what was saved", function() return isIdle() and chatsThere():find("b1", 1, true) ~= nil end)
    S.check(isListed(), "awake again: what was saved goes, some seconds after the connection is there")
    S.settle(4)
    C.asked()
    event("Resume")
    S.settle(4)
    S.check(#C.asked() == 0, "a minute after a sync nothing new is asked for")

    -- the device's own way out of a book
    H.chat("b2", "The orchard is in bloom.")
    S.ui:onHome()
    turns("a book that closes", function() return isIdle() and chatsThere():find("b2", 1, true) ~= nil end)
    S.check(lfs.attributes(OURS) == nil, "and nothing is left on the device")
end

function steps.A3()
    S.open(FERRY)
    turns("the sync at the start", function() return #C.asked() > 0 end)
    turns("its end", isIdle)
    saveRecap("UNTIL THE LANDING", 0.1)
    turns("the recap goes by itself", function() return isIdle() and H.inCloud("UNTIL THE LANDING") ~= nil end)
end

function steps.B3()
    S.open(FERRY)
    turns("what came", function() return isIdle() and recap() == "UNTIL THE LANDING" end)
    saveRecap("UNTIL THE LAST FERRY", 0.9)
    H.chat("b3", "The last ferry has gone.")
    turns("both go", function() return isIdle() and H.inCloud("UNTIL THE LAST FERRY") ~= nil
        and chatsThere():find("b3", 1, true) ~= nil end)
end

function steps.A4()
    C.offline = true
    S.open(FERRY)
    S.settle(12)
    S.ui:handleEvent(Event:new("GotoPage", math.floor(S.ui.document:getPageCount() * 0.6)))
    S.settle()
    S.closeAll()
    -- (the last step before the network: the answer is given when the test says so)
    local answer
    require("koassistant.tools.book_tool_runner").queryWith = function(_query, _messages, _config, done) answer = done end
    local NetworkMgr = require("ui/network/manager")
    for _idx, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do NetworkMgr[name] = function(_self, run) run() end end
    S.plugin:executeBookLevelAction("recap")
    S.settle()
    S.tap({ "^Update" })
    S.settle()
    if not answer then
        S.tap("Allow once")
        S.settle()
    end
    S.check(answer ~= nil, "Update Recap: its request is on its way")
    -- KOReader made the connection for it, and the sync comes with that
    C.offline = false
    event("NetworkConnected")
    turns("the sync", function() return isIdle() and H.chatsOf(FERRY):find("b3", 1, true) ~= nil end)
    S.check(recap() == "UNTIL THE LANDING", "meanwhile a sync comes: it brings the chats, and leaves the recap alone that is being written: " .. recap())
    answer(true, "UNTIL THE ORCHARD")
    S.settle()
    S.check(recap() == "UNTIL THE ORCHARD", "the answer is there, and saved")
    S.closeAll()
    turns("the next sync", function() return isIdle() and recap() == "UNTIL THE LAST FERRY" end)
    local pins = require("koassistant.artifacts.pinned_manager").getPinnedForDocument(S.book(FERRY))
    S.check(#pins == 1 and pins[1].result == "UNTIL THE ORCHARD" and pins[1].name == "Recap (other version)",
        "then the one that reaches further shows, and this device's is kept as a pinned answer")

    -- Clear all chat history turns the sync off first. The file arrives while they are deleted (the
    -- child process holds its answer back until then)
    fromAnother("c2")
    local before, file, asked, deleting = chatsThere(), chatsFile(), S.RUN .. "/asked_for_chats", S.RUN .. "/deleting"
    C.slow = function(method, name)
        if method ~= "GET" or name ~= file then return nil end
        assert(io.open(asked, "w")):close()
        for _i = 1, 2000 do
            if lfs.attributes(deleting) then break end
            ffiutil.usleep(10000)
        end
        return 0.01
    end
    S.plugin:syncNow()
    turns("the chats are on their way here", function() return lfs.attributes(asked) ~= nil end)
    local Manager = require("koassistant.chat.chat_history_manager")
    local deleteAll = Manager.deleteAllChats
    Manager.deleteAllChats = function(...)
        assert(io.open(deleting, "w")):close()
        local out = { deleteAll(...) }
        ffiutil.usleep(500000)
        return unpack(out)
    end
    S.plugin:clearAllChatHistory()
    Manager.deleteAllChats = deleteAll
    turns("the end of the sync", isIdle)
    S.check(H.chatsOf(FERRY) == "" and CloudSync.folder() == nil, "all chats are cleared on this device, and its sync is off")
    S.check(chatsThere() == before, "in the cloud folder every one of them is there still: " .. chatsThere())
end

function steps.B4()
    S.open(FERRY)
    turns("the sync at the start", function() return #C.asked() > 0 end)
    turns("its end", isIdle)
    S.check(H.chatsOf(FERRY):find("a1 a2", 1, true) ~= nil and H.chatsOf(FERRY):find("c2", 1, true) ~= nil,
        "the other device has all of its chats: " .. H.chatsOf(FERRY))
    local pins = require("koassistant.artifacts.pinned_manager").getPinnedForDocument(S.book(FERRY))
    S.check(recap() == "UNTIL THE LAST FERRY" and #pins == 1, "and both recaps")
end

steps[SITTING]()
S.finish()
