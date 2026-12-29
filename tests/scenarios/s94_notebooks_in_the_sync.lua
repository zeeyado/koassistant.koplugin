--[[
Notebooks in the sync between devices (koassistant/storage/book_sync.lua, Parts.notebooks): two
devices with the same book in another folder and one cloud folder (devices_lib.lua,
cloud_lib.lua), and a third one for one sitting. A keeps its notebooks beside the books, B and C
in a folder of the reader's own, with the book's name and path at the top of each. What a reader
does goes through the app's own windows; what is in the cloud folder is read from its files.

A1  as shipped no notebook goes. Turned on under What to Sync, it goes, without the book's
    name or path
B1  the other device hears of it and gets the notebook, in its own folder and form. It is
    open in the editor while something new comes: what the reader types stays, and both are
    there after the next sync
A2  what the other device wrote. The reader deletes the notebook in the list of notebooks:
    the question says that it is deleted on the other devices too
B2  it is gone here. A new one; the folder with the notebooks is not there: said once, and
    nothing is deleted anywhere
C1  a new e-reader. The folder with the notebooks is on it already, with something in it that
    no sync has seen; the book is opened for the first time, and synced: both are in the file.
    One made by hand for another book goes too, once the reader opened it here
A3  the new one arrives. Its file is removed on a computer: it comes back. Notebooks are
    turned off again: gone from the cloud folder, kept on the device
B3  the other device hears of that too, and keeps its own
Run: sh tests/scenarios/run.sh <scratch dir> s94_notebooks_in_the_sync
]]
local SITTING = os.getenv("KOA_SITTING")

if not SITTING then
    dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/devices_lib.lua"){
        apart = true, steps = { "A1", "B1", "A2", "B2", "C1", "A3", "B3" } }
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
local H = dofile(S.PLUGIN .. "/tests/scenarios/what_syncs_lib.lua")(S, C)
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local Notebook = require("koassistant.chat.notebook")
local CloudSync = require("koassistant.storage.cloud_sync")
local FERRY = "The Ferry"
local VAULT = os.getenv("KOA_RUN") .. "/vault"
local syncNow, inCloud, filesOf, shows = H.syncNow, H.inCloud, H.filesOf, H.shows

local function has(text, words) return tostring(text):find(words, 1, true) ~= nil end
local function write(words) assert(Notebook.appendSnippet(S.book(FERRY), words)) end
local function notebook() return Notebook.read(S.book(FERRY)) or "" end
-- (the book has an X-Ray and other results, which are synced all the while)
local function isThere() return has(filesOf(FERRY), "notebooks") end
-- (KOReader's settings, with the reader's folder for notebooks in them)
local function features(values)
    local f = S.plugin.settings:readSetting("features")
    for key, value in pairs(values) do f[key] = value end
    S.plugin.settings:saveSetting("features", f)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
end

local steps = {}

function steps.A1()
    S.open(FERRY)
    write("The lamp is lit on this side.")
    H.chat("f1", "A chat of the first device.")
    H.pickFolder()
    S.check(has(H.said(), "Notebooks are synced only if you turn them on there"), "the question before the first upload says so")
    S.shot("1_question")
    S.tap("Sync Now")
    local text = H.ends()
    S.check(not isThere() and not inCloud("The lamp is lit") and not has(text, "Notebooks"), "as shipped no notebook goes")
    H.openPage()
    S.check(shows("Notebooks = Off"), "the page What to Sync has the row, and it is off")
    S.tap("Notebooks")
    S.check(shows("Notebooks = On"), "a tap turns it on")
    S.shot("2_page")
    S.tap("How This Works…")
    S.shot("3_how")
    S.closeAll()
    S.check(CloudSync.syncLabel() ~= "Sync Now ✓", "then something waits for the next sync: " .. CloudSync.syncLabel())
    text = syncNow()
    S.check(has(text, "Uploaded to the cloud folder:\n• Notebooks: 1") and isThere(), "and it goes")
    local file = C.read("koassistant_" .. H.codeOf(FERRY) .. "_notebooks.lua")
    S.check(has(file, "The lamp is lit") and not has(file, FERRY) and not has(file, "/Books") and not has(file, "# Notebook"),
        "what was written into it, without the book's name or its path")
    S.check(CloudSync.syncLabel() == "Sync Now ✓", "everything counts as synced")
    S.check(has(syncNow(), "Nothing to sync"), "and the next one has nothing to do")
end

function steps.B1()
    assert(lfs.mkdir(VAULT))
    S.open(FERRY)
    features{ notebook_save_location = "custom", notebook_custom_path = VAULT }
    H.pickFolder()
    S.tap("Sync Now")
    local text = H.ends()
    S.check(has(text, "What to Sync was changed on another device") and has(text, "• Notebooks: 1"),
        "the first sync here hears of the choice and brings the notebook")
    local path = Notebook.getPath(S.book(FERRY))
    local whole = util.readFromFile(path)
    S.check(path:sub(1, #VAULT) == VAULT and has(whole, 'book_path: "' .. S.book(FERRY) .. '"') and has(whole, "The lamp is lit on this side."),
        "it lies in the reader's own folder, with this device's lines at its top")
    S.plugin:showNotebookBrowser()
    S.check(has(table.concat(S.texts(), " | "), FERRY), "and it is in the list of notebooks")
    S.closeAll()
    -- What is new comes while the reader has it open to edit it
    S.plugin:openNotebookForFile(S.book(FERRY), true)
    local editor = S.top()
    S.check(editor.save_callback ~= nil and Notebook.isBeingEdited(S.book(FERRY)), "it is open to be edited")
    local name, records = "koassistant_" .. H.codeOf(FERRY) .. "_notebooks.lua", nil
    records = assert(require("koassistant.storage.sync_join").decode(C.read(name)))
    records.records.notebook.text = records.records.notebook.text .. "\n---\n\n*Note (2026-12-28 09:00):*\n\nFrom a third device.\n"
    records.mark = "another"
    table.insert(records.seen, 1, "another")
    C.write(name, require("koassistant.storage.sync_join").encode(records))
    local before = util.readFromFile(path)
    -- (behind the editor, as Automatic Sync does it; the list of books still says what it said)
    editor:addTextToInput("Typed by hand.\n\n")
    local cursor = editor._input_widget.charpos
    editor:toggleKeyboard()
    S.check(editor:isKeyboardVisible() and editor._input_widget.charpos == cursor, "the cursor stays where it is when the keyboard comes")
    local list = H.list()
    list.books[H.codeOf(FERRY)].parts.notebooks = "another"
    C.write("koassistant_books.lua", require("koassistant.storage.sync_join").encode(list))
    text = syncNow()
    S.check(util.readFromFile(path) == before and not has(text, "Received"), "what is new for it waits while it is open")
    S.tap("Save")
    S.shot("1_editor")
    S.tap("Close")
    S.check(notebook():find("^# Notebook: [^\n]*\n\n%-%-%-\n\nTyped by hand%.\n") and not has(notebook(), "From a third device."),
        "Save keeps what the reader typed, under the notebook's own first lines")
    text = syncNow()
    S.check(has(text, "Received from your other devices:\n• Notebooks: 1") and has(text, "Uploaded to the cloud folder:\n• Notebooks: 1"),
        "closed, both ways are done")
    for _idx, words in ipairs({ "Typed by hand.", "The lamp is lit on this side.", "From a third device." }) do
        S.check(has(notebook(), words) and inCloud(words) ~= nil, "in both: " .. words)
    end
end

function steps.A2()
    S.open(FERRY)
    write("Written before it heard of the others.")
    local text = syncNow()
    S.check(has(text, "• Notebooks: 1") and has(notebook(), "Typed by hand.") and has(notebook(), "From a third device.")
        and has(notebook(), "Written before it heard") and inCloud("Written before it heard") ~= nil, "each has what all of them wrote")
    S.check(notebook():match("^# Notebook: ([^\n]*)") ~= nil and not has(notebook(), "book_path"), "in the form it has here")
    S.plugin:showNotebookBrowser()
    S.tap({ FERRY })
    S.tap("Delete Notebook")
    S.shot("1_question")
    S.check(has(H.said(), "it is also deleted on your other devices, at the next sync"), "the question says what follows")
    S.tap("Delete")
    S.closeAll()
    S.check(notebook() == "" and CloudSync.syncLabel() == "Sync Now (1)", "gone here, and that waits for the next sync")
    text = syncNow()
    S.check(has(text, "Deleted in the cloud folder:\n• Notebooks: 1") and not inCloud("Typed by hand."), "then it is gone from the cloud folder")
end

function steps.B2()
    S.open(FERRY)
    local path = Notebook.getPath(S.book(FERRY))
    S.check(lfs.attributes(path, "mode") == "file", "there until it hears of it")
    local text = syncNow()
    S.check(has(text, "Deleted on this device (deleted on another one before):\n• Notebooks: 1") and not lfs.attributes(path, "mode"),
        "deleted on the other device: deleted here")
    write("Begun anew on the Kobo.")
    S.check(has(syncNow(), "Uploaded to the cloud folder:\n• Notebooks: 1"), "a new one goes")
    -- The folder is not there: a card that is out, or it was renamed on a computer
    S.closeAll()
    assert(os.rename(VAULT, VAULT .. "_away"))
    text = syncNow()
    S.check(has(text, "Not synced:\n• Notebooks: The folder you chose for notebooks was not found.") and inCloud("Begun anew on the Kobo.") ~= nil,
        "the folder is not there: that is said, and nothing is deleted")
    S.check(not lfs.attributes(VAULT, "mode"), "no new folder is made in its place")
    assert(os.rename(VAULT .. "_away", VAULT))
    S.check(has(syncNow(), "Nothing to sync"), "it is back, and nothing was lost")
end

function steps.C1()
    local path = VAULT .. "/A. Mock \u{2014} Mock Series 2 - The Ferry.md"
    assert(lfs.mkdir(VAULT))
    S.open("The Lantern")
    features{ notebook_save_location = "custom", notebook_custom_path = VAULT }
    S.closeAll()
    assert(util.writeToFile('---\ntitle: "The Ferry"\nbook_path: "/mnt/old/The Ferry.epub"\ncreated: 2026-10-01\n---\n'
        .. "# Notebook: The Ferry\n\n---\n\n*Note (2026-10-01 10:00):*\n\nWritten on the old reader, never synced.\n", path))
    S.open(FERRY)
    H.pickFolder()
    S.tap("Sync Now")
    local text = H.ends()
    S.check(has(text, "Received from your other devices:\n") and has(text, "• Notebooks: 1"), "a new device gets the notebook")
    local whole, files = util.readFromFile(path), {}
    for name in lfs.dir(VAULT) do
        if name:sub(1, 1) ~= "." then files[#files + 1] = name end
    end
    S.check(has(whole, "Begun anew on the Kobo.") and has(whole, "Written on the old reader, never synced.") and #files == 1,
        "into the file that is there already, and nothing of it goes")
    S.check(has(whole, 'book_path: "' .. S.book(FERRY) .. '"') and not has(whole, "/mnt/old"), "which names this device's book now")
    S.check(inCloud("Written on the old reader") ~= nil and not inCloud("/mnt/old"), "and what was in it goes to the others")
    S.check(has(syncNow(), "Nothing to sync"), "the next one has nothing to do")
    -- One made by hand while the book is open: it is the book's once the reader opens it here
    S.open("The Orchard")
    path = VAULT .. "/" .. Notebook.generateFilename(S.book("The Orchard"))
    assert(util.writeToFile("Written by hand about the orchard.\n", path))
    S.plugin:openNotebookForFile(S.book("The Orchard"))
    S.closeAll()
    S.check(has(syncNow(), "Uploaded to the cloud folder:\n• Notebooks: 1") and inCloud("Written by hand about the orchard.") ~= nil,
        "a notebook made by hand goes too, once it was opened")
end

function steps.A3()
    S.open(FERRY)
    S.check(has(syncNow(), "Received from your other devices:\n• Notebooks: 2") and has(notebook(), "Begun anew on the Kobo.")
        and has(notebook(), "Written on the old reader"), "the new one is here, and the other book's")
    assert(os.remove(Notebook.getPath(S.book(FERRY))))
    S.check(has(syncNow(), "Received from your other devices:\n• Notebooks: 1") and has(notebook(), "Begun anew on the Kobo.")
        and inCloud("Begun anew") ~= nil, "a file that went missing comes back, and nothing is deleted anywhere")
    H.openPage()
    S.tap("Notebooks")
    S.shot("1_off")
    S.check(has(H.said(), "Stop syncing notebooks?") and has(H.said(), "They stay on your devices and are deleted in the cloud folder"), "off asks")
    S.tap("Stop Syncing")
    S.check(shows("Notebooks = Off"), "and then it is off")
    S.closeAll()
    local text = syncNow()
    S.check(has(text, "because it is no longer synced (your devices keep it):\n• Notebooks: 2") and not isThere()
        and has(notebook(), "Begun anew"), "gone from the cloud folder, kept here")
end

function steps.B3()
    S.open(FERRY)
    S.check(has(syncNow(), "What to Sync was changed on another device") and has(notebook(), "Begun anew"), "the other device hears of it, and keeps its own")
    H.openPage()
    S.check(shows("Notebooks = Off"), "the page says the same there")
    S.closeAll()
    write("One more, for this device alone.")
    S.check(CloudSync.syncLabel() == "Sync Now ✓" and has(syncNow(), "Nothing to sync") and not inCloud("One more"), "what is written now stays here")
end

steps[SITTING]()
S.finish()
