-- What the books say of themselves (koassistant/books/book_details.lua, B105):
-- what is kept and when it no longer counts, the words of a series, an author
-- or a keyword, a volume's place among the others, and the reading of a whole
-- place in child processes: turns, a stop, a file that ends its process.
--
-- The files, KOReader's Book information and the child processes stand in as
-- tables and as plain calls; the rest is the real code.
--
-- Run: lua tests/unit/test_book_details.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    setupPaths = function() return plugin_dir end
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

-- ------------------------------------------------------------------ stand-ins
-- One Lua process runs every test file: everything replaced here goes back.
local saved = {}
local function stub(name, value)
    saved[#saved + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end

-- { [path] = { time, size } }
local files = {}
stub("libs/libkoreader-lfs", { attributes = function(path, what)
    local file = files[path]
    if not file then return nil end
    if what == "mode" then return "file" end
    return { mode = "file", modification = file.time, size = file.size }
end })
-- (what the file name order's module asks for at load)
for _idx, name in ipairs({ "docsettings", "document/documentregistry", "readhistory", "ui/widget/menu" }) do
    if not package.loaded[name] then stub(name, {}) end
end
for _idx, name in ipairs({ "koassistant.books.book_details", "koassistant.books.book_groups",
    "koassistant.ui.book_picker", "koassistant.storage.doc_settings" }) do
    stub(name, nil)
end
local BookDetails = require("koassistant.books.book_details")

local UIManager = require("ui/uimanager")
local saved_scheduleIn = rawget(UIManager, "scheduleIn")
local later = {}
UIManager.scheduleIn = function(_um, _s, fn) later[#later + 1] = fn end
-- What was put off, `most` steps of it at most
local function runLater(most)
    for _step = 1, most or 10000 do
        if #later == 0 then return end
        table.remove(later, 1)()
    end
    if not most then error("something puts itself off for ever") end
end

-- A child process as a plain call. `ended_by` = files that take their process
-- down: it is over then, without an answer
local Waiting = require("koassistant.ui.waiting")
local saved_child = Waiting.child
local children, no_process, stopped, ended_by, cleaned = 0, false, 0, {}, 0
Waiting.child = function(task)
    if no_process then return nil end
    children = children + 1
    local real = collectgarbage
    local ok, results = pcall(function() return table.pack(task()) end)
    _G.collectgarbage = real
    return { ended = function() return true end, results = ok and results or nil,
        stop = function() stopped = stopped + 1 end }
end

local says, asked  -- { [path] = KOReader's details }, how often each file was opened
local covers = {}  -- what its cover browser put down of a book, asked before the file
local ui = { coverbrowser = true }
ui.bookinfo = { ui = ui,
    getDocProps = function(self, path, _props, cheap)
        if self.ui.coverbrowser and covers[path] then
            local entry = { display_title = path }
            for key, value in pairs(covers[path]) do entry[key] = value end
            return entry
        end
        if cheap then return says[path] and says[path].known and says[path] or {} end
        asked[path] = (asked[path] or 0) + 1
        if ended_by[path] then error("the process ends here") end
        -- (KOReader cleans its memory twice before it opens a file)
        if collectgarbage() ~= 0 then cleaned = cleaned + 1 end
        if collectgarbage("count") <= 0 then error("only the cleaning is left out") end
        return says[path]
    end,
}

local mem, flushes
local function fresh()
    files, says, asked, later, ended_by, mem, covers = {}, {}, {}, {}, {}, {}, {}
    children, no_process, stopped, flushes, cleaned = 0, false, 0, 0, 0
    BookDetails._setStoreForTests({
        readSetting = function(_self, key) return mem[key] end,
        saveSetting = function(_self, key, value) mem[key] = value end,
        flush = function() flushes = flushes + 1 end,
    })
end
local function put(path, props)
    files[path] = { time = 1000000, size = 100 }
    says[path] = props or {}
end
-- Read these files as a place's list; what done() was called with
local function read(paths, opts, state)
    local got
    BookDetails.read(function() return paths, state or "here" end,
        { ui = ui, still = opts and opts.still, progress = opts and opts.progress, folder = opts and opts.folder },
        function(...) got = table.pack(...) end)
    runLater()
    return got
end
local function opened()
    local n = 0
    for _path, times in pairs(asked) do n = n + times end
    return n
end
local function names(paths)
    local out = {}
    for i, path in ipairs(paths) do out[i] = path:match("([^/]+)%.%w+$") or path end
    return table.concat(out, " ")
end

local function test(name, fn)
    TestRunner:test(name, function()
        fresh()
        fn()
    end)
end
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end
local function ok(value, msg) TestRunner:assertTrue(value, msg) end

print("Running: test_book_details")
print("")
print("  [what is kept, and when it counts]")

test("a file that changed is read again; one that is not there keeps what it had", function()
    put("/b/One.epub", { authors = "Ann" })
    read({ "/b/One.epub" })
    eq(BookDetails.of("/b/One.epub").authors, "Ann")
    files["/b/One.epub"].size = 101
    eq(BookDetails.of("/b/One.epub"), nil, "another size")
    files["/b/One.epub"] = { time = 1000007, size = 100 }
    eq(BookDetails.of("/b/One.epub"), nil, "written seven seconds later")
    files["/b/One.epub"] = nil
    eq(BookDetails.of("/b/One.epub").authors, "Ann", "its card may be out")
    eq(BookDetails.of("/b/Two.epub"), nil, "never read")
end)

test("a card in another time zone is the same card", function()
    put("/b/One.epub", { authors = "Ann" })
    read({ "/b/One.epub" })
    for _idx, hours in ipairs({ 1, -8, 5.75 }) do
        files["/b/One.epub"].time = 1000000 + hours * 3600
        ok(BookDetails.of("/b/One.epub"), hours .. " hours")
    end
end)

test("changed in KOReader: read again; a folder moved in KOReader: nothing is read twice", function()
    put("/b/One.epub", { authors = "Ann" })
    put("/b/sub/Two.epub", { authors = "Ben" })
    read({ "/b/One.epub", "/b/sub/Two.epub" })
    BookDetails.forget("/b/One.epub")
    eq(BookDetails.of("/b/One.epub"), nil)
    files["/c/Two.epub"], files["/b/sub/Two.epub"] = files["/b/sub/Two.epub"], nil
    BookDetails.updateForFolderMove("/b/sub", "/c")
    eq(BookDetails.of("/c/Two.epub").authors, "Ben")
    eq(BookDetails.of("/b/sub/Two.epub"), nil)
    local before = flushes
    BookDetails.forget("/nothing/here.epub")
    BookDetails.updateForFolderMove("/nothing", "/else")
    eq(flushes, before, "nothing kept, nothing written")
end)

test("without opening the file: what is kept, what KOReader knows, the open book's own", function()
    put("/b/One.epub", { series = "Kept", known = false })
    read({ "/b/One.epub" })
    eq(BookDetails.quick("/b/One.epub", ui).series, "Kept")
    put("/b/Two.epub", { series = "Known", series_index = 2, known = true })
    eq(BookDetails.quick("/b/Two.epub", ui).index, 2)
    put("/b/Three.epub", { series = "Never seen" })
    eq(next(BookDetails.quick("/b/Three.epub", ui)), nil, "KOReader never opened it: nothing, and no file is opened")
    eq(asked["/b/Three.epub"], nil)
    local reader = { bookinfo = ui.bookinfo, document = { file = "/b/Four.epub" }, doc_props = { series = "Open" } }
    eq(BookDetails.quick("/b/Four.epub", reader).series, "Open")
    eq(next(BookDetails.quick("/b/Five.epub", nil)), nil)
end)

test("a series typed into Book information counts", function()
    put("/b/One.epub", { series = "As it came" })
    ui.bookinfo.extendProps = function(props, path)
        return path == "/b/One.epub" and { series = "As corrected", authors = props.authors } or props
    end
    read({ "/b/One.epub" })
    ui.bookinfo.extendProps = nil
    eq(BookDetails.of("/b/One.epub").series, "As corrected")
end)

test("the cover browser's entry is taken; an empty one, of a book it gave up, is not", function()
    put("/b/One.epub", { series = "From the file" })
    put("/b/Two.epub", { series = "From the file" })
    covers["/b/One.epub"] = { series = "From the cover browser", title = "One" }
    covers["/b/Two.epub"] = {}
    read({ "/b/One.epub", "/b/Two.epub" })
    eq(BookDetails.of("/b/One.epub").series, "From the cover browser"); eq(asked["/b/One.epub"], nil)
    eq(BookDetails.of("/b/Two.epub").series, "From the file")
    -- (what is known without opening a file stays that)
    put("/b/Three.epub", { series = "From the file" })
    covers["/b/Three.epub"] = {}
    eq(next(BookDetails.quick("/b/Three.epub", ui)), nil); eq(asked["/b/Three.epub"], nil)
end)

test("corrected in KOReader: heard also where the cover browser, which keeps that to itself, comes first", function()
    local f = assert(io.open(setupPaths() .. "/main.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local AskGPT = {}
    local at = assert(src:find("function AskGPT:letMetadataEventPass()", 1, true))
    local to = select(2, src:find("\nend\n", at, true))
    assert(load(src:sub(at, to), "main.lua", "t", setmetatable({ AskGPT = AskGPT }, { __index = _G })))()
    -- KOReader: a widget's parts, one after the other, until one answers true;
    -- a plugin's handlers are tables that can be called
    local heard = {}
    local Covers = { onInvalidateMetadataCache = setmetatable({}, { __call = function(_t, self, file)
        heard[#heard + 1] = self.name .. " " .. file
        return true
    end }) }
    Covers.__index = Covers
    local reader = {}
    reader.coverbrowser = setmetatable({ name = "covers" }, Covers)
    local ours = { ui = reader, onInvalidateMetadataCache = function(_self, file) heard[#heard + 1] = "ours " .. file end }
    local function broadcast(file)
        for _idx, part in ipairs({ reader.coverbrowser, ours }) do
            if part.onInvalidateMetadataCache(part, file) then return end
        end
    end
    broadcast("a"); eq(table.concat(heard, ", "), "covers a", "as KOReader has it")
    heard = {}
    AskGPT.letMetadataEventPass(ours)
    AskGPT.letMetadataEventPass(ours)
    broadcast("b"); eq(table.concat(heard, ", "), "covers b, ours b")
    AskGPT.letMetadataEventPass({ ui = {} })
end)

print("")
print("  [the words]")

test("several authors and keywords; a PDF's one line of keywords is taken apart", function()
    put("/b/One.epub", { authors = "Ann\nBen", keywords = "Sea; Salt\nIslands" })
    put("/b/Two.pdf", { keywords = "sea, islands , " })
    put("/b/Three.PDF", { keywords = "Sea, salt; Islands" })
    local all = { "/b/One.epub", "/b/Two.pdf", "/b/Three.PDF" }
    read(all)
    eq(names(BookDetails.matching(all, "authors", "ben")), "One")
    eq(names(BookDetails.matching(all, "keywords", "Islands")), "One Two Three")
    eq(names(BookDetails.matching(all, "keywords", "sea")), "Two", "an EPUB's own mark inside a keyword is part of it")
    eq(names(BookDetails.matching(all, "keywords", "Sea, salt")), "Three")
end)

test("small and capital letters and spaces do not count; nothing said is said by nobody", function()
    put("/b/One.epub", { series = "  The  Long Sea " })
    put("/b/Two.epub", { series = "" })
    local all = { "/b/One.epub", "/b/Two.epub" }
    read(all)
    eq(names(BookDetails.matching(all, "series", "the long sea")), "One")
    eq(#BookDetails.matching(all, "series", ""), 0)
    eq(BookDetails.of("/b/Two.epub").series, nil)
end)

test("the list: every value once, as most books write it, by name, with its books", function()
    put("/b/One.epub", { keywords = "tides\nTides\nzinc" })
    put("/b/Two.epub", { keywords = "Tides" })
    put("/b/Three.epub", { keywords = "Tides\nApples" })
    local all = { "/b/One.epub", "/b/Two.epub", "/b/Three.epub" }
    read(all)
    local out = {}
    for _idx, entry in ipairs(BookDetails.values("keywords", all)) do
        out[#out + 1] = entry.value .. "=" .. names(entry.paths)
    end
    eq(table.concat(out, ", "), "Apples=Three, Tides=One Two Three, zinc=One")
    -- As many each: with the capital, in whatever order the disk names the files
    put("/b/Four.epub", { series = "The long sea" })
    put("/b/Five.epub", { series = "The Long Sea" })
    read({ "/b/Four.epub", "/b/Five.epub" })
    eq(BookDetails.values("series", { "/b/Four.epub", "/b/Five.epub" })[1].value, "The Long Sea")
    eq(BookDetails.values("series", { "/b/Five.epub", "/b/Four.epub" })[1].value, "The Long Sea")
end)

test("a broken letter in a file's own words does no harm", function()
    put("/b/One.epub", { authors = "Jos\xE9 Ruiz", series_index = 0 / 0, series = "S" })
    read({ "/b/One.epub" })
    local record = BookDetails.of("/b/One.epub")
    eq(require("koassistant.request.scope_resolver").utf8FirstBad(record.authors), nil)
    eq(record.index, nil, "a number that is none")
end)

print("")
print("  [the order]")

test("a series by its numbers, then the rest by file name", function()
    put("/b/Zed.epub", { series = "Sea", series_index = 1 })
    put("/b/Vol 10.epub", {})
    put("/b/Vol 2.epub", {})
    put("/b/Mid.epub", { series = "sea", series_index = 1.5 })
    put("/b/Alpha.epub", { series = "Sea", series_index = 2 })
    put("/b/Loose.epub", { series = "Sea" })
    local all = { "/b/Vol 10.epub", "/b/Loose.epub", "/b/Alpha.epub", "/b/Zed.epub", "/b/Vol 2.epub", "/b/Mid.epub" }
    read(all)
    eq(names(BookDetails.ordered(all)), "Zed Mid Alpha Loose Vol 2 Vol 10")
    eq(all[1], "/b/Vol 10.epub", "a new list")
end)

test("a new volume's place: by its number, among a series' own; no number = at the end", function()
    for i, index in ipairs({ 1, 2, 4 }) do
        put("/b/V" .. i .. ".epub", { series = "Sea", series_index = index })
    end
    put("/b/Tale.epub", { series = "Other", series_index = 3 })
    local group = { "/b/Tale.epub", "/b/V1.epub", "/b/V2.epub", "/b/V3.epub" }
    read(group)
    local function place(index, series) return BookDetails.placeFor(group, { series = series or "SEA", index = index }) end
    eq(place(3), 4, "between two and four")
    eq(place(0.5), 2, "before the first")
    eq(place(9), 5, "behind the last")
    eq(place(2), 4, "behind the one with the same number")
    eq(place(nil), nil)
    eq(place(3, "Nobody's"), nil)
end)

print("")
print("  [the reading]")

test("a place is read once, and after that only what is new or changed", function()
    put("/b/One.epub", { authors = "Ann" }); put("/b/Two.epub", { authors = "Ben" })
    local all, told = { "/b/One.epub", "/b/Two.epub" }, {}
    local got = read(all, { progress = function(n, of) told[#told + 1] = n .. "/" .. of end })
    eq(got[1], all); eq(got[2], "here"); eq(got[3], 0)
    eq(table.concat(told, " "), "0/2")
    eq(opened(), 2); eq(children, 2, "the list, and one turn for both")
    read(all)
    eq(opened(), 2); eq(children, 3, "the list alone"); eq(flushes, 1, "nothing new, nothing written")
    put("/b/Three.epub", { authors = "Cai" })
    files["/b/One.epub"].time = 1000001
    all[3] = "/b/Three.epub"
    read(all)
    eq(asked["/b/One.epub"], 2); eq(asked["/b/Two.epub"], 1); eq(asked["/b/Three.epub"], 1)
    eq(cleaned, 0, "KOReader's cleaning before each file is left out in the child")
    ok(collectgarbage("count") > 0)
end)

test("a book that is gone from the folder is forgotten; one elsewhere is not", function()
    put("/b/One.epub"); put("/b/Two.epub"); put("/c/Else.epub")
    read({ "/b/One.epub", "/b/Two.epub" }); read({ "/c/Else.epub" })
    files["/b/Two.epub"] = nil
    read({ "/b/One.epub" }, { folder = "/b" })
    eq(mem.books["/b/Two.epub"], nil); ok(mem.books["/b/One.epub"]); ok(mem.books["/c/Else.epub"])
end)

test("a place that cannot be read or holds no book: its state, and nothing is forgotten", function()
    put("/b/One.epub")
    read({ "/b/One.epub" }, { folder = "/b" })
    for _idx, state in ipairs({ "away", "empty" }) do
        local got = read(nil, { folder = "/b" }, state)
        eq(got[1], nil); eq(got[2], state)
    end
    ok(mem.books["/b/One.epub"])
end)

test("no process can be started, or there is nobody to ask: said, and nothing is taken for read", function()
    put("/b/One.epub")
    no_process = true
    local got = read({ "/b/One.epub" })
    eq(got[1], nil); eq(got[2], "none")
    no_process = false
    BookDetails.read(function() return { "/b/One.epub" }, "here" end, { ui = {} }, function(...) got = table.pack(...) end)
    eq(got[2], "none"); eq(children, 0); eq(mem.books, nil)
end)

test("a stop keeps what was read; the next look goes on from there", function()
    local all = {}
    for i = 1, 450 do
        all[i] = string.format("/b/%03d.epub", i)
        put(all[i], { authors = "Ann" })
    end
    local go_on, got, told = true, nil, {}
    BookDetails.read(function() return all, "here" end, { ui = ui, still = function() return go_on end,
        progress = function(n) told[#told + 1] = n end }, function(...) got = table.pack(...) end)
    runLater(2)  -- the list, and the first turn of two hundred
    eq(got, nil)
    go_on = false
    runLater()
    eq(got[1], all); eq(got[3], 250, "what the turn that was stopped would have read is not counted")
    eq(stopped, 1); eq(flushes, 1); eq(#BookDetails.matching(all, "authors", "Ann"), 200)
    for path in pairs(asked) do asked[path] = nil end
    eq(read(all)[3], 0)
    eq(opened(), 250)
    eq(table.concat(told, " "), "0 200")
end)

test("stopped before the list came: nothing to go by", function()
    put("/b/One.epub")
    local got = read({ "/b/One.epub" }, { still = function() return false end })
    eq(got[1], nil); eq(got[2], "stopped")
end)

test("a file that ends its process is found out, counts as saying nothing, and is not tried again", function()
    local all = {}
    for i = 1, 20 do
        all[i] = string.format("/b/%02d.epub", i)
        put(all[i], { authors = "Ann" })
    end
    ended_by["/b/07.epub"], ended_by["/b/08.epub"] = true, true
    local got = read(all)
    eq(got[3], 0)
    eq(#BookDetails.matching(all, "authors", "Ann"), 18)
    ok(BookDetails.of("/b/07.epub") and not BookDetails.of("/b/07.epub").authors)
    local before = children
    ok(before <= 16, before .. " processes for two bad files of twenty")
    read(all)
    eq(children, before + 1)
end)

-- ---------------------------------------------------------------------- end
Waiting.child = saved_child
UIManager.scheduleIn = saved_scheduleIn
for i = #saved, 1, -1 do package.loaded[saved[i].name] = saved[i].value end

return TestRunner:summary()
