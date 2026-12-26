-- Wiki shots for the Book Settings and Book Hub page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })
local BookSettings = require("koassistant.books.book_settings")

-- A book with two values of its own
S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose(12)
local ds = W.bookDS()
ds:saveSetting(BookSettings.KEY_BACKGROUND, "Reading this aloud with my niece: keep explanations light.")
ds:saveSetting(BookSettings.KEY_QUIZ, false)
BookSettings.show({ plugin = S.plugin, ui = S.ui })
S.settle()
S.note("book settings:", table.concat(S.texts(), " | "))
S.wiki("book-settings-main.png")
S.closeAll()

-- A grouped book: one value follows the group, two are its own (three customized)
if S.SHOTS then
    local books = W.seriesBooks()
    local g = W.group(S.SHOTS.series_name or "Series", "series", books)
    require("koassistant.books.book_groups").setSetting(g.id, BookSettings.KEY_SPOILER_FREE, false)
    require("koassistant.books.group_settings").apply(g.id, { BookSettings.KEY_SPOILER_FREE })
    S.open(books[2])
    W.prose(10)
    local ds2 = W.bookDS()
    ds2:saveSetting(BookSettings.KEY_BACKGROUND, "The second book; I read the first one last month.")
    ds2:saveSetting(BookSettings.KEY_XRAY_CATEGORIES, "people,places")
    BookSettings.show({ plugin = S.plugin, ui = S.ui })
    S.settle()
    S.note("grouped book settings:", table.concat(S.texts(), " | "))
    S.wiki("book_settings.png")
    S.closeAll()
end

-- A folder of papers with settings of its own: what a long press on it offers,
-- and the screen
local FolderSettings = require("koassistant.books.folder_settings")
local lfs = require("libs/libkoreader-lfs")
local shelf = S.RUN .. "/shelf"
lfs.mkdir(shelf)
for name, files in pairs({ Articles = 14, Novels = 31, Papers = 26, ["Travel guides"] = 5 }) do
    lfs.mkdir(shelf .. "/" .. name)
    -- (empty files: the browser counts them, nothing opens one)
    for n = 1, files do assert(io.open(shelf .. "/" .. name .. "/" .. n .. ".pdf", "w")):close() end
end
local papers = FolderSettings.realOf(shelf .. "/Papers")
FolderSettings.set(papers, { [BookSettings.KEY_TYPE] = "paper", [BookSettings.KEY_RESPONSE_LANG] = "Deutsch",
    [BookSettings.KEY_BACKGROUND] = "For my thesis: compare the methods." })
local fm = S.fileManager(shelf)
fm.file_chooser:showFileDialog({ path = papers, is_file = false, text = "Papers/" })
S.settle()
S.note("a folder's long press:", table.concat(S.texts(), " | "))
S.wiki("folder-long-press.png")
S.tap({ "^Folder Settings" })
S.settle()
S.note("the folder's settings:", table.concat(S.texts(), " | "))
S.wiki("folder-settings.png")
S.closeAll()

S.finish()
