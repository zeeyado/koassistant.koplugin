--[[
Sync between devices (B506; koassistant/storage/cloud_sync.lua, book_sync.lua,
sync_join.lua): two devices with the same books in other folders, one cloud
folder. Each SITTING is a KOReader of its own (started by this file once more),
on its device's home, so what one of them holds in memory never reaches the
other. KOReader's own Cloud storage does the talking (cloud_lib.lua).

What a reader does goes through the app: the settings rows, KOReader's list the
folder is picked in, Sync Now, a chat opened and gone on with, a chat deleted,
a book opened and closed with the switch on, a restore, a reset.
]]
local SITTING = os.getenv("KOA_SITTING")

-- ── The driver: the devices' homes, one sitting after the other ─────────────
if not SITTING then
    local RUN, PLUGIN, FILE = os.getenv("KOA_RUN"), os.getenv("KOA_PLUGIN"), arg[0]
    local function sh(command)
        local ok = os.execute(command)
        return ok == true or ok == 0
    end
    local B = RUN .. "/B"
    assert(sh(string.format("mkdir -p %q/home/plugins %q/home/settings %q", B, B, B .. "/Books/On the Kobo")))
    assert(sh(string.format("ln -s %q %q", PLUGIN, B .. "/home/plugins/koassistant.koplugin")))
    -- the same files, in another folder, with nothing of ours beside them
    assert(sh(string.format("cp %q/Books/Mock\\ Series/*.epub %q", RUN, B .. "/Books/On the Kobo/")))
    for _idx, step in ipairs({ "A1", "B1", "A2", "B2", "A3", "B3", "A4", "B4", "A5" }) do
        local home = step:sub(1, 1) == "A" and RUN or B
        print("    -- device " .. step:sub(1, 1) .. ", sitting " .. step)
        io.stdout:flush()
        -- (each builds on the one before it)
        if not sh(string.format("KO_HOME=%q KOA_RUN=%q KOA_CLOUD=%q KOA_SITTING=%s ./luajit %q 2>&1",
                home .. "/home", home, RUN .. "/cloud", step, FILE)) then
            os.exit(1)
        end
    end
    os.exit(0)
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
S.features({ provider = "anthropic", enable_streaming = false, enable_book_text_extraction = true,
    _privacy_ask_migrated = true, enable_emoji_icons = S.EMOJI or false,
    api_keys = { anthropic = "a-key-of-this-device" } })

local ActionCache = require("koassistant.artifacts.action_cache")
local BookStore = require("koassistant.storage.book_store")
local CloudSync = require("koassistant.storage.cloud_sync")
local PinnedManager = require("koassistant.artifacts.pinned_manager")
local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local GENERAL = "__GENERAL_CHATS__"
local FERRY, ORCHARD = "The Ferry", "The Orchard"

-- A chat of the reader's, saved the way a window saves one, under a known id
local function chat(id, question, answer, title, place)
    local path = place or S.ui.document.file
    local h = MessageHistory:new(nil, nil)
    h:addUserMessage(question)
    h:addAssistantMessage(answer, "claude-haiku-5-5")
    h.conversation_id = id
    local got = Manager:new():saveConversation(h, { path = path, ui = S.ui, title = title,
        config = { provider = "anthropic", features = { is_general_context = place == GENERAL or nil } } })
    assert(got == id, "the chat was saved under " .. tostring(got))
end
local function chatsOf(path)
    local ids = {}
    for id in pairs(Manager:new():readStore(path or S.ui.document.file)) do ids[#ids + 1] = id end
    table.sort(ids)
    return table.concat(ids, " ")
end
local function messagesOf(id)
    local c = Manager:new():readStore(S.ui.document.file)[id]
    return c and #c.messages or 0
end
local function titleOf(id)
    local c = Manager:new():readStore(S.ui.document.file)[id]
    return c and c.title
end
local function resultsOf(path)
    local names = {}
    for _idx, a in ipairs(ActionCache.getAvailableArtifactsWithPinned(path or S.ui.document.file, nil, S.ui.document) or {}) do
        names[#names + 1] = a.name or a.key or "?"
    end
    table.sort(names)
    return table.concat(names, " | ")
end
-- A chat opened from the history and gone on with; the answer is ours
local function openChat(id)
    Manager:new():setLastOpenedChat(S.ui.document.file, id)
    S.plugin:onKOAssistantContinueLastOpened()
    S.settle()
    return assert(ChatHistoryDialog.current_chat_viewer, "the chat did not open")
end
local function reply(viewer, question)
    local queryWith = BookToolRunner.queryWith
    BookToolRunner.queryWith = function(_q, messages, config, done, plugin, ui)
        return queryWith(function(_wire, _config, on_done) on_done(true, "And so it went."); return "And so it went." end,
            messages, config, done, plugin, ui)
    end
    viewer.onAskQuestion(viewer, question)
    S.settle(4)
    BookToolRunner.queryWith = queryWith
end
local function goOn(id, question)
    reply(openChat(id), question)
    S.closeAll()
end
-- What the window on top says
local function said() return tostring((S.top() or {}).text or "") end
local function untilSaid(pattern)
    for _i = 1, 400 do
        if said():find(pattern) then return said() end
        S.settle(1)
    end
    error("not said: " .. pattern .. "; on top: " .. said())
end
local ENDS = "Uploaded to|Received from|Deleted |Nothing to sync|Not synced|Sync cancelled"
local function syncEnds()
    for _i = 1, 400 do
        local text = said()
        for part in ENDS:gmatch("[^|]+") do
            if text:find(part) then return text end
        end
        S.settle(1)
    end
    error("the sync did not end; on top: " .. said())
end
-- Sync Now, from the panel's tile's own function; returns what the reader is told
local function syncNow(name)
    C.count()
    S.plugin:syncNow()
    local text = syncEnds()
    if name then S.shot(name) end
    S.closeAll()
    return text
end
-- The folder picked as a reader picks it: our row, KOReader's list, a long press
local function pickFolder(shots)
    if not S.find("Cloud Folder: None") then
        S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
    end
    S.menuTap({ "^Cloud Folder" })
    S.tap("My Cloud")
    if shots then S.shot("2_koreaders_list") end
    local list = assert(S.find("KOAssistant/"), "KOReader's list does not show the folder; on top: " .. said())
    for _idx, item in ipairs(list.item_table) do
        if item.text == "KOAssistant/" then list:onMenuHold(item) end
    end
    S.settle()
    S.tap("Choose")
    if shots then S.shot("3_question") end
    local question = said()
    C.count()
    S.tap("Sync Now")
    local text = syncEnds()
    if shots then S.shot("4_first_sync") end
    return text, question
end
-- Whether a text stands in any file of the cloud folder
local function inCloud(text)
    for _idx, name in ipairs(C.names()) do
        if C.read(name):find(text, 1, true) then return name end
    end
end
local function has(list, word) return (" " .. list .. " "):find(" " .. word .. " ", 1, true) ~= nil end
-- How things stand, as the tile and the row Sync Now say it: "Sync Now ✓"
local function stands(label, what)
    S.check(CloudSync.syncLabel() == label, what .. ": " .. CloudSync.syncLabel() .. " / " .. CloudSync.stateWords():gsub("\n", " / "))
end

local steps = {}

-- Device A has everything so far; the folder is picked, the first sync
function steps.A1()
    S.open(FERRY)
    chat("a1", "Who keeps the lamp?", "The ferryman's sister.", "About the lamp")
    chat("a2", "What is the ferry called?", "It has no name.", "The ferry's name")
    chat("g1", "What is a ferry?", "A boat that goes to and fro.", "Ferries", GENERAL)
    assert(ActionCache.setSummaryCache(S.ui.document.file, "A summary made on device A.", 1,
        { model = "fixture", used_book_text = true }))
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
    S.check(table.concat(S.menuRows(), "|") == "Cloud Folder: None|Sync Now|Sync When a Book Opens or Closes",
        "the settings have the three rows")
    S.check(next(G_reader_settings:readSetting("koassistant_sync_waiting") or {}) == nil, "a device that does not sync counts nothing")
    S.shot("1_settings")
    S.menuTap("Cloud Folder: None")
    S.check(said():find("has no server yet", 1, true) ~= nil, "without an account in KOReader's Cloud storage, that is said")
    S.shot("1_no_account")
    S.closeAll()
    C.account()
    local text, question = pickFolder(true)
    S.check(question:find("My Cloud /KOAssistant", 1, true) and question:find("anyone with access to the folder", 1, true),
        "the question names the folder and says who can read it")
    S.note("told:", (text:gsub("\n+", " / ")))
    S.check(text:find("Uploaded to the cloud folder:\n• Chats: 3\n• Saved results: ", 1, true) ~= nil
        and not text:find("Received from", 1, true), "the first sync sent the three chats and the saved results")
    S.closeAll()
    S.openMenu("KOAssistant")
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
    S.check(S.menuRows()[1] == "Cloud Folder: My Cloud /KOAssistant", "the row names the folder")
    S.check(S.menuRows()[2] == "Sync Now ✓", "and the next one says that everything is synced: " .. S.menuRows()[2])
    S.menuTap({ "^Cloud Folder" })
    local n_books, n_here = tostring(S.top().title):match("Books in the folder: (%d+), on this device: (%d+)")
    S.check(n_books and n_books == n_here, "its window counts the books in the folder and on this device: " .. tostring(n_here))
    S.shot("5_the_folder")
    S.closeAll()
    S.check(#C.names() >= 4 and C.read("koassistant_books.lua"):find("The Ferry", 1, true) ~= nil,
        "the folder holds the books' files and a list of the books")
    S.check(not inCloud(S.RUN) and not inCloud("a-key-of-this-device") and not inCloud("not-a-password"),
        "no path of this device, no API key and no password is in it")
    local device = assert(io.open(S.HOME .. "/settings/koassistant_sync.lua")):read("*a")
    S.check(not device:find("not-a-password", 1, true), "nor is the password in our own file here")
    local again = syncNow()
    local n = C.count()
    S.check(again:find("Nothing to sync", 1, true) and n.GET == 1 and not n.PUT,
        "a sync with nothing new asks the cloud one thing and sends nothing")
end

-- Device B: the same books in another folder, and work of its own
function steps.B1()
    S.open(FERRY)
    local ferry = S.ui.document.file
    S.check(chatsOf() == "" and resultsOf() == "", "the book is new on this device")
    chat("b1", "Where is the orchard?", "Past the landing.", "The orchard")
    assert(ActionCache.set(S.ui.document.file, "recap", "A recap made on device B.", 0.3, { model = "fixture", used_book_text = true }))
    C.account()
    local text = pickFolder()
    S.note("told:", (text:gsub("\n+", " / ")))
    S.shot("from_the_other_device")
    S.closeAll()
    S.check(text:find("Received from your other devices:\n• Chats: 3", 1, true) and text:find("Uploaded to the cloud folder:\n• Chats: 1\n• Saved results: 1", 1, true),
        "what came and what went is counted")
    S.check(chatsOf() == "a1 a2 b1" and chatsOf(GENERAL) == "g1", "the chats of both devices, the general one too")
    S.note("saved results:", resultsOf())
    S.check(resultsOf():find("X-Ray", 1, true) and resultsOf():find("Summary", 1, true) and resultsOf():find("Recap", 1, true),
        "the X-Ray and the summary came, the recap made here stayed")
    S.plugin:viewCache()
    S.shot("saved_results")
    S.closeAll()
    goOn("a1", "And after her?")
    S.check(messagesOf("a1") == 4 and Manager:new():readStore(S.ui.document.file).a1.document_path == S.ui.document.file,
        "a chat of the other device opens and goes on here, under this device's path")
    S.check(Manager:new():deleteChat(S.ui.document.file, "a2") and chatsOf() == "a1 b1", "the reader deletes one of them")
    stands("Sync Now (1)", "a chat gone on with and a chat deleted wait for the next sync")
    text = syncNow()
    S.check(text:find("Deleted in the cloud folder:\n• Chats: 1", 1, true) ~= nil, "and the next sync takes it out of the folder")
    -- the third volume, not known to this device's KOReader until it is opened
    S.open(ORCHARD)
    S.check(resultsOf() == "" and #ActionCache.getXrayLadder(S.ui.document.file) == 0, "the third volume has nothing here yet")
    syncNow()
    local rungs = ActionCache.getXrayLadder(S.ui.document.file)
    S.check(#rungs > 0 and ActionCache.getXrayCache(S.ui.document.file) ~= nil, "it has its X-Ray and the versions built ahead now")
    local names = 0
    for _name in pairs(ActionCache.getUserAliases(S.ui.document.file)) do names = names + 1 end
    S.check(names > 0, "and the names the reader set on the other device")
    local foreign = 0
    for _idx, file in ipairs({ ActionCache.getPath(S.ui.document.file), ActionCache.getXrayLadderPath(S.ui.document.file),
            ActionCache.getUserAliasesPath(S.ui.document.file) }) do
        if assert(io.open(file)):read("*a"):find(S.RUN:gsub("/B$", "") .. "/Books", 1, true) then foreign = foreign + 1 end
    end
    S.check(foreign == 0, "no path of the other device came along")
    local text = ActionCache.getXrayCache(S.ui.document.file).result
    S.check(text:find((S.ui.document.file:gsub("%.epub$", ".sdr")), 1, true) == nil
        and text:find((ferry:gsub("%.epub$", "")), 1, true) ~= nil,
        "its links to a volume this device knows name this device's file")
end

-- Device A went on with the same chat before it synced, and pinned something
function steps.A2()
    S.open(FERRY)
    goOn("a1", "What of the lamp?")
    assert(PinnedManager.addPin(S.ui.document.file, { id = "pin_a", name = "A pin", result = "Kept on A.",
        timestamp = os.time(), context_type = "book" }))
    stands("Sync Now (1)", "what was done to one book counts once")
    local text = syncNow("both_went_on")
    stands("Sync Now ✓", "synced, what came from the other device too")
    S.note("told:", (text:gsub("\n+", " / ")))
    S.check(text:find("Deleted on this device (deleted on another one before):\n• Chats: 1", 1, true) and not has(chatsOf(), "a2"),
        "the chat deleted on the other device is gone here too")
    local other
    for id in chatsOf():gmatch("%S+") do
        if id:match("^a1%-") then other = id end
    end
    S.check(other and messagesOf("a1") == 4 and messagesOf(other) == 4, "the chat that went on in both places is two chats now, each whole")
    S.check(other and (tostring(titleOf(other)) .. tostring(titleOf("a1"))):find("other version", 1, true) ~= nil, "and one of them says so")
    S.check(has(chatsOf(), "b1") and resultsOf():find("Recap", 1, true) ~= nil, "the other device's own chat and recap came")
    S.plugin:onKOAssistantChatHistory()
    S.settle()
    S.shot("chat_history")
    S.closeAll()
end

-- Device B takes that over; then the chat b1 goes on here
function steps.B2()
    S.open(FERRY)
    syncNow()
    local _ids, n = chatsOf():gsub("%S+", "")
    S.check(n == 3 and has(chatsOf(), "a1") and has(chatsOf(), "b1"), "both devices have the same three chats: " .. chatsOf())
    local pins = PinnedManager.getPinnedForDocument(S.ui.document.file)
    S.check(#pins == 1 and pins[1].name == "A pin" and pins[1].result == "Kept on A.", "and the pinned answer")
    S.check(syncNow():find("Nothing to sync", 1, true) ~= nil, "the next sync finds nothing to do")
    goOn("b1", "How far past it?")
    syncNow()
end

-- Device A: that chat is open in a window while a sync runs. And another device
-- writes in the middle of a sync
function steps.A3()
    S.open(FERRY)
    local viewer = openChat("b1")
    S.plugin:syncNow()
    syncEnds()
    S.UIManager:close(S.top())
    S.check(messagesOf("b1") == 2, "a chat that is open in a window is left alone by a sync")
    stands("Sync Now (1)", "and its book is not synced yet")
    reply(viewer, "Is it in bloom?")
    S.closeAll()
    S.check(messagesOf("b1") == 4, "and goes on")
    syncNow()
    local versions = 0
    for id in chatsOf():gmatch("%S+") do
        if id == "b1" or id:match("^b1%-") then versions = versions + 1 end
    end
    S.check(versions == 2, "what the other device had added to it is not lost: both versions are there")
    -- the race
    local code = require("util").partialMD5(S.ui.document.file)
    local file = "koassistant_" .. code .. "_chats.lua"
    C.meanwhile = function()
        local SyncJoin = require("koassistant.storage.sync_join")
        local data = assert(SyncJoin.decode(C.read(file)))
        data.records.c1 = { id = "c1", title = "From a third device", timestamp = os.time(),
            messages = { { role = "user", content = "Q" }, { role = "assistant", content = "A" } } }
        data.mark = SyncJoin.newMark()
        table.insert(data.seen, 1, data.mark)
        C.write(file, SyncJoin.encode(data))
    end
    chat("a4", "Is it autumn?", "Late autumn.", "The season")
    local text = syncNow()
    S.check(table.concat(C.requests, "|"):find("PUT " .. file .. " 412", 1, true) ~= nil and text:find("Received from", 1, true) ~= nil,
        "the server refused a file another device had written meanwhile, and it was joined once more")
    S.check(has(chatsOf(), "c1") and has(chatsOf(), "a4") and C.read(file):find("Late autumn", 1, true) and C.read(file):find("third device", 1, true),
        "neither write is lost, here or in the folder")
end

-- Device B: the book's own folder is gone (the book was deleted and put back)
function steps.B3()
    S.open(FERRY)
    syncNow()
    local all, results = chatsOf(), resultsOf()
    local book = S.ui.document.file
    S.close()
    os.rename((book:gsub("%.epub$", ".sdr")), S.RUN .. "/lost.sdr")
    S.open(FERRY)
    S.check(chatsOf() == "" and resultsOf() == "", "the book has nothing left on this device")
    local text = syncNow()
    S.check(chatsOf() == all and resultsOf() == results and not text:find("Deleted", 1, true), "everything comes back, and nothing is deleted in the folder")
    -- the switch: a book that opens and closes
    S.features({ cloud_sync_auto = true })
    S.plugin:_reloadSettingsFromDisk()
    -- one that comes while another runs is done when that one ends, once
    C.count()
    S.plugin:syncNow()
    S.plugin:_syncBookByItself(book)
    S.plugin:_syncBookByItself(book)
    syncEnds()
    S.closeAll()
    S.settle(12)
    S.check(C.count().GET == 2, "a sync that comes while one runs waits for its end")
    chat("b5", "Who waits?", "Nobody.", "Waiting")
    chat("g2", "What is a landing?", "Where a ferry stops.", "Landings", GENERAL)
    stands("Sync Now (2)", "a book's chat and a general one")
    C.count()
    -- KOReader's own way out of a book: the file browser takes its place
    S.ui:onHome()
    S.settle(12)
    local n = C.count()
    S.check((n.PUT or 0) >= 1 and inCloud("Nobody.") and inCloud("Where a ferry stops."),
        "with the switch on, a book that closes sends what is new, a general chat too")
    stands("Sync Now ✓", "synced by itself")
end

-- Device A: the switch, a restore of an old backup, the reset
function steps.A4()
    S.features({ cloud_sync_auto = true })
    S.open(FERRY)
    S.settle(12)
    S.check(has(chatsOf(), "b5") and has(chatsOf(GENERAL), "g2"), "with the switch on, a book that opens fetches what is new")
    S.closeAll()
    -- without a connection it does not even ask
    C.offline = true
    C.count()
    S.open(FERRY)
    S.settle(12)
    S.check(next(C.count()) == nil and S.top() == S.ui, "without a connection it does nothing and says nothing")
    C.offline = false
    -- a backup, more work, the backup restored: what it does not hold is not taken for deleted
    local backup = require("koassistant.storage.backup_manager"):new():createBackup({
        kinds = { settings = true, actions = true, content = true, chats = true } })
    assert(backup.success, backup.error)
    chat("a6", "After the backup?", "Yes.", "Made after the backup")
    syncNow()
    S.allowForks()
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Restore from Backup" })
    S.tap(S.texts()[1])
    S.tap("Restore")
    S.tap("Restore")
    S.waitFor(function() return S.top().title == "Backup restored" end, 60)
    S.check(said():find("Sync between devices is still on", 1, true) ~= nil, "the restore says what the next sync does")
    S.shot("restored")
    S.closeAll()
    S.check(not has(chatsOf(), "a6"), "the restored device does not have the newer chat")
    stands("Sync Now", "after a restore nothing is known until the next sync")
    local text = syncNow()
    S.check(has(chatsOf(), "a6") and not text:find("Deleted", 1, true), "the next sync brings it back and deletes nothing: " .. (text:gsub("\n+", " / ")))
    local before = chatsOf()
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Reset Settings..." })
    S.menuTap("Clear all chat history")
    S.check(said():find("turned off on this device first", 1, true) ~= nil, "clearing all chats says that the sync ends here")
    S.shot("clear_all")
    S.tap("OK")
    S.closeAll()
    S.check(chatsOf() == "" and CloudSync.folder() == nil and inCloud("Late autumn."), "the chats are gone here, the sync is off, the folder has them all")
    -- the folder is still there, for backups: Sync Now asks what it asked at the first one
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
    S.check(S.menuRows()[1] == "Cloud Folder: My Cloud /KOAssistant (backups only)", "the folder stays, for the backups alone")
    S.menuTap("Sync Now")
    S.check(said():find("Sync this device using this folder?\n\nMy Cloud /KOAssistant", 1, true) ~= nil, "Sync Now asks before the sync is on again")
    C.count()
    S.tap("Sync Now")
    syncEnds()
    S.closeAll()
    S.check(CloudSync.folder() ~= nil and chatsOf() == before, "and the first sync brings them back")
end

function steps.B4()
    S.open(FERRY)
    local text = syncNow()
    S.check(has(chatsOf(), "a6") and has(chatsOf(), "a1") and not text:find("Deleted", 1, true), "the other device kept its chats through all that")
end

-- Device A: what can go wrong, in words
function steps.A5()
    S.open(FERRY)
    local before = chatsOf()
    local function failing(way, words)
        C.fail = way
        S.plugin:syncNow()
        local text = untilSaid(words)
        C.fail = nil
        S.note("told:", (text:gsub("\n+", " / ")))
        S.closeAll()
        S.check(chatsOf() == before, "nothing is lost when: " .. words)
    end
    chat("a7", "And now?", "Now.", "Now")
    before = chatsOf()
    failing(function() return 401 end, "Login to the cloud server failed")
    stands("Sync Now ⚠", "what needs the reader stays said")
    failing(function() return "timeout" end, "could not be reached")
    stands("Sync Now ⚠", "a lost connection is no news about it")
    failing(function(method) return method == "PUT" and 507 or nil end, "no free space left")
    failing(function(method) return method == "PUT" and 409 or nil end, "cannot be written to")
    C.count()
    failing(function() return 429 end, "refuses further requests")
    S.check(C.count().GET == 1, "a cloud that wants a pause is not asked for the next book")
    failing(function(method, name) return method == "PUT" and name:find("_chats") and "timeout" or nil end, "was interrupted")
    stands("Sync Now (1)", "the sign-in is right again, one book is not synced")
    S.check(syncNow():find("Uploaded to the cloud folder:\n• Chats: 1", 1, true) ~= nil, "and the next sync sends what had not arrived")
    stands("Sync Now ✓", "and all is well")
    -- a chats file that cannot be read is no empty one
    local file = BookStore.pathFor(S.ui.document.file, BookStore.CHATS_FILE)
    local whole = assert(io.open(file)):read("*a")
    local f = assert(io.open(file, "w"))
    f:write(whole:sub(1, math.floor(#whole / 2)))
    f:close()
    local text = syncNow("cannot_be_read")
    S.note("told:", (text:gsub("\n+", " / ")))
    S.check(text:find("cannot be read", 1, true) and inCloud("Late autumn."), "a damaged chats file is not taken for an empty one")
    f = assert(io.open(file, "w"))
    f:write(whole)
    f:close()
    local account = S.ui.cloudstorage.servers
    local kept = table.remove(account, 1)
    S.plugin:syncNow()
    S.settle()
    S.check(said():find("no longer in KOReader's Cloud storage", 1, true) ~= nil, "an account that is gone is said")
    S.closeAll()
    table.insert(account, kept)
    S.ui.cloudstorage.providers, S.ui.cloudstorage.onShowCloudStorageList = false, false
    S.plugin:syncNow()
    S.settle()
    S.check(said():find("KOReader 2026.07", 1, true) ~= nil, "a KOReader without Cloud storage is told what it takes")
    S.shot("no_cloud_storage")
    S.closeAll()
    S.features({ cloud_sync_auto = true })
    S.plugin:_reloadSettingsFromDisk()
    S.plugin:quickResetSettings()
    S.settle()
    S.closeAll()
    S.check(CloudSync.folder() ~= nil and S.plugin.settings:readSetting("features").cloud_sync_auto ~= true,
        "a reset of the settings keeps the folder and turns the switch off")
    S.plugin:quickResetFreshStart()
    S.settle()
    S.check(CloudSync.anyFolder() == nil and has(chatsOf(), "a7") and said():find("Sync between devices is turned off until", 1, true) ~= nil,
        "a fresh start ends the sync here, says so, and keeps the chats")
end

steps[SITTING]()
S.finish()
