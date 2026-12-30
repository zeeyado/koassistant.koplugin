-- B105, a group made from a series, an author or a keyword of the books' own
-- metadata, in KOReader's own file browser and reader: the list of what there
-- is, read from real files in child processes (EPUBs, a PDF, a file that is no
-- book), the group and the order of its volumes, a volume that comes later, a
-- series corrected in KOReader's Book information, a keyword's books beside the
-- series and in sync too (B1200), the open book's own series,
-- another place to look in, and what a first look over three hundred books
-- costs, with a stop in its middle.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local BookDetails = require("koassistant.books.book_details")
local BookGroups = require("koassistant.books.book_groups")
local GroupPage = require("koassistant.books.group_page")
local GroupsUI = require("koassistant.books.book_groups_ui")
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local UIManager = S.UIManager
S.allowForks()

local LIB = S.BOOKS .. "/Library"
local function volume(dir, name, more)
    return S.makeEpub(dir, name, name, { "<h1>" .. name .. "</h1><p>Once upon a time.</p>" }, nil, more)
end
local function groupNamed(name)
    for _idx, g in ipairs(BookGroups.all()) do
        if g.name == name then return g end
    end
end
-- the group's books by name, in order
local function books(id)
    local names = {}
    for _idx, p in ipairs(BookGroups.byId(id).books) do names[#names + 1] = p:match("([^/]+)%.%w+$") end
    return table.concat(names, ", ")
end
local function rowOf(menu, head)
    for _idx, it in ipairs(menu and menu.item_table or {}) do
        if it.text:find(head, 1, true) then return it end
    end
end
-- the page of values, once the books were read
local function values(button)
    S.tap(button)
    S.waitFor(function() return GroupPage._values_menu ~= nil end, 60)
    UIManager:forceRePaint()
    return GroupPage._values_menu
end
local function count(menu, head) return rowOf(menu, head) and rowOf(menu, head).mandatory end

local salt = volume(LIB .. "/Vane", "Salt", { series = "The Long Sea", series_index = 2, authors = { "Ann Vane" }, keywords = { "sea", "islands", "Море" } })
volume(LIB .. "/Vane", "Foam", { series = "The Long Sea", series_index = 1, authors = { "Ann Vane" }, keywords = { "Sea", "море" } })
volume(LIB .. "/Vane/Later", "Brine", { series = "The long sea", series_index = 10, authors = { "Ann Vane" } })
local lamps = volume(LIB .. "/Orr", "Lamps", { series = "Lamps", series_index = 1, authors = { "Cai Orr", "Ann Vane" }, keywords = { "light" } })
PagedBooks.pdf(LIB .. "/Tolls.pdf", { title = "Tolls", author = "Cai Orr", keywords = "tolls, sea; not this",
    pages = { { "A page about tolls." } } })
for name, text in pairs({ ["broken.epub"] = "not a book", ["cover.jpg"] = "not a picture" }) do
    local f = assert(io.open(LIB .. "/" .. name, "wb"))
    f:write(text)
    f:close()
end
G_reader_settings:saveSetting("home_dir", LIB)

-- ── the list, and a group made from it ──────────────────────────────────────
S.fileManager(LIB)
GroupPage.showList({ plugin = S.plugin, ui = S.plugin.ui })
S.settle()
S.tap("New group from series, author or keyword…")
S.check(S.find("Look in: Home folder ▾"), "the window says where it looks")
S.shot("1_window")
local page = values("Series…")
S.check(page and page.title == "Series (2)", "two series: " .. tostring(page and page.title))
S.check(count(page, "The Long Sea") == "3 books", "written in two ways, it is one: " .. tostring(count(page, "The Long Sea")))
S.check(rowOf(page, "In one book each") and rowOf(page, "Lamps"), "what one book names stands under its heading")
S.shot("2_series")
S.tap("The Long Sea")
S.check(S.find("Save"), "the name is asked")
S.shot("3_name")
S.tap("Save")
S.settle()
local group = groupNamed("The Long Sea")
S.check(group and books(group.id) == "Foam, Salt, Brine", "by their numbers, ten after two: " .. (group and books(group.id) or "none"))
S.check(BookGroups.kindOf(group) == BookGroups.KIND_SERIES, "a Series, unasked")
S.check(GroupPage._values_menu == nil and S.top() == GroupPage._menu, "its hub is up and the list is gone")
S.check(rowOf(GroupPage._menu, 'In sync with the series "The Long Sea"'), "with the row that says what it goes by")
S.shot("4_hub")

-- ── a volume that comes later, and a series corrected in KOReader ────────────
S.closeAll()
volume(LIB .. "/Vane", "Tide", { series = "The Long Sea", series_index = 5, authors = { "Ann Vane" } })
local function hub()
    GroupPage.show({ group_id = group.id, plugin = S.plugin, ui = S.plugin.ui, front = true })
end
hub()
S.check(S.waitFor(function() return #BookGroups.byId(group.id).books == 4 end, 30), "the hub's own look lets it in")
S.settle()
UIManager:forceRePaint()
S.check(books(group.id) == "Foam, Salt, Tide, Brine", "at the place its number gives it: " .. books(group.id))
S.check(rowOf(GroupPage._menu, "3. Tide") and rowOf(GroupPage._menu, "3. Tide").mandatory == "new", "marked as new")
S.shot("5_hub_new")
S.closeAll()
local info = S.plugin.ui.bookinfo
info:show(salt)
info:setCustomMetadata(salt, info:getDocProps(salt), "series", "Another Sea")
info.kvp_widget:onClose()
S.settle()
S.check(BookDetails.of(salt) == nil, "corrected in Book information: it is read again")
hub()
S.waitFor(function()
    UIManager:forceRePaint()
    return count(GroupPage._menu, "Salt") ~= nil
end, 30)
S.check(count(GroupPage._menu, "Salt") == "not in the series", "and the hub says that it is not of the series any more")
S.check(count(GroupPage._menu, "Foam") == nil, "the others say nothing")
S.shot("6_hub_corrected")

-- ── the popup, and another place ────────────────────────────────────────────
S.tap({ "^In sync with the series" })
S.shot("7_list")
S.tap("Series: The Long Sea…")
S.shot("7b_series")
S.tap("Look in: Home folder ▾")
S.shot("8_places")
S.closeAll()

-- ── a keyword's books into the same group ───────────────────────────────────
hub()
S.settle(4)
UIManager:forceRePaint()
S.tap("Add from series, author or keyword…")
S.shot("8b_add_window")
page = values("Keywords…")
S.tap("light")
S.check(S.find("Add all (1)"), "the question names one book")
S.shot("8c_question")
for _idx, holder in ipairs(S.top()._added_widgets) do
    local box = holder.onTapCheckButton and holder or holder[1]
    S.check(box.text == "Keep in sync with this keyword: new books join by themselves" and not box.checked,
        "in sync is a tick, not set: the group has books")
    box:onTapCheckButton()
end
S.tap("Add all (1)")
S.settle(4)
UIManager:forceRePaint()
S.check(books(group.id) == "Foam, Salt, Tide, Brine, Lamps", "it joined at the end: " .. books(group.id))
S.check(GroupPage._values_menu == nil and rowOf(GroupPage._menu, "In sync with: The Long Sea, light…"), "the hub names both")
S.shot("8d_hub_both")
S.closeAll()
volume(LIB .. "/Orr", "Wicks", { series = "Lamps", series_index = 2, authors = { "Cai Orr" }, keywords = { "Light" } })
volume(LIB .. "/Vane", "Spray", { series = "The Long Sea", series_index = 7, authors = { "Ann Vane" }, keywords = { "light" } })
hub()
S.check(S.waitFor(function() return #BookGroups.byId(group.id).books == 7 end, 30), "what either names joins")
S.check(books(group.id) == "Foam, Salt, Tide, Spray, Brine, Lamps, Wicks", "a volume at its place, another at the end: " .. books(group.id))
S.closeAll()

-- ── authors and keywords ────────────────────────────────────────────────────
GroupsUI.newGroupFromDetailsFlow({ plugin = S.plugin, ui = S.plugin.ui })
S.settle()
page = values("Authors…")
S.check(count(page, "Ann Vane") == "6 books" and count(page, "Cai Orr") == "3 books",
    "a book of two authors counts for both: " .. tostring(count(page, "Ann Vane")) .. ", " .. tostring(count(page, "Cai Orr")))
page:onClose()
S.settle()
page = values("Keywords…")
S.check(rowOf(page, "tolls, sea") and rowOf(page, "not this"), "a PDF's line of keywords is taken apart at its semicolon")
S.check(count(page, "ea") == "2 books", "a keyword with a small and a capital letter is one")
S.check(count(page, "Море") == "2 books", "in another script too: " .. tostring(count(page, "Море")))
S.shot("9_keywords")
S.closeAll()

-- ── the open book's own series ──────────────────────────────────────────────
S.closeFileManager()
S.open(lamps)
GroupPage.showList({ plugin = S.plugin, ui = S.ui })
S.settle()
S.tap('New group from series "Lamps"…')
S.shot("10_known_series")
S.tap("Find its books")
S.waitFor(function() return S.find("Save") end, 30)
S.tap("Save")
S.settle()
local second = groupNamed("Lamps")
S.check(second and books(second.id) == "Lamps, Wicks", "its two books: " .. (second and books(second.id) or "none"))
S.closeAll()
GroupPage.showList({ plugin = S.plugin, ui = S.ui })
S.settle()
S.check(not S.find('New group from series "Lamps"…'), "it has a group now: nothing more to suggest")
S.closeAll()
S.close()

-- ── three hundred books nobody opened yet, with a stop in the middle ─────────
local BIG = S.BOOKS .. "/Big"
local f = assert(io.open(salt, "rb"))
local bytes = f:read("*a")
f:close()
os.execute(string.format("mkdir -p %q", BIG))
local paths = {}
for i = 1, 300 do
    paths[i] = string.format("%s/Copy %03d.epub", BIG, i)
    local copy = assert(io.open(paths[i], "wb"))
    copy:write(bytes)
    copy:close()
end
G_reader_settings:saveSetting("home_dir", BIG)
S.fileManager(BIG)
local GroupSync = require("koassistant.books.group_sync")
local host = { plugin = S.plugin, ui = S.plugin.ui }
local time = require("ui/time")
GroupsUI.newGroupFromDetailsFlow(host)
S.settle()
local started = time.now()
S.tap("Series…")
local message = S.top()
S.check(message and message.text and message.text:find("Reading the metadata of your books", 1, true), "it says what it is at")
S.shot("11_reading")
local function known()
    local n = 0
    for _idx, path in ipairs(paths) do n = n + (BookDetails.of(path) and 1 or 0) end
    return n
end
S.waitFor(function() return known() > 0 end, 60)
local first = known()
S.shot("12_reading_on")
message:onTapClose()
S.waitFor(function() return GroupPage._values_menu ~= nil end, 30)
page = GroupPage._values_menu
S.note(string.format("the first %d books in %.1f s, the waits of this scenario included", first, time.to_ms(time.since(started)) / 1000))
S.check(first < 300 and rowOf(page, (300 - known()) .. " book(s) are not read yet"), "stopped: what is left is named: "
    .. tostring(page and page.item_table[1].text))
UIManager:forceRePaint()
S.shot("13_stopped")
page.item_table[1].callback()
S.waitFor(function() return known() == 300 end, 60)
S.settle(4)
UIManager:forceRePaint()
S.check(count(page, "The Long Sea") == "300 books", "a tap reads the rest: " .. tostring(count(page, "The Long Sea")))
S.closeAll()
started = time.now()
local again
GroupSync.read({ path = BIG }, host, {}, function(list, state, left) again = { list, state, left } end)
S.waitFor(function() return again end, 30)
S.check(again and #again[1] == 300 and again[3] == 0, "a second look reads no file")
S.note(string.format("a second look over them: %.1f s", time.to_ms(time.since(started)) / 1000))
S.finish()
