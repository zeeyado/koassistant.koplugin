-- Notebooks in a backup (koassistant/chat/notebook.lua: all, bring, bringKept,
-- remove; B1127):
--   * a backup's notebook comes to its book here, in the place and the form
--     notebooks have on this device; merged, it is one with the notes of both,
--     under this device's own lines at its top (how two become one:
--     test_notebook_join.lua)
--   * a file that only has the name of the book's notebook (made by hand, or
--     for a book that is gone) loses nothing, and counts as one that was there:
--     a restore that fails, or is taken back, never deletes it
-- Real files in a scratch folder. The whole way, on two devices:
-- tests/scenarios/s76_backups.lua.
--
-- Run: lua tests/unit/test_notebook_backup.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
setupPaths()
require("mock_koreader")

local NAMES = { "docsettings", "datastorage", "koassistant.storage.doc_settings", "koassistant.chat.notebook" }
local saved, saved_settings = {}, _G.G_reader_settings
for _idx, name in ipairs(NAMES) do saved[name] = package.loaded[name] end

local ROOT = os.tmpname()
os.remove(ROOT)
ROOT = ROOT .. "_notebook_backup"
local BOOKS, VAULT, DATA = ROOT .. "/books", ROOT .. "/vault", ROOT .. "/data"
for _idx, dir in ipairs({ BOOKS, VAULT, DATA }) do os.execute("mkdir -p '" .. dir .. "'") end
local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end
local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local grs = {}
_G.G_reader_settings = {
    readSetting = function(_self, key, default)
        if grs[key] == nil then grs[key] = default end
        return grs[key]
    end,
    saveSetting = function(_self, key, value) grs[key] = value end,
    flush = function() end,
}
local stores = {}
local function storeFor(path)
    stores[path] = stores[path] or { data = {} }
    local data = stores[path].data
    return {
        readSetting = function(_self, key) return data[key] end,
        saveSetting = function(_self, key, value) data[key] = value end,
        flush = function() end, close = function() end,
    }
end
package.loaded["docsettings"] = {
    open = function(_self, path) return storeFor(path) end,
    getSidecarDir = function(_self, path) return (path:gsub("%.epub$", ".sdr")) end,
    isHashLocationEnabled = function() return false end,
}
package.loaded["datastorage"] = { getDataDir = function() return DATA end, getSettingsDir = function() return DATA end }
package.loaded["koassistant.storage.doc_settings"] = {
    resolve = storeFor, overlayCustomProps = function(raw) return raw end,
}
local util_mod = package.loaded["util"]
if not util_mod then util_mod = {}; package.loaded["util"] = util_mod end
local saved_makePath = util_mod.makePath
util_mod.makePath = function(dir) os.execute("mkdir -p '" .. dir .. "'") end
package.loaded["koassistant.chat.notebook"] = nil
local Notebook = require("koassistant.chat.notebook")
local TestRunner = require("test_runner"):new()

print("")
print("  [notebooks in a backup]")

-- A device with this place for its notebooks and nothing else yet
local function device(location)
    grs = { features = { notebook_save_location = location, notebook_custom_path = VAULT } }
    stores = {}
    os.execute("rm -rf '" .. VAULT .. "' '" .. DATA .. "' '" .. BOOKS .. "'")
    os.execute("mkdir -p '" .. VAULT .. "' '" .. DATA .. "' '" .. BOOKS .. "'")
end
local function book(name, title)
    local path = BOOKS .. "/" .. name .. ".epub"
    write(path, "book")
    storeFor(path):saveSetting("doc_props", { title = title or name, authors = "A. Writer" })
    return path
end
local function entry(text) return "**" .. text .. "**\n\nWhat was said of " .. text .. ".\n\n---\n\n" end
local function notebook(title, ...) return "# Notebook: " .. title .. "\n\n---\n\n" .. table.concat({ ... }) end
-- As another device has it, in a folder for notebooks
local function theirs(title, extra, ...)
    return '---\ntitle: "' .. title .. '"\nauthor: "A. Writer"\nbook_path: "/there/' .. title .. '.epub"\n' .. extra
        .. "---\n" .. notebook(title, ...)
end
-- @return boolean, table what was said before the file was written: { file, made }
local function bring(path, text, merge)
    local told
    local ok = Notebook.bring(path, text, merge, function(file, made) told = { file = file, made = made, text = read(file) } end)
    return ok, told
end

TestRunner:test("merged: the entries of both, one that both have once, whatever stands at the top", function()
    device("sidecar")
    local path = book("ferry", "The Ferry")
    local file = BOOKS .. "/ferry.sdr/koassistant_notebook.md"
    os.execute("mkdir -p '" .. BOOKS .. "/ferry.sdr'")
    local function merged(mine, other)
        write(file, mine)
        assert(bring(path, other, true))
        return read(file)
    end
    local mine, other = notebook("T", entry("One"), entry("Mine")), notebook("T", entry("One"), entry("Theirs"))
    TestRunner:assertEqual(merged(mine, other), notebook("T", entry("One"), entry("Mine"), entry("Theirs")))
    TestRunner:assertEqual(merged(mine, notebook("T", entry("One"))), mine, "nothing new: byte for byte as it was")
    local more = notebook("T", entry("One"), entry("Mine"), entry("Later"))
    TestRunner:assertEqual(merged(mine, more), more, "one that has all of it and more")
    TestRunner:assertEqual(merged(notebook("T"), other), other, "nothing was written into this one")
    TestRunner:assertEqual(merged("", other), other)
    TestRunner:assertEqual(merged(mine, notebook("Another title", entry("Theirs"))),
        notebook("T", entry("One"), entry("Mine"), entry("Theirs")), "its own title stays, and is there once")
    TestRunner:assertEqual(merged("# My own\n\nNo rule at its end", notebook("T", entry("Theirs"))),
        "# My own\n\nNo rule at its end\n\n---\n\n" .. entry("Theirs"))
    -- (part of a line is no entry that is there)
    TestRunner:assertEqual(merged("I read One and more\n", "One\n"), "I read One and more\n\n---\n\nOne\n")
end)

TestRunner:test("a book without one gets it, under its own path here, with the reader's own properties", function()
    device("custom")
    local path = book("ferry", "The Ferry")
    local ok, told = bring(path, theirs("The Ferry", "tags: [tides]\n", entry("Theirs")), true)
    local file = VAULT .. "/A. Writer \u{2014} The Ferry.md"
    TestRunner:assertTrue(ok and told.made and told.file == file, "made, and the caller knows")
    local text = read(file)
    TestRunner:assertTrue(text:find('book_path: "' .. path .. '"', 1, true) and not text:find("/there/", 1, true), "its path is the one here")
    TestRunner:assertTrue(text:find("tags: [tides]", 1, true) ~= nil, "what the reader wrote into the head came along")
    TestRunner:assertEqual(Notebook.read(path), notebook("The Ferry", entry("Theirs")))
    TestRunner:assertEqual(grs.koassistant_notebook_index[path].filename, "A. Writer \u{2014} The Ferry.md", "it is in the list")
end)

TestRunner:test("its own notebook: joined, or as the backup has it", function()
    device("custom")
    local path = book("ferry", "The Ferry")
    assert(Notebook.addEntry(path, entry("Mine")))
    local other = theirs("The Ferry", "", entry("Theirs"))
    local ok, told = bring(path, other, true)
    TestRunner:assertTrue(ok and not told.made and told.text:find("Mine", 1, true), "told before it is written")
    TestRunner:assertEqual(Notebook.read(path), notebook("The Ferry", entry("Mine"), entry("Theirs")))
    ok = bring(path, other, false)
    TestRunner:assertTrue(ok)
    TestRunner:assertEqual(Notebook.read(path), notebook("The Ferry", entry("Theirs")), "Replace")
end)

TestRunner:test("beside the book there is no head", function()
    device("sidecar")
    local path = book("ferry", "The Ferry")
    TestRunner:assertTrue((bring(path, theirs("The Ferry", "tags: [tides]\n", entry("Theirs")), true)))
    TestRunner:assertEqual(read(BOOKS .. "/ferry.sdr/koassistant_notebook.md"), notebook("The Ferry", entry("Theirs")))
end)

TestRunner:test("a file made by hand that has the notebook's name: nothing of it goes, and it was there", function()
    device("custom")
    local path = book("ferry", "The Ferry")
    local file = VAULT .. "/A. Writer \u{2014} The Ferry.md"
    write(file, "# My own words\n")
    -- (a restore point notes it as what was there, not as nothing)
    TestRunner:assertEqual(Notebook.all({ [path] = true }).books[path], "# My own words\n")
    TestRunner:assertEqual(Notebook.all().books[path], nil, "an ordinary backup has the notebooks alone")
    local ok, told = bring(path, theirs("The Ferry", "", entry("Theirs")), false)
    TestRunner:assertTrue(ok and told.file == file and not told.made and told.text == "# My own words\n", "Replace, and it is told to be there")
    TestRunner:assertTrue(read(file):find("# My own words", 1, true) and read(file):find("Theirs", 1, true) and true)
    -- the way back: now it is the book's own, and has the words it had
    ok = bring(path, "# My own words\n", false)
    TestRunner:assertTrue(ok)
    TestRunner:assertEqual(read(file), "# My own words\n")
end)

TestRunner:test("a link to a file that is gone, and one with the notebook's name is there", function()
    device("custom")
    local path = book("ferry", "The Ferry")
    grs.koassistant_notebook_index = { [path] = { filename = "Renamed.md", size = 1, modified = 1 } }
    storeFor(path):saveSetting("koassistant_notebook_ref", { filename = "Renamed.md", created = 1 })
    local file = VAULT .. "/A. Writer \u{2014} The Ferry.md"
    write(file, "# My own words\n")
    local ok, told = bring(path, theirs("The Ferry", "", entry("Theirs")), false)
    TestRunner:assertTrue(ok and told.file == file and not told.made, "a restore that fails puts it back, never deletes it")
    TestRunner:assertTrue(read(file):find("# My own words", 1, true) and Notebook.read(path):find("Theirs", 1, true) and true)
    -- with nothing there it is made anew
    device("custom")
    path = book("ferry", "The Ferry")
    grs.koassistant_notebook_index = { [path] = { filename = "Renamed.md", size = 1, modified = 1 } }
    ok, told = bring(path, theirs("The Ferry", "", entry("Theirs")), false)
    TestRunner:assertTrue(ok and told.file == file and told.made)
    TestRunner:assertEqual(Notebook.read(path), notebook("The Ferry", entry("Theirs")))
end)

TestRunner:test("another book's notebook of that name stays that book's", function()
    device("custom")
    local one, two = book("one", "The Ferry"), book("two", "The Ferry")
    assert(Notebook.addEntry(one, entry("Of the first")))
    local ok, told = bring(two, theirs("The Ferry", "", entry("Of the second")), false)
    TestRunner:assertTrue(ok and told.made and told.file == VAULT .. "/A. Writer \u{2014} The Ferry (2).md")
    TestRunner:assertEqual(Notebook.read(one), notebook("The Ferry", entry("Of the first")))
    TestRunner:assertEqual(Notebook.read(two), notebook("The Ferry", entry("Of the second")))
end)

TestRunner:test("one that cannot be written is said, and the old one is whole", function()
    device("custom")
    local path = book("ferry", "The Ferry")
    assert(Notebook.addEntry(path, entry("Mine")))
    local open = io.open
    io.open = function(p, mode) -- luacheck: ignore 122
        if mode == "w" then return nil, "no space" end
        return open(p, mode)
    end
    local ok = bring(path, theirs("The Ferry", "", entry("Theirs")), true)
    io.open = open -- luacheck: ignore 122
    TestRunner:assertFalse(ok)
    TestRunner:assertEqual(Notebook.read(path), notebook("The Ferry", entry("Mine")))
end)

TestRunner:test("the notebook of a book that is gone goes to the others of its kind, beside one of its name", function()
    device("sidecar")
    local text, kept = theirs("Gone", "", entry("Kept")), DATA .. "/koassistant_notebooks"
    local told = {}
    local function before(file) told[#told + 1] = file end
    TestRunner:assertTrue(Notebook.bringKept("Gone.md", text, before))
    TestRunner:assertTrue(Notebook.bringKept("Gone.md", text, before), "there already")
    TestRunner:assertTrue(Notebook.bringKept("../../Gone.md", text .. "More.\n", before), "a name is no way out of the folder")
    TestRunner:assertEqual(table.concat(told, " "), kept .. "/Gone.md " .. kept .. "/Gone (2).md")
    TestRunner:assertEqual(read(kept .. "/Gone.md"), text)
    TestRunner:assertEqual(read(kept .. "/Gone (2).md"), text .. "More.\n")
    TestRunner:assertEqual(Notebook.all().kept["Gone (2).md"], text .. "More.\n", "the next backup has them")
end)

TestRunner:test("deleted: the file, the way to it, and its row in the list", function()
    device("central")
    local path = book("ferry", "The Ferry")
    assert(Notebook.addEntry(path, entry("Mine")))
    local file = Notebook.getPath(path)
    TestRunner:assertTrue(read(file) and grs.koassistant_notebook_index[path] and true)
    Notebook.remove(path)
    TestRunner:assertEqual(read(file), nil)
    TestRunner:assertEqual(grs.koassistant_notebook_index[path], nil)
    TestRunner:assertEqual(storeFor(path):readSetting("koassistant_notebook_ref"), nil)
    TestRunner:assertFalse(Notebook.exists(path))
end)

os.execute("rm -rf '" .. ROOT .. "'")
util_mod.makePath = saved_makePath
_G.G_reader_settings = saved_settings
for _idx, name in ipairs(NAMES) do package.loaded[name] = saved[name] end

return TestRunner:summary()
