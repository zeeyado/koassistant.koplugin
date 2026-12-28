--[[
A notebook's window is named after the book, by the title every list of ours has
(B1175): the open book's, a closed book's, the title a reader gave it in KOReader's
Book information; a book without a title goes by its file's name.
Run: sh tests/scenarios/run.sh <scratch dir> s93_notebook_window
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Notebook = require("koassistant.chat.notebook")
S.shippedSettings()

local function book(name, title)
    return S.makeEpub(S.BOOKS, name, title, { "<h1>One</h1><p>The lamp burns all night, and nobody asks who fills it.</p>" })
end
local open, closed, bare = book("lamp_v2_final", "The Lamp"), book("ferry-1912-scan", "The Ferry"), book("a_book_without_one", "")

--- The title of the notebook's window, opened as every door opens it
local function titleOf(path)
    S.closeAll()
    assert(Notebook.addEntry(path, "The stairs are counted twice.\n"))
    S.plugin:openNotebookForFile(path)
    S.settle(1)
    return tostring(S.top() and S.top().title)
end

S.open("lamp_v2_final")
local got = titleOf(open)
S.check(got == "Notebook - The Lamp", "the open book's notebook: " .. got)
S.shot("open_book")
got = titleOf(closed)
S.check(got == "Notebook - The Ferry", "a closed book's: " .. got)
got = titleOf(bare)
S.check(got == "Notebook - a_book_without_one", "a book without a title goes by its file's name: " .. got)
S.closeAll()
S.close()

S.fileManager(S.BOOKS)
local own = require("docsettings").openSettingsFile(closed)
own:saveSetting("custom_props", { title = "The Last Ferry" })
own:flushCustomMetadata(closed)
got = titleOf(closed)
S.check(got == "Notebook - The Last Ferry", "the title a reader gave it counts, in the file browser too: " .. got)
S.closeAll()
S.finish()
