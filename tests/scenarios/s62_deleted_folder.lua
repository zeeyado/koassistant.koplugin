--[[
A folder deleted in KOReader's own file browser, with a series that follows it
(B105) and settings of its own (B108): what stays, and what the reader is asked.

  1. Deleted with KOReader's Delete, from the folder's long press: no book
     leaves the group, each is marked "(missing)", the row that follows the
     folder says it is not there now, and its popup leads on. The series' X-Ray
     shows the first volume from what the third keeps of it (B1096).
  2. What the deleted volume's X-Ray gave to a book of the series that lies
     elsewhere stays in that book for as long as the group has it.
  3. The next book that is opened brings the question about the folder's
     settings, with three ways; Not now keeps them.
  4. It comes by itself once; the list of the folders with settings still names
     the folder, and leads to the same question. Remove its settings.
  5. The group deleted: the book that is left is untouched, and it keeps what
     the deleted volume had given it (its file is gone, so nobody can say that
     it should go: XrayMerge.carryRule).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local lfs = require("libs/libkoreader-lfs")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookGroups = require("koassistant.books.book_groups")
local BookSettings = require("koassistant.books.book_settings")
local FolderSettings = require("koassistant.books.folder_settings")
local FolderUI = require("koassistant.books.folder_settings_ui")
local GroupPage = require("koassistant.books.group_page")
local UIManager = S.UIManager

local DIR, ELSEWHERE = S.BOOKS .. "/Harbor Tales", S.BOOKS .. "/Now Reading"
local function volume(dir, n)
    return S.makeEpub(dir, "harbor_tales_" .. n, "Harbor Tales " .. n, { "<h1>Harbor Tales " .. n .. "</h1><p>Mara Quay reads the tide.</p>" })
end
local one, two, three = volume(DIR, 1), volume(DIR, 2), volume(ELSEWHERE, 3)
local function xray(path, people)
    local rows = {}
    for _idx, p in ipairs(people) do
        rows[#rows + 1] = '{"name":"' .. p[1] .. '","role":"pilot","description":"' .. p[2] .. '"}'
    end
    ActionCache.setXrayCache(path, '{"type":"fiction","characters":[' .. table.concat(rows, ",") .. "]}",
        1, { model = "fixture", used_book_text = true, full_document = true })
end
local function hub()
    GroupPage.show({ group_id = BookGroups.all()[#BookGroups.all()].id, plugin = S.plugin, ui = S.plugin.ui, front = true })
    S.settle(4)
    UIManager:forceRePaint()
end
local function row(head)
    for _idx, it in ipairs(GroupPage._menu and GroupPage._menu.item_table or {}) do
        if it.text:find(head, 1, true) then return it end
    end
end
-- the names of the first volume that the third one's X-Ray holds
local function carried()
    local px = ActionCache.parsedXrayFor(three)
    for _idx, e in ipairs(px and px.data.__dormant or {}) do
        if e.name == "Mara Quay" then return e end
    end
end

local fm = S.fileManager(S.BOOKS)
local group = BookGroups.create("Harbor Tales")
BookGroups.setKind(group.id, "series")
BookGroups.addBooks(group.id, { one, two, three })
BookGroups.addSource(group.id, { kind = "folder", path = DIR, subfolders = true })
FolderSettings.set(DIR, { [BookSettings.KEY_DOMAIN] = "history" })
xray(one, { { "Mara Quay", "Reads the tide and says little." }, { "Joss Fenn", "Learns to row." } })
xray(three, { { "Joss Fenn", "Rows the mail across." } })
S.settle(6)
S.check(carried() ~= nil, "(the first volume's Mara is on the third one's carried list)")

-- ── 1. deleted ──────────────────────────────────────────────────────────────
fm.file_chooser:showFileDialog({ path = DIR, is_file = false, text = "Harbor Tales/" })
S.settle()
S.tap("Delete")
S.check(S.find("Delete") and lfs.attributes(DIR, "mode") == "directory", "KOReader asks first")
S.tap("Delete")
S.settle(4)
S.check(lfs.attributes(DIR, "mode") == nil and lfs.attributes(one, "mode") == nil, "the folder is gone with its books")
S.closeAll()
hub()
S.check(#BookGroups.byId(group.id).books == 3, "no book left the group")
S.check(row("1. ") and row("1. ").text:find("(missing)", 1, true) and row("2. ").text:find("(missing)", 1, true)
    and not row("3. ").text:find("(missing)", 1, true), "the two are marked: " .. row("1. ").text .. " | " .. row("3. ").text)
local SIGN = require("koassistant.core.constants").SIGNS.follows
S.check(row("1. ").mandatory == SIGN and row("3. ").mandatory == "X-Ray",
    "neither is said to have an X-Ray any more: it went with the file. The sign says that the folder brought them, and not the third")
S.check(row("In sync with") and row("In sync with").mandatory == "not there now", "and the row says the folder is not there now")
S.shot("1_hub")
S.tap({ "^In sync with the folder" })
S.tap("Folder: Harbor Tales (not there now)…")
S.check(S.find("Another folder…") and S.find("Stop keeping in sync"), "with the ways on: another folder, or no longer in sync")
S.shot("2_popup")
S.closeAll()
hub()
row("Series X-Ray").callback()
S.settle()
local page = require("koassistant.books.series_page")
local function rows()
    local out = {}
    for _idx, it in ipairs(page._menu.item_table) do
        out[#out + 1] = it.text .. ((it.list_row and it.list_row.right or it.mandatory) and " = "
            .. (it.list_row and it.list_row.right or it.mandatory) or "")
    end
    return table.concat(out, " | ")
end
local names = rows()
S.check(names:find("Missing: 2 books", 1, true) and not names:find("No X-Ray yet", 1, true),
    "the series' X-Ray names them as missing, not as books without one: " .. names)
S.check(names:find("Cast = 2", 1, true), "the first volume's people are there, from what the third keeps of them")
S.shot("2b_page")
S.tap("Missing: 2 books")
S.check(tostring(S.top().text):find("What the other books' X-Rays keep of them is shown here", 1, true),
    "and the row says where they come from: " .. tostring(S.top().text))
S.shot("2c_missing")
UIManager:close(S.top())
S.settle()
S.tap("Cast")
names = rows()
S.check(names:find("Joss Fenn", 1, true) and names:find("= Books 1, 3", 1, true) and names:find("Mara Quay", 1, true)
    and names:find("= Book 1", 1, true), "one both know, and one the deleted volume alone knew: " .. names)
S.shot("2d_cast")
local function openRow(head)
    for _idx, it in ipairs(page._menu.item_table) do
        if it.text:find(head, 1, true) == 1 then it.callback() S.settle() return UIManager:forceRePaint() end
    end
end
openRow("Mara Quay")
local text = page._window and page._window.text or ""
S.check(text:find("Harbor Tales 1 (kept by the other books)", 1, true) and text:find("Reads the tide", 1, true),
    "her page says it over the text")
S.check(not S.find("Open in"), "and offers no X-Ray to open: the volume's is gone, and no other book has an entry for her")
S.shot("2e_mara")
page._window:onClose()
S.settle()
openRow("Joss Fenn")
S.check(S.find("Open in Harbor Tales 3's X-Ray") and not S.find("Open in a book's X-Ray"),
    "one the third knows too: its X-Ray alone is offered")
text = page._window.text
S.check(text:find("Learns to row", 1, true) and text:find("Rows the mail across", 1, true), "with what both say")
S.closeAll()
-- (a group of which nothing is there: said, not that no X-Ray was made)
local gone = BookGroups.create("Gone")
BookGroups.setKind(gone.id, "project")
BookGroups.addBooks(gone.id, { one, two })
page.show({ group_id = gone.id, plugin = S.plugin, ui = S.plugin.ui })
S.settle()
local said = tostring(S.top().text)
S.check(not page._menu and said:find("not on the device", 1, true), "a group whose every file is gone says that: " .. said)
S.closeAll()
BookGroups.remove(gone.id)

-- ── 2. what the volume gave ─────────────────────────────────────────────────
require("koassistant.xray.xray_merge").refreshCarried(three)
S.settle(4)
S.check(carried() ~= nil, "what the first volume's X-Ray gave stays with the third")

-- ── 3. the question ─────────────────────────────────────────────────────────
S.open(three)
S.settle(6)
UIManager:forceRePaint()
S.check(S.find("Choose where it is…") and S.find("Remove its settings") and S.find("Not now"),
    "the next book that is opened brings the question")
S.shot("3_question")
S.tap("Not now")
S.check(FolderSettings.count(DIR) == 1, "Not now keeps the settings")
S.close()
S.open(three)
S.settle(6)
S.check(not S.find("Remove its settings"), "and it does not come by itself again")

-- ── 4. the list of folders ──────────────────────────────────────────────────
FolderUI.showList({ plugin = S.plugin, ui = S.ui })
S.settle()
S.shot("4_list")
S.tap("Harbor Tales (not there now)")
S.tap("Remove its settings")
S.check(FolderSettings.count(DIR) == 0 and not S.find("Harbor Tales (not there now)"), "removed from there, and off the list")
S.closeAll()

-- ── 5. the group ────────────────────────────────────────────────────────────
hub()
local before = lfs.attributes(three, "size")
GroupPage._menu.onLeftButtonTap()
S.settle()
S.tap("Delete group…")
S.shot("5_delete_group")
S.tap({ "^Delete" })
S.settle(4)
S.check(BookGroups.byId(group.id) == nil and lfs.attributes(three, "size") == before
    and ActionCache.getXrayCache(three) ~= nil, "the group is gone, the book that is left has its file and its X-Ray")
S.check(carried() ~= nil, "and it still knows what the deleted volume had told it")
S.closeAll()

S.finish()
