--[[--
What the books on this device say of themselves (B105, docs/folder_groups_plan.md
4.7): their series with the number in it, their authors and their keywords, as
KOReader's Book information shows them, the reader's own corrections included.
A group can be made of the books that say the same, and keep in step with them
(group_sync.lua).

KOReader opens a file to know that, unless it showed or opened the book before.
So what was read is kept, by path, with the file's time and size: a file that
changed is read again, and the rest is not. The file it is kept in
(koassistant_book_details.lua) is the plugin's own: nothing in it is the
reader's, no backup has it, and losing it costs one more reading.

The reading (BookDetails.read) is done by child processes, a few seconds each,
one after the other: the app stays free, a stop loses no more than the last
seconds, and a damaged file that takes its process down with it is found out
and left at what it says: nothing.
]]

local logger = require("koassistant.core.logger")

local BookDetails = {}

--- What a group can be made of, by KOReader's names for them.
BookDetails.FIELDS = { "series", "authors", "keywords" }

-- A child process hands over what it has after this long or so many files
local TURN_S, TURN_FILES = 5, 200
-- How often it is asked whether it is through, and how many times before it
-- counts as hung (asked, not seconds: a device that slept meanwhile asks once)
local POLL_S, MOST_POLLS = 0.2, 300

local function groups() return require("koassistant.books.book_groups") end
local function lfs() return require("libs/libkoreader-lfs") end

-- ---------------------------------------------------------------- what is kept
local kept  -- lazy LuaSettings handle

function BookDetails.filePath()
    return require("datastorage"):getSettingsDir() .. "/koassistant_book_details.lua"
end

--- Test seam: a LuaSettings-like handle (readSetting/saveSetting/flush).
function BookDetails._setStoreForTests(s) kept = s end

-- { [path] = { time, size, series, index, authors, keywords } }, the last four
-- only where the book has them; authors and keywords one to a line
local function records()
    if not kept then kept = require("luasettings"):open(BookDetails.filePath()) end
    local books = kept:readSetting("books")
    if type(books) ~= "table" then
        books = {}
        kept:saveSetting("books", books)
    end
    return books
end

local function save()
    local books = records()
    kept:saveSetting("books", books)
    kept:flush()
end

local function stampOf(path)
    local a = lfs().attributes(path)
    if type(a) == "table" and a.mode == "file" then return a.modification, a.size end
end

--- What is kept of a book (read it, never write it); nil = not read yet, or the
--- file is another one by now. A file that is not there keeps what it had: its
--- card may be out.
--- @param time number|nil the file's time and size, where the caller has them
function BookDetails.of(path, time, size)
    local record = records()[path]
    if type(record) ~= "table" then return nil end
    if not size then time, size = stampOf(path) end
    if not size then return record end
    -- A card's file system keeps local time: with another time zone, or summer
    -- time, every file is later or earlier by whole quarters of an hour
    if record.size ~= size or math.abs((record.time or 0) - time) % 900 ~= 0 then return nil end
    return record
end

--- The reader changed what KOReader shows of a book: it is read again.
function BookDetails.forget(path)
    if records()[path] == nil then return end
    records()[path] = nil
    save()
end

--- A folder was renamed or moved in KOReader: what is kept goes along.
function BookDetails.updateForFolderMove(old_dir, new_dir)
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local moved = {}
    for path in pairs(records()) do
        moved[path] = movedPath(path, old_dir, new_dir)
    end
    if next(moved) == nil then return end
    for path, new_path in pairs(moved) do
        records()[new_path], records()[path] = records()[path], nil
    end
    save()
end

-- ------------------------------------------------------------ one book's words
local function line(text)
    if type(text) ~= "string" then return nil end
    text = require("koassistant.request.scope_resolver").utf8Mask(text):gsub("^%s+", ""):gsub("%s+$", "")
    return text ~= "" and text or nil
end

-- What of KOReader's details counts here
local function detailsOf(props, path)
    props = type(props) == "table" and props or {}
    local index = tonumber(props.series_index)
    if index ~= index then index = nil end
    local keywords = line(props.keywords)
    -- A PDF has one line for all of them, as their maker typed it
    if keywords and not keywords:find("\n", 1, true) and path:lower():find("%.pdf$") then
        keywords = keywords:gsub(keywords:find(";", 1, true) and ";" or ",", "\n")
    end
    return { series = line(props.series), index = index, authors = line(props.authors), keywords = keywords }
end

-- KOReader's own reading: what its cover browser or an earlier opening left,
-- else (unless `cheap`) the file itself.
local function propsOf(path, ui, cheap)
    -- Never the open book: a child process shares the app's place in its file
    if ui.document and ui.document.file == path then return ui.doc_props end
    local props = ui.bookinfo:getDocProps(path, nil, cheap)
    if not cheap then
        -- The cover browser gives a book up when its reading was broken off a few
        -- times (a reader turned the page): an entry with nothing in it is no answer
        local known = type(props) == "table" and next(props)
        if known == "display_title" then known = next(props, known) end
        if not known then
            props = ui.bookinfo.getDocProps(setmetatable({ ui = {} }, { __index = ui.bookinfo }), path)
        end
    end
    -- (a series typed into Book information lies in a file of its own)
    if type(ui.bookinfo.extendProps) == "function" then
        props = ui.bookinfo.extendProps(props, path) or props
    end
    return props
end

--- What a book says of itself without its file being opened: kept, or known to
--- KOReader. A book KOReader never opened nor showed says nothing here.
--- @return table { series, index, authors, keywords }, each only where it is known
function BookDetails.quick(path, ui)
    local record = BookDetails.of(path)
    if record then return record end
    if not (ui and ui.bookinfo) then return {} end
    local ok, props = pcall(propsOf, path, ui, true)
    return detailsOf(ok and props, path)
end

-- The words of one field, one by one
local function wordsOf(details, field)
    local out = {}
    for text in ((details or {})[field] or ""):gmatch("[^\n]+") do out[#out + 1] = line(text) end
    return out
end

--- Does a book say this of itself? Small and capital letters and spaces do not
--- count.
--- @param details table|nil as `of` and `quick` give them
function BookDetails.says(details, field, value)
    local fold = groups().normalizeSeries
    local wanted = fold(value)
    for _idx, word in ipairs(wordsOf(details, field)) do
        if fold(word) == wanted then return true end
    end
    return false
end

-- ------------------------------------------------------------ many books' words
--- Those of these books that say so, as far as they were read.
--- @return table paths, in the same order
function BookDetails.matching(paths, field, value)
    local out = {}
    for _idx, path in ipairs(paths) do
        if BookDetails.says(records()[path], field, value) then out[#out + 1] = path end
    end
    return out
end

--- Every series, author or keyword of these books, by name. A word that is
--- written in two ways reads as most books write it (as many each: with the
--- capital, whatever order the files come in).
--- @return table { { value, paths }, ... }
function BookDetails.values(field, paths)
    local fold = groups().normalizeSeries
    local by, out = {}, {}
    for _idx, path in ipairs(paths) do
        for _w, word in ipairs(wordsOf(records()[path], field)) do
            local key = fold(word)
            local entry = by[key]
            if not entry then
                entry = { value = word, paths = {}, written = {}, key = key }
                by[key] = entry
                out[#out + 1] = entry
            end
            if entry.paths[#entry.paths] ~= path then entry.paths[#entry.paths + 1] = path end
            local written = entry.written
            written[word] = (written[word] or 0) + 1
            local ahead = written[word] - written[entry.value]
            if ahead > 0 or ahead == 0 and word < entry.value then entry.value = word end
        end
    end
    local less = require("ffi/util").strcoll or function(a, b) return a < b end
    table.sort(out, function(a, b) return less(a.key, b.key) end)
    return out
end

--- These books in the order a list of them reads best: a series' together and by
--- its numbers, the rest after them by file name.
--- @return table paths, a new list
function BookDetails.ordered(paths)
    local fold = groups().normalizeSeries
    local before = require("koassistant.ui.book_picker").pathOrderLess
    local books, out = {}, {}
    for i, path in ipairs(paths) do
        local record = records()[path] or {}
        books[i] = { path = path, series = fold(record.series) or false, index = record.index or false }
    end
    table.sort(books, function(a, b)
        for _idx, what in ipairs({ "series", "index" }) do
            if a[what] ~= b[what] then
                if not (a[what] and b[what]) then return a[what] ~= false end
                return a[what] < b[what]
            end
        end
        return before(a.path, b.path)
    end)
    for i, book in ipairs(books) do out[i] = book.path end
    return out
end

--- Where a volume belongs among a group's books: behind the last one of its
--- series with the same or a lower number, before the first where it is lower
--- than all of them.
--- @param details table what the volume says of itself
--- @param ask function|nil (path) -> what one of the books says of itself (nil = as
---   far as it was read: BookDetails.of)
--- @return number|nil its place, nil = at the end
function BookDetails.placeFor(books, details, ask)
    local fold = groups().normalizeSeries
    local series, index = fold(details.series), details.index
    if not (series and index) then return nil end
    local first, last
    for i, path in ipairs(books) do
        local record = (ask or BookDetails.of)(path)
        if record and record.index and fold(record.series) == series then
            first = first or i
            if record.index <= index then last = i end
        end
    end
    return last and last + 1 or first
end

-- ---------------------------------------------------------------- the reading
-- In the child: what these files say, from `from` on, as far as the time goes
local function readSome(paths, from, most, ui)
    -- KOReader cleans its memory twice before it opens a file. That takes ten
    -- times as long as the reading, and this process is gone in a moment
    local clean = collectgarbage
    collectgarbage = function(what, ...)  -- luacheck: ignore 121
        if what == nil or what == "collect" then return 0 end
        return clean(what, ...)
    end
    local out, started = {}, os.time()
    for i = from, math.min(from + most, #paths + 1) - 1 do
        local ok, props = pcall(propsOf, paths[i], ui)
        local record = detailsOf(ok and props, paths[i])
        record.time, record.size = stampOf(paths[i])
        out[#out + 1] = record
        if os.time() - started >= TURN_S then break end
    end
    return out
end

-- One child process: over(its results), or over(nil, "failed" | "stopped" | "none")
local function inChild(task, still, over)
    -- KOReader's cover browser closes its store before it starts a process: two
    -- must not share the connection. Each opens it again where it needs it
    local covers = package.loaded["bookinfomanager"]
    if type(covers) == "table" and covers.closeDbConnection then pcall(covers.closeDbConnection, covers) end
    local child = require("koassistant.ui.waiting").child(task)
    if not child then return over(nil, "none") end
    local UIManager = require("ui/uimanager")
    local asked = 0
    local function ask()
        if not still() then
            child.stop()
            return over(nil, "stopped")
        end
        if child.ended() then return over(child.results, not child.results and "failed" or nil) end
        asked = asked + 1
        if asked == MOST_POLLS then
            child.stop()
            return over(nil, "failed")
        end
        UIManager:scheduleIn(POLL_S, ask)
    end
    UIManager:scheduleIn(POLL_S, ask)
end

--- The books of a place, and what is not known of them yet read: from then on
--- `of`, `values`, `ordered` and `placeFor` know them.
--- @param list function -> paths|nil, string its state; run in a child process
--- @param opts table { ui, still = function: false = stop, what was read is kept;
---   progress = function(read, of all that are to be read); folder = the folder
---   the list is all of: a book that is no longer in it is forgotten }
--- @param done function(paths|nil, state, left): left = how many books are still
---   not read; the state of a list that did not come is "stopped", "none" (no
---   process could be started) or "failed"
function BookDetails.read(list, opts, done)
    local still = opts.still or function() return true end
    local reader = opts.ui and opts.ui.bookinfo
    if type(reader) ~= "table" or type(reader.getDocProps) ~= "function" then return done(nil, "none", 0) end
    inChild(function()
        local paths, state = list()
        local times, sizes = {}, {}
        for i, path in ipairs(paths or {}) do
            local time, size = stampOf(path)
            times[i], sizes[i] = time or 0, size or 0
        end
        return paths, state, times, sizes
    end, still, function(got, how)
        if not got then return done(nil, how, 0) end
        local paths, state, times, sizes = got[1], got[2], got[3], got[4]
        if not paths then return done(nil, state, 0) end
        local due, listed, changed = {}, {}, false
        for i, path in ipairs(paths) do
            listed[path] = true
            if not BookDetails.of(path, times[i], sizes[i]) then due[#due + 1] = path end
        end
        if opts.folder then
            local inFolder = require("koassistant.storage.doc_settings").inFolder
            for path in pairs(records()) do
                if not listed[path] and inFolder(path, opts.folder) then
                    records()[path] = nil
                    changed = true
                end
            end
        end
        local at, turns, bad = 1, 0, nil
        local function over()
            if changed then save() end
            logger.dbg("KOAssistant BookDetails:", #paths, "books,", at - 1, "of", #due, "read in", turns, "turns")
            done(paths, state, #due - at + 1)
        end
        local function turn()
            if at > #due then return over() end
            if opts.progress then opts.progress(at - 1, #due) end
            turns = turns + 1
            -- (it can take minutes: what is read by now is not lost with the app)
            if changed and turns % 10 == 0 then save() end
            -- A process that came back with nothing had a file up to `bad` that
            -- ended it: half of them, until that one is alone
            local most = bad and math.max(1, math.floor((bad - at + 1) / 2)) or TURN_FILES
            inChild(function() return readSome(due, at, most, opts.ui) end, still, function(read, why)
                if why == "failed" and most > 1 then
                    bad = math.min(at + most - 1, #due)
                elseif why == "failed" then
                    logger.warn("KOAssistant BookDetails: a book's details could not be read, file of",
                        (select(2, stampOf(due[at]))) or 0, "bytes")
                    local time, size = stampOf(due[at])
                    records()[due[at]] = { time = time, size = size }
                    at, bad, changed = at + 1, nil, true
                elseif not read then
                    return over()
                else
                    for i, record in ipairs(read[1]) do records()[due[at + i - 1]] = record end
                    at, changed = at + #read[1], true
                    if bad and at > bad then bad = nil end
                end
                turn()
            end)
        end
        turn()
    end)
end

return BookDetails
