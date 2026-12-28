--[[
What to Sync where something goes wrong or is taken back (B1129; koassistant/storage/
cloud_sync.lua, sync_choice.lua, koassistant/books/group_settings.lua): one device and its
cloud folder (devices_lib.lua, what_syncs_lib.lua).

A1  the first sync, and KOReader ends in the middle of it: nothing it had learned is saved
A2  the next start. The list in the cloud folder names all that went up, so "only chosen books"
    takes it out again. A group is turned on: a book in it that is off by itself stays off; a
    Cancel saves nothing. A folder is chosen and taken back, with books that were never opened.
    Without a connection what waits still waits. Another device writes an older list over this
    one's: what it does not name any more is taken out all the same
]]
local SITTING = os.getenv("KOA_SITTING")

if not SITTING then
    dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/devices_lib.lua"){ steps = { "A1", "A2" } }
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
local H = dofile(S.PLUGIN .. "/tests/scenarios/what_syncs_lib.lua")(S, C)
local CloudSync = require("koassistant.storage.cloud_sync")
local FERRY, ORCHARD, SHELF = "The Ferry", "The Orchard", "Paper Birds"
local LIST = "koassistant_books.lua"

-- What lies in the cloud folder beside the list, and what of it the list does not name
local function there()
    local files, unnamed = 0, {}
    local books = H.list().books or {}
    for _idx, name in ipairs(C.names()) do
        local code, part = name:match("^koassistant_(%w+)_(%a+)%.lua$")
        if code then
            files = files + 1
            if not (books[code] and books[code].parts[part]) then unnamed[#unnamed + 1] = name end
        end
    end
    return files, table.concat(unnamed, " ")
end

local steps = {}

function steps.A1()
    S.open(ORCHARD)
    H.chat("o1", "The orchard is wide.")
    S.open(FERRY)
    H.chat("f1", "Nobody may know of this one.")
    H.chat("g1", "A ferry is a boat.", H.GENERAL)
    H.pickFolder()
    local uploads = 0
    C.fail = function(method, name)
        if method ~= "PUT" or name == LIST then return nil end
        uploads = uploads + 1
        if uploads < 4 then return nil end
        S.note("KOReader ends here, with", uploads - 1, "files in the cloud folder")
        io.stdout:flush()
        os.exit(0)
    end
    S.tap("Sync Now")
    H.ends()
    error("the sync came to its end")
end

function steps.A2()
    S.open(FERRY)
    local files, unnamed = there()
    S.check(files == 3 and unnamed == "", "the list names all that went up before KOReader ended: " .. files .. " files, not named: " .. unnamed)
    S.check(CloudSync.syncLabel() == "Sync Now" and CloudSync.stateWords() == "This device has not been synced yet.",
        "and nobody says that all is synced: " .. CloudSync.syncLabel())
    H.openPage()
    S.tap("Which Books")
    S.tap("Only Chosen Books")
    S.closeAll()
    H.syncNow()
    S.check(#C.names() == 1 and next(H.list().books) == nil, "only chosen books, none chosen: only the list is left in the cloud folder: "
        .. table.concat(C.names(), " "))
    S.check(H.chatsOf(FERRY) == "f1" and H.chatsOf(ORCHARD) == "o1", "the chats are all on the device")
    local older = C.read(LIST)

    -- a book that is off by itself, and its group turned on
    require("koassistant.books.book_settings").showPrivacyConfig({ plugin = S.plugin, ui = S.ui })
    S.tap({ "^Sync between devices" })
    S.tap({ "Off$" })
    S.closeAll()
    H.openPage()
    H.add("Group…")
    S.tap({ "^Mock Series" })
    S.shot("1_group")
    S.check(H.said():find("Sync the books in the group Mock Series?", 1, true) ~= nil
        and H.said():find("Books that are off by their own setting, and stay off: 1.", 1, true) ~= nil, "a group turned on: the question says that one book stays off")
    S.tap("Sync")
    S.check(H.shows("Mock Series = On") and H.shows("Mock Series 2 - The Ferry = Off"), "and it does")
    S.closeAll()
    H.syncNow()
    S.check(H.inCloud("The orchard is wide") ~= nil and H.filesOf(FERRY) == "" and not H.inCloud("Nobody may know"),
        "the group's books are in the cloud, that one is not")
    H.openPage()
    S.tap("Mock Series")
    S.tap({ "Off$" })
    S.check(H.said():find("Stop syncing the books in the group Mock Series?", 1, true) ~= nil, "turned off again: that asks before anything is saved")
    S.tap("Cancel")
    S.check(H.shows("Mock Series = On"), "a Cancel leaves it on")
    S.closeAll()
    H.syncNow()
    S.check(H.inCloud("The orchard is wide") ~= nil, "also for its books")

    -- a folder with books that were never opened here
    H.openPage()
    H.add("Folder…")
    H.choose("Mock Shelf")
    S.check(H.shows("Mock Shelf = On"), "a folder is chosen")
    S.closeAll()
    H.syncNow()
    S.check(H.answer("b:" .. H.codeOf(SHELF)) == true, "its books are chosen on all devices")
    H.openPage()
    S.tap("Mock Shelf")
    S.tap({ "Not set" })
    S.tap("Stop Syncing")
    S.closeAll()
    H.syncNow()
    S.check(H.answer("b:" .. H.codeOf(SHELF)) == "none" and H.filesOf(SHELF) == "", "taken back, they are chosen on none: "
        .. tostring(H.answer("b:" .. H.codeOf(SHELF))))

    -- no connection
    S.open(ORCHARD)
    H.chat("o2", "One more.")
    S.check(CloudSync.syncLabel() == "Sync Now (1)", "a new chat waits: " .. CloudSync.syncLabel())
    C.fail = function() return "timeout" end
    H.syncNow()
    S.check(CloudSync.syncLabel() == "Sync Now (1)" and #CloudSync.others() == 0,
        "a sync that did not reach the cloud changes nothing of that: " .. CloudSync.syncLabel())
    C.fail = nil
    H.syncNow()
    S.check(CloudSync.syncLabel() == "Sync Now ✓", "the next one does it: " .. CloudSync.syncLabel())

    -- a cloud where the last one to write wins (Dropbox, FTP)
    C.write(LIST, older)
    H.openPage()
    S.tap("Mock Series")
    S.tap({ "Off$" })
    S.tap("Stop Syncing")
    S.closeAll()
    H.syncNow()
    S.check(H.filesOf(ORCHARD) == "" and #C.names() == 1, "a list that has lost this device's books: what is turned off leaves the cloud folder all the same: "
        .. table.concat(C.names(), " "))
end

steps[SITTING]()
S.finish()
