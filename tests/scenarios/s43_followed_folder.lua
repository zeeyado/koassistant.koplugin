-- B105, B1200, a group that keeps in step with folders and KOReader collections, in
-- KOReader's own file browser and reader: made by a long press on the folder (the
-- count above its tick for the subfolders goes by it),
-- a volume that comes later joins when it is opened, the group's settings go
-- to it, the folder is renamed in KOReader and then outside it, a collection
-- gets a new name; some of a collection's books join the folder's group, which
-- keeps in sync with both from then on, the books that came from them carry a
-- sign beside one added by hand; and what a look costs in a folder of a
-- thousand books.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local lfs = require("libs/libkoreader-lfs")
local BookGroups = require("koassistant.books.book_groups")
local GroupPage = require("koassistant.books.group_page")
local GroupSync = require("koassistant.books.group_sync")
local GroupsUI = require("koassistant.books.book_groups_ui")
local BS = require("koassistant.books.book_settings")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local UIManager = S.UIManager

local DIR = S.BOOKS .. "/Saga"
local function volume(dir, name)
    return S.makeEpub(dir, name, name, { "<h1>" .. name .. "</h1><p>Once upon a time.</p>" })
end
local function groupNamed(name)
    for _idx, g in ipairs(BookGroups.all()) do
        if g.name == name then return g end
    end
end
-- the group's books by name, in order
local function books(id)
    local names = {}
    for _idx, p in ipairs(BookGroups.byId(id).books) do names[#names + 1] = p:match("([^/]+)%.epub$") end
    return table.concat(names, ", ")
end
-- KOReader's tick boxes under a dialog's text: text -> the box
local function ticks(w)
    local out = {}
    for _idx, added in ipairs(w._added_widgets or {}) do
        for _j, box in ipairs({ added, added[1] }) do
            if type(box) == "table" and box.onTapCheckButton then out[box.text] = box end
        end
    end
    return out
end
-- a tap on one of them
local function tick(text)
    ticks(S.box())[text]:onTapCheckButton()
    S.settle()
    UIManager:forceRePaint()
end
-- the window from the top that has this button, or row
local function windowWith(text)
    return S.find(text) or error("no window with " .. text)
end
-- the row of the Group Hub that begins like this
local function hubRow(head)
    for _idx, it in ipairs(GroupPage._menu and GroupPage._menu.item_table or {}) do
        if it.text:find(head, 1, true) then return it end
    end
end

volume(DIR, "Volume 1")
volume(DIR, "Volume 2")
volume(DIR .. "/Extras", "Tales")
do -- KOReader opens pictures too; a cover is no book of the group
    local f = assert(io.open(DIR .. "/cover.jpg", "wb"))
    f:write("not a picture")
    f:close()
end

-- ── a long press on the folder ──────────────────────────────────────────────
local fm = S.fileManager(S.BOOKS)
fm.file_chooser:showFileDialog({ path = DIR, is_file = false, text = "Saga/" })
S.settle()
S.check(S.find("New group from folder… (KOA)"), "the folder's long press offers a group made from it, marked as KOAssistant's")
S.check(S.find("Folder Settings (KOA)"), "beside the folder's own settings, marked too")
S.shot("1_folder_long_press")
S.tap("New group from folder… (KOA)")
local dialog = windowWith("Save")
local boxes = ticks(dialog)
local SYNC = "Keep in sync with this folder: new books join by themselves"
S.check(boxes["Subfolders too"] and boxes["Subfolders too"].checked, "a tick for the subfolders, on")
S.check(boxes[SYNC] and boxes[SYNC].checked, "and one to keep in sync, on")
S.check(dialog.description == "3 book(s) from the folder will be added, in filename order.", "three books: " .. tostring(dialog.description))
S.shot("2_new_group")
tick("Subfolders too")
S.check(dialog.description == "2 book(s) from the folder will be added, in filename order." and S.find("Save") == dialog,
    "without the subfolders two, said in the same window: " .. tostring(dialog.description))
S.shot("2b_new_group_alone")
tick("Subfolders too")
S.check(ticks(dialog)["Subfolders too"].checked and ticks(dialog)[SYNC].checked and dialog:getInputText() == "Saga",
    "and back, with the ticks and the name as they were")
S.tap("Save")
S.tap("Series")
local group = groupNamed("Saga")
S.check(group and books(group.id) == "Tales, Volume 1, Volume 2", "the group has its books: " .. (group and books(group.id) or "none"))
S.check(GroupPage._menu and GroupPage._menu.title == "Saga", "and its hub is on the screen")
S.check(hubRow('In sync with the folder "Saga"'), "with the row that says what it follows")
S.shot("3_hub")
S.closeAll()
fm.file_chooser:showFileDialog({ path = DIR, is_file = false, text = "Saga/" })
S.settle()
S.check(S.find("Group Hub (KOA)"), "the next long press on that folder leads to the hub")
S.closeAll()

-- ── a volume that comes later ───────────────────────────────────────────────
BookGroups.setSetting(group.id, BS.KEY_DOMAIN, "history")
local v3 = volume(DIR, "Volume 3")
S.open(v3)
S.settle()
S.check(books(group.id) == "Tales, Volume 1, Volume 2, Volume 3", "a new volume joins when it is opened: " .. books(group.id))
S.check(SafeDocSettings.resolve(v3, S.ui):readSetting(BS.KEY_DOMAIN) == "history", "and has the group's domain")
S.check(BookGroups.newCount(BookGroups.byId(group.id)) == 1, "the list can say that one is new")
S.shot("4_joined")
S.plugin:openGroupHubFor(v3)
S.settle()
local r3 = hubRow("Volume 3")
S.check(r3 and r3.mandatory == "open", "the hub marks the open book")
S.closeAll()
S.close()

-- ── the folder gets another name in KOReader ────────────────────────────────
fm = S.fileManager(S.BOOKS)
local tales = BookGroups.byId(group.id).books[1]
BookGroups.moveBookTo(group.id, tales, 4)
local ordered = books(group.id)
fm:renameFile(DIR, "The Saga", false)
S.settle()
local NEW = S.BOOKS .. "/The Saga"
S.check(BookGroups.followOf(group.id).sources[1].path == NEW, "renamed in KOReader: the group follows on")
volume(NEW, "Volume 4")
GroupPage.show({ group_id = group.id, plugin = S.plugin, ui = S.plugin.ui, front = true })
S.settle()
UIManager:forceRePaint()
S.check(books(group.id) == ordered .. ", Volume 4", "nothing twice, the order kept, the new one at the end: " .. books(group.id))
S.check(hubRow("Volume 4") and hubRow("Volume 4").mandatory == "new", "the hub marks the new one")
S.shot("5_hub_new")
GroupPage.close({ silent = true })

-- ── ... and outside it, then the group is shown its new place ───────────────
assert(os.rename(NEW, S.BOOKS .. "/Epic"))
GroupPage.show({ group_id = group.id, plugin = S.plugin, ui = S.plugin.ui, front = true })
S.settle()
UIManager:forceRePaint()
S.check(books(group.id) == ordered .. ", Volume 4", "a folder that is not there takes no book out")
S.check(hubRow("In sync with") and hubRow("In sync with").mandatory == "not there now", "the hub says it is not there now")
S.shot("6_hub_away")
S.tap({ "^In sync with the folder" })
S.shot("7_list_away")
S.tap("Folder: The Saga (not there now)…")
S.shot("7b_folder_away")
S.tap("Another folder…")
local chooser = S.top()
chooser:onMenuHold({ path = S.BOOKS .. "/Epic", text = "Epic/", is_file = false })
S.settle()
S.tap("Choose")
S.shot("8_was_it_renamed")
S.tap("Yes, the books keep their places")
S.check(books(group.id) == ordered .. ", Volume 4", "its new place: the same books in the same order, none twice: " .. books(group.id))
local all_there = true
for _idx, p in ipairs(BookGroups.byId(group.id).books) do
    all_there = all_there and lfs.attributes(p, "mode") == "file" and p:find("/Epic/", 1, true) ~= nil
end
S.check(all_there, "every one found where it lies now")
S.check(SafeDocSettings.resolve(S.BOOKS .. "/Epic/Volume 3.epub"):readSetting(BS.KEY_DOMAIN) == "history",
    "and still with the group's domain")
S.closeAll()
GroupsUI.showSyncDialog(group.id, { plugin = S.plugin, ui = S.plugin.ui, after = function() end })
S.settle()
S.shot("9_popup")
S.closeAll()

-- ── a KOReader collection ───────────────────────────────────────────────────
local ReadCollection = require("readcollection")
ReadCollection:addCollection("Next up")
ReadCollection:addItem(S.book("Mock Series 2"), "Next up")
ReadCollection:addItem(S.book("Mock Series 1"), "Next up")
GroupsUI.newGroupFromCollectionFlow({ plugin = S.plugin, ui = S.plugin.ui })
S.settle()
S.tap("Next up (2)")
S.tap("Save")
S.tap("Plain")
local next_up = groupNamed("Next up")
S.check(next_up and next_up.follow and next_up.follow.sources[1].name == "Next up" and #next_up.books == 2,
    "a group made from a collection follows it")
S.closeAll()
S.closeAll() -- (the hub, then the Groups list it came from)
ReadCollection:renameCollection("Next up", "Later")
S.check(BookGroups.followOf(next_up.id).sources[1].name == "Later", "a collection's new name is followed")
ReadCollection:addItem(S.book("Mock Series 3"), "Later")
GroupPage.showList({ plugin = S.plugin, ui = S.plugin.ui })
S.settle(4)
UIManager:forceRePaint()
S.check(#BookGroups.byId(next_up.id).books == 3, "the Groups list lets in what the collection got")
S.shot("10_groups_list")
S.closeAll()

-- ── a second source for the folder's group: some of a collection ────────────
local function hub()
    GroupPage.show({ group_id = group.id, plugin = S.plugin, ui = S.plugin.ui, front = true })
    S.settle(4)
    UIManager:forceRePaint()
end
hub()
S.tap({ "^In sync with the folder" })
S.tap("Add a source…")
S.shot("11_add_a_source")
S.tap("Choose a collection…")
S.tap("Later (3)")
local SYNC_COLL = "Keep in sync with this collection: new books join by themselves"
S.check(S.find("Add all (3)") and ticks(S.top())[SYNC_COLL].checked, "all of it with one tap, and in sync is ticked")
S.shot("12_question")
S.tap("Choose which…")
S.check(#S.top().item_table == 3, "the collection's three to pick from")
S.tap({ "Mock Series 2" })
S.shot("13_which")
S.top().onLeftButtonTap()
S.settle()
S.tap("Confirm Selection (2)")
S.check(S.find("Apply") and S.top().text:find("to the 2 added book", 1, true), "the group sets a domain: whether the two take it is asked")
S.tap("Keep their own")
S.check(S.find("Folder: Epic…") == S.top() and S.find("Collection: Later…") == S.top(), "the list has both: " .. table.concat(S.texts(), " | "))
S.shot("14_list")
S.tap("Collection: Later…")
S.shot("15_collection")
S.closeAll()
ordered = ordered .. ", Volume 4"
local both = books(group.id)
S.check(both:sub(1, #ordered + 2) == ordered .. ", " and #BookGroups.byId(group.id).books == 7,
    "the two that were picked are in, behind the others: " .. both)
hub()
S.check(hubRow("In sync with: Epic, Later…"), "the hub names both")
S.check(not hubRow("Books without it were added by hand"), "every book came from one of them: no sign")
S.closeAll()
BookGroups.addBook(group.id, volume(S.BOOKS .. "/Elsewhere", "Picked by hand"))
ReadCollection:addItem(volume(S.BOOKS .. "/Elsewhere", "Latecomer"), "Later")
volume(S.BOOKS .. "/Epic", "Volume 5")
hub()
S.check(books(group.id) == both .. ", Picked by hand, Volume 5, Latecomer",
    "what is new in either joins, the one that was left out does not: " .. books(group.id))
local SIGN = require("koassistant.core.constants").SIGNS.follows
S.check(hubRow("Books without it were added by hand") and hubRow("Volume 1").mandatory == SIGN
    and hubRow("Latecomer").mandatory == "new  " .. SIGN, "what came from them carries the sign")
S.check(hubRow("8. Picked by hand").mandatory == nil, "the one added by hand has none")
S.shot("16_hub_signs")
S.closeAll()

-- ── what a look costs: a thousand books in forty folders ────────────────────
local BIG = S.BOOKS .. "/Big"
lfs.mkdir(BIG)
for d = 1, 40 do
    local sub = string.format("%s/Author %02d", BIG, d)
    lfs.mkdir(sub)
    for n = 1, 25 do
        local f = assert(io.open(string.format("%s/Book %02d.epub", sub, n), "wb"))
        f:close()
    end
end
local time = require("ui/time")
local big = BookGroups.create("Big")
BookGroups.addSource(big.id, { kind = "folder", path = BIG, subfolders = true })
local function timed(fn)
    local t0 = time.now()
    local r = fn()
    return time.to_ms(time.since(t0)), r
end
local host = { plugin = S.plugin, ui = S.plugin.ui }
local ms_all, joined = timed(function() return GroupSync.look(big.id, host) end)
local ms_none = timed(function() return GroupSync.look(big.id, host) end)
local ms_book = timed(function() return GroupSync.onBook(BIG .. "/Author 01/Book 01.epub", host) end)
S.note(string.format("a thousand books: all new %.0f ms, nothing new %.0f ms, a member is opened %.2f ms", ms_all, ms_none, ms_book))
S.check(#joined == 1000, "a thousand books join")
S.check(ms_none < 200, "a look that finds nothing new takes no time to speak of here")
S.finish()
