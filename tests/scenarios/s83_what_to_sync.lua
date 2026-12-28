--[[
What to Sync (B1129; koassistant/storage/sync_choice.lua, koassistant/ui/sync_page.lua): two
devices with the same books in other folders and one cloud folder (devices_lib.lua,
cloud_lib.lua). What a reader does goes through the app's own windows, and what is in the
cloud folder is read from its files.

A1  a book is left out before the first upload: from the question that comes with the folder.
    Nothing of it goes there, its title neither
B1  the other device hears of it at its first sync, and shows it. The book's own privacy
    screen turns it on again. A book this device alone has
A2  the book's chats come and go. The other device's book is taken out of the cloud from
    here. X-Rays and saved results off, for all books
B2  each device keeps what it has. Only chosen books from here on: a folder, with books in it
    that were never opened on this device
A3  the first device has the same choice, and clears the cloud of what it alone had put there.
    A group; all books again
B3  an answer that is not there any more (a folder renamed on a computer) turns nothing on.
    A fresh start
]]
local SITTING = os.getenv("KOA_SITTING")

if not SITTING then
    dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/devices_lib.lua"){
        apart = true, steps = { "A1", "B1", "A2", "B2", "A3", "B3" } }
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
local H = dofile(S.PLUGIN .. "/tests/scenarios/what_syncs_lib.lua")(S, C)
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local CloudSync = require("koassistant.storage.cloud_sync")
local SyncChoice = require("koassistant.storage.sync_choice")
local GENERAL = H.GENERAL
local FERRY, ORCHARD, LANTERN, SHELF = "The Ferry", "The Orchard", "The Lantern", "Paper Birds"
local chat, chatsOf, said, ends, syncNow = H.chat, H.chatsOf, H.said, H.ends, H.syncNow
local inCloud, codeOf, filesOf, list, answer = H.inCloud, H.codeOf, H.filesOf, H.list, H.answer
local rows, shows, openPage, closePage, choose, pickFolder = H.rows, H.shows, H.openPage, H.closePage, H.choose, H.pickFolder

local steps = {}

function steps.A1()
    S.open(ORCHARD)
    chat("o1", "The orchard is wide.")
    S.open(LANTERN)
    chat("l1", "The lantern is lit.")
    S.open(SHELF)
    chat("s1", "Birds of paper.")
    S.open(FERRY)
    chat("f1", "Nobody may know of this one.")
    chat("g1", "A ferry is a boat.", GENERAL)
    pickFolder()
    S.shot("1_question")
    S.check(S.find("What to Sync…") ~= nil and said():find("except for what is off under What to Sync", 1, true) ~= nil,
        "the question before the first upload has the way to what is synced")
    S.tap("What to Sync…")
    S.check(shows("Chats = On") and shows("Saved Results = On") and shows("Which Books = All") and shows("General Chats = On"),
        "as shipped everything is on")
    S.shot("2_page")
    S.tap("How This Works…")
    S.shot("3_how")
    S.UIManager:close(S.top())
    S.tap("Turn Off for a Book, Group or Folder…")
    S.shot("4_which")
    S.tap("Cancel")
    H.pickBook(FERRY)
    S.check(shows("Mock Series 2 - The Ferry = Off"), "a book picked there is off, without a question: nothing is synced yet")
    S.shot("5_left_out")
    closePage()
    S.check(said():find("Sync this device using this folder?", 1, true) ~= nil and #C.names() == 0, "then the question is there again")
    S.tap("Sync Now")
    local text = ends()
    S.check(text:find("Uploaded to the cloud folder:\n• Chats: 4", 1, true) ~= nil, "the other books' chats went, and the general one")
    S.check(filesOf(FERRY) == "" and not inCloud("Nobody may know") and not C.read("koassistant_books.lua"):find("The Ferry", 1, true),
        "nothing of the book is in the cloud folder, and its list of books does not name it")
    -- (names carried into a later volume's X-Ray say where they come from: the page's help says so)
    S.note("a later volume's X-Ray that names it:", inCloud("The Ferry"))
    S.check(answer("b:" .. codeOf(FERRY)) == false, "its other devices can read there that it is off")
    S.check(CloudSync.syncLabel() == "Sync Now ✓", "and everything counts as synced: " .. CloudSync.syncLabel())
    chat("f2", "Nor of this.")
    S.check(CloudSync.syncLabel() == "Sync Now ✓", "a new chat in it waits for nothing")
end

function steps.B1()
    -- (a book the other device does not have)
    S.makeEpub(S.BOOKS .. "/Own", "Only Here", "Only Here", { "<p>A book of this device alone.</p>" })
    S.open("Only Here")
    chat("h1", "This one is on B.")
    S.open(FERRY)
    chat("b1", "Written on B.")
    assert(ActionCache.set(S.ui.document.file, "recap", "A recap made on B.", 0.3, { model = "fixture", used_book_text = true }))
    pickFolder()
    S.tap("Sync Now")
    local text = ends()
    S.check(text:find("What to Sync was changed on another device", 1, true) ~= nil and not inCloud("Written on B"),
        "the first sync here already leaves the book out, and says that there is a choice")
    openPage()
    S.check(shows("Mock Series 2 - The Ferry = Off"), "the choice made on the other device is shown here")
    S.shot("1_page")
    S.closeAll()
    -- the book's own settings
    BookSettings.showPrivacyConfig({ plugin = S.plugin, ui = S.ui })
    S.check(S.find("Sync between devices: Off") ~= nil, "and in the book's Privacy & Data")
    S.shot("2_privacy")
    S.tap("Sync between devices: Off")
    S.shot("3_picker")
    S.tap({ "On$" })
    S.closeAll()
    S.check(CloudSync.syncLabel() == "Sync Now (1)", "a change waits for the next sync: " .. CloudSync.syncLabel() .. " / " .. CloudSync.stateWords():gsub("\n", " / "))
    text = syncNow()
    S.check(text:find("Uploaded to the cloud folder:\n• Chats: 1\n• Saved results: 1", 1, true) ~= nil and inCloud("Written on B") ~= nil
        and inCloud("A recap made on B") ~= nil, "turned on again, its chat and its recap go")
    S.check(inCloud("This one is on B") ~= nil and list().books[codeOf("Only Here")].title == "Only Here", "the book this device alone has is there too")
end

function steps.A2()
    S.open(FERRY)
    local text = syncNow()
    S.check(chatsOf(FERRY) == "b1 f1 f2" and inCloud("Nobody may know") ~= nil and text:find("What to Sync was changed", 1, true) ~= nil,
        "the first device hears that the book is synced again: its chats go, the other's comes")
    openPage()
    S.check(shows("Books From Other Devices = 1 ▸"), "a book of the other device is listed")
    S.tap("Books From Other Devices")
    S.shot("1_others")
    S.tap("Only Here")
    S.check(said():find("Delete the chats and saved results of \"Only Here\" in the cloud folder?", 1, true) ~= nil, "a tap asks")
    S.tap("Delete")
    S.check(shows("Only Here = Deleted at the next sync"), "and then waits for the next sync")
    closePage()
    S.tap("Saved Results")
    S.shot("2_question")
    S.check(said():find("They stay on your devices and are deleted in the cloud folder at the next sync. This applies to all your devices.", 1, true) ~= nil,
        "turning a kind off says what becomes of it")
    S.tap("Stop Syncing")
    S.check(shows("Saved Results = Off"), "then it is off")
    S.closeAll()
    local had = #ActionCache.getAvailableArtifactsWithPinned(S.book(FERRY), nil, S.ui.document)
    text = syncNow()
    S.check(text:find("because it is no longer synced %(your devices keep it%):\n• Saved results: %d+\n• Books from other devices: 1") ~= nil,
        "the sync says what it deleted in the cloud folder")
    local left = 0
    for _idx, name in ipairs(C.names()) do
        if name:find("_results", 1, true) or name:find("_ahead", 1, true) then left = left + 1 end
    end
    S.check(left == 0 and #ActionCache.getAvailableArtifactsWithPinned(S.book(FERRY), nil, S.ui.document) == had and had > 0,
        "no saved result is in the cloud folder, and all " .. had .. " are still here")
    S.check(not inCloud("This one is on B") and not inCloud("Only Here"), "nor anything of the other device's book")
    openPage()
    S.check(table.concat(rows(), "|"):find("Books From Other Devices", 1, true) == nil, "which is not listed any more")
end

function steps.B2()
    S.open(FERRY)
    local had = #ActionCache.getAvailableArtifactsWithPinned(S.ui.document.file, nil, S.ui.document)
    syncNow()
    S.check(chatsOf("Only Here") == "h1" and #ActionCache.getAvailableArtifactsWithPinned(S.ui.document.file, nil, S.ui.document) == had and had > 0
        and not inCloud("A recap made on B"), "the chat of the book and the recap are still on this device, and not in the cloud")
    openPage()
    S.check(shows("Saved Results = Off") and shows("Only Here = Off"), "and it shows both choices")
    S.tap("Which Books")
    S.shot("1_only_chosen")
    S.check(said():find("What you do not choose stays on your devices and is deleted in the cloud folder at the next sync: the chats and saved results of all other books, general chats, library chats.", 1, true) ~= nil,
        "only chosen books: the question says what becomes of the others")
    S.tap("Only Chosen Books")
    S.check(shows("Which Books = Only chosen ones") and shows("General Chats = Off"), "then nothing goes but what is chosen")
    S.tap("Turn On for a Book, Group or Folder…")
    S.tap("Folder…")
    choose("On the Kobo")
    S.check(shows("On the Kobo = On"), "a folder is chosen")
    S.shot("2_chosen")
    S.closeAll()
    syncNow()
    S.check(answer("mode") == "chosen" and answer("b:" .. codeOf(ORCHARD)) == true and answer("b:" .. codeOf(LANTERN)) == true,
        "the choice of the folder counts for the books in it that were never opened here")
    S.check(filesOf(ORCHARD) == "chats" and filesOf(FERRY) == "chats" and filesOf(GENERAL) == "" and chatsOf(GENERAL) == "g1",
        "their chats stay in the cloud, the general ones are gone there and kept here: " .. filesOf(ORCHARD) .. " / " .. filesOf(GENERAL))
end

function steps.A3()
    S.open(FERRY)
    S.check(filesOf(SHELF) == "chats", "the other device touched nothing of a book it does not have")
    syncNow()
    S.check(filesOf(SHELF) == "" and chatsOf(SHELF) == "s1" and chatsOf(GENERAL) == "g1", "this one takes it out of the cloud, and keeps it")
    S.check(filesOf(ORCHARD) == "chats" and filesOf(LANTERN) == "chats", "the books in the other device's folder stay")
    openPage()
    S.check(shows("Which Books = Only chosen ones") and shows("Mock Series 3 - The Orchard = On"), "the page here says the same")
    S.shot("1_page")
    S.tap("Turn On for a Book, Group or Folder…")
    S.tap("Group…")
    S.tap({ "^Mock Shelf" })
    S.check(shows("Mock Shelf = On"), "a group is chosen")
    S.closeAll()
    syncNow()
    S.check(filesOf(SHELF) == "chats", "its books are synced again")
    openPage()
    S.tap("Which Books")
    S.check(said():find("Sync all books?", 1, true) ~= nil, "all books again: that asks too, more is uploaded")
    S.tap("Sync All Books")
    S.tap("Saved Results")
    S.check(shows("Which Books = All") and shows("Saved Results = On") and shows("General Chats = On"), "all is on again")
    S.closeAll()
    syncNow()
    S.check(filesOf(GENERAL) == "chats" and filesOf(FERRY) == "chats results" and answer("mode") == "not named" and answer("results") == "not named",
        "and is in the cloud again: " .. filesOf(FERRY))
end

function steps.B3()
    S.open(FERRY)
    syncNow()
    S.check(answer("b:" .. codeOf("Only Here")) == false and not inCloud("Only Here"), "the book that was left out by itself still is")
    openPage()
    S.tap("Books From Other Devices")
    S.check(shows("Mock Project A - Field Notes"), "a book that was never opened on its device either goes by its file's name")
    S.shot("1_others")
    closePage()
    -- the reader leaves the whole folder out, then renames it on a computer
    S.check(shows("On the Kobo = On") and shows("Mock Series 2 - The Ferry = On"), "the folder is on, and one book in it by itself")
    S.tap("On the Kobo")
    S.tap({ "Off$" })
    S.shot("2_question")
    S.check(said():find("Stop syncing the books in this folder?", 1, true) ~= nil, "a folder's own picker asks as well")
    S.tap("Stop Syncing")
    S.closeAll()
    syncNow()
    S.check(filesOf(ORCHARD) == "" and answer("b:" .. codeOf(ORCHARD)) == false and filesOf(FERRY) == "chats results",
        "its books are out of the cloud, but the one that is on by itself")
    S.close()
    assert(os.rename(S.BOOKS .. "/On the Kobo", S.BOOKS .. "/Renamed"))
    S.open(ORCHARD)
    chat("b9", "Still left out.")
    syncNow()
    S.check(answer("b:" .. codeOf(ORCHARD)) == false and not inCloud("Still left out") and SyncChoice.saidOf(S.book(ORCHARD)) == false,
        "a folder that has another name now turns nothing on again")
    -- a long press on the tile, in the panel: the open book's own choice, and how things stand
    local PanelStore = require("koassistant.ui.panel_store")
    PanelStore.change(S.plugin.settings, function(f) PanelStore.put(f, "quick_actions", "sync_now") end)
    S.plugin:onKOAssistantQuickActions()
    S.settle()
    if S.find("Not now") then S.tap("Not now") end
    S.hold({ "Sync Now ✓$" })
    S.check(S.find("Sync this book: Off ▾") ~= nil and S.find("What to Sync ▾") ~= nil,
        "the tile Sync Now's window says that this book is left out")
    S.shot("3_tile")
    S.closeAll()
    SyncChoice.pick("chats", false)
    S.plugin:quickResetFreshStart()
    S.settle()
    S.check(CloudSync.anyFolder() == nil and SyncChoice.picked("chats") == nil and SyncChoice.saidOf(S.book(ORCHARD)) == false,
        "a fresh start forgets the folder and what counts for all books, never a book's own choice")
end

steps[SITTING]()
S.finish()
