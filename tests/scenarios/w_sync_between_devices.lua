-- Wiki shots for the Sync Between Devices page (docs/assets/wiki_shotlist.txt):
-- the question after a folder was picked, the end of a first sync with
-- something from another device, and the page What to Sync with a folder turned
-- off. KOReader's own Cloud storage on a stand-in server (cloud_lib.lua)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, S.RUN .. "/cloud")

local ActionCache = require("koassistant.artifacts.action_cache")
local BookSync = require("koassistant.storage.book_sync")
local CloudSync = require("koassistant.storage.cloud_sync")
local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")

local function open()
    S.open(S.shotsBook("standalone") or "Mock Series 3")
    W.prose()
    return S.ui.document.file
end
local function chats(from, to)
    for i = from, to do
        local h = MessageHistory:new(nil, nil)
        h:addUserMessage("A question")
        h:addAssistantMessage("An answer", "a-model")
        h.conversation_id = "shot" .. i
        Manager:new():saveConversation(h, { path = S.ui.document.file, ui = S.ui, title = "Chat " .. i,
            config = { provider = "anthropic", features = {} } })
    end
end
local function result(key) ActionCache.set(S.ui.document.file, key, "A text.", 0.3, { model = "a-model", used_book_text = true }) end
local function ended()
    for _i = 1, 400 do
        local text = tostring((S.top() or {}).text or "")
        if text:find("Uploaded to", 1, true) or text:find("Nothing to sync", 1, true) then return text end
        S.settle(1)
    end
    error("the sync did not end")
end

-- Another device: five chats, a summary, a recap and an analysis
local file = open()
C.account()
chats(1, 5)
result("_summary_cache"); result("_analyze_cache"); result("recap")
CloudSync.setFolder({ name = "My Cloud", type = "webdav", address = S.ui.cloudstorage.servers[1].address,
    username = S.ui.cloudstorage.servers[1].username, url = "/KOAssistant" })
S.plugin:syncNow()
S.note("the other device:", (ended():gsub("\n+", " / ")))
S.closeAll()

-- This one: the same book with two chats and a list of its main points
S.close()
os.rename((file:gsub("%.%w+$", ".sdr")), S.RUN .. "/the_other_device.sdr")
os.remove(S.HOME .. "/settings/" .. BookSync.MEMORY_FILE)
BookSync.forgetDevice()
open()
chats(6, 7)
result("main_points")

S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
S.menuTap({ "^Cloud Folder" })
S.tap("My Cloud")
local list = assert(S.find("KOAssistant/"), "KOReader's list does not show the folder")
for _idx, item in ipairs(list.item_table) do
    if item.text == "KOAssistant/" then list:onMenuHold(item) end
end
S.settle()
S.tap("Choose")
S.wiki("sync-question.png")
S.tap("Sync Now")
local text = ended()
S.note("told:", (text:gsub("\n+", " / ")))
S.check(text:find("Received from your other devices:\n• Chats: 5\n• Saved results: 3\n\nUploaded to the cloud folder:\n• Chats: 2\n• Saved results: 1", 1, true) ~= nil,
    "what came and what went")
S.wiki("sync-result.png")

S.closeAll()
local private = S.BOOKS .. "/Private"
require("libs/libkoreader-lfs").mkdir(private)
require("koassistant.books.folder_settings").set(private, { [require("koassistant.storage.sync_choice").KEY] = false })
S.plugin:showWhatToSync()
S.settle()
S.check(S.find("Private") ~= nil, "the folder is listed")
S.wiki("what-to-sync.png")
S.finish()
