--[[
The X-Ray of a series or a project: what the X-Rays of a group's books hold,
put together when it is asked for. No request, and nothing is stored: the
books' own X-Rays stay the one source, so this is never behind them.

Which books are in it is a lookup's own rule (ActionCache.groupXrays, the one
walk), from where the reader is (anchorOf): the books before that one, and the
later ones the spoiler chain reaches. Past that, one book for each confirm, for
this look alone (`reveal`).

Who is one entry across the books is the carry's own rule
(XrayParser.entriesOfRows): a main name on one side, within one kind of thing,
the reader's links and Never pairs included. A name that changed and was never
linked is there twice, as on the carried list.

The X-Ray of a volume whose file is gone went with it. What it gave to the
books in view is in theirs still, and stands in its place (givenBy, madeOf).

Pure but for the two functions that read the store (booksInView, neverPairs).
The pages that show it: koassistant/books/series_page.lua.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant.xray.xray_parser")

local SeriesXray = {}

-- A later volume opened for a look is not where the reader is
local STARTED = 0.05

-- What a kind of entry is called where the books' X-Rays name it differently
-- (a novel's Cast beside a study's Key Figures)
local NEUTRAL = {
    people = _("People"),
    places = _("Places"),
    terms = _("Terms"),
    concepts = _("Ideas"),
}

--- Where the reader is in a group: in the open book when it is one of its
--- books, else in the last book of a series they have begun (in a project, of
--- the series its books are in: what comes later there is held back too), else
--- at the first one that is on the device (the ones before it may be read and
--- deleted).
--- @param group table
--- @param open_file string|nil the open book
--- @param read_to function(file) -> number|nil how far a book was read (0..1)
--- @return string|nil file nil for a group without books
function SeriesXray.anchorOf(group, open_file, read_to)
    local BookGroups = require("koassistant.books.book_groups")
    local books = group.books or {}
    if open_file and BookGroups.positionOf(group, open_file) then return open_file end
    local last, last_at = nil, 0
    for i = #books, 1, -1 do
        local series = BookGroups.isOrdered(group) and group or BookGroups.seriesOf(books[i])
        local at = series and BookGroups.positionOf(series, books[i]) or 0
        local place = at > last_at and read_to(books[i])
        if type(place) == "number" and place >= STARTED then last, last_at = books[i], at end
    end
    if last then return last end
    for _idx, path in ipairs(books) do
        if BookGroups.fileExists(path) then return path end
    end
    return books[1]
end

-- An X-Ray of the type most of these carried rows are at home in, without entries
local TYPES = { "fiction", "nonfiction", "academic" }
local function homeOf(rows)
    local best, most = nil, -1
    for _idx, kind in ipairs(TYPES) do
        local data, has, fits = { type = kind }, {}, 0
        for _idx2, cat in ipairs(XrayParser.getCategories(data)) do has[cat.key] = true end
        for _idx2, row in ipairs(rows) do
            if has[row.category] then fits = fits + 1 end
        end
        if fits > most then best, most = data, fits end
    end
    return best
end

-- What these books keep of others: the entries on their carried lists, and the
-- lines given to entries of theirs, as rows by the book each is from
local function givenBy(files, books)
    local of = {}
    local function take(from, name, aliases, category, role)
        local rows = of[from.file]
        if not rows or type(name) ~= "string" or name == "" then return end
        local names = {}
        for i, alias in ipairs(type(aliases) == "table" and aliases or {}) do names[i] = alias end
        local text = from.description or from.text
        rows[#rows + 1] = { name = name, aliases = names, role = role, file = from.file,
            source = type(from.source) == "string" and from.source ~= "" and from.source or nil,
            category = type(category) == "string" and category ~= "" and category or "characters",
            description = type(text) == "string" and text or "" }
    end
    local function takeLines(holder, name, aliases, category)
        for _idx, line in ipairs(type(holder.background) == "table" and holder.background or {}) do
            if type(line) == "table" and line.file then take(line, name, aliases, category) end
        end
    end
    for _idx, file in ipairs(files) do of[file] = {} end
    for _idx, book in ipairs(books) do
        for _idx2, row in ipairs(book.data[XrayParser.DORMANT_KEY] or {}) do
            if type(row) == "table" then
                if row.file then take(row, row.name, row.aliases, row.category, row.role) end
                takeLines(row, row.name, row.aliases, row.category)
            end
        end
        for _idx2, row in ipairs(XrayParser.entriesAsRows(book.data)) do
            takeLines(row.item, row.name, row.aliases, row.category)
        end
    end
    return of
end

-- A volume whose file is gone, from the rows the others keep of it: an X-Ray of
-- its entries. Of one entry the longest text stands: each book holds the copy it
-- was given, and the volume was read on.
local function madeOf(rows, never)
    local place = {}
    for i, row in ipairs(rows) do place[row] = i end
    -- (of two rows that are one the first stays: foldLedger)
    table.sort(rows, function(a, b)
        if #a.description ~= #b.description then return #a.description > #b.description end
        return place[a] < place[b]
    end)
    local data = homeOf(rows)
    data[XrayParser.DORMANT_KEY] = rows
    XrayParser.foldLedger(data, never)
    for key, list in pairs((XrayParser.ledgerByCategory(data))) do
        for _idx, at in ipairs(list) do at.stub.category = key end
    end
    for i = #rows, 1, -1 do XrayParser.promoteStub(data, i, rows[i].name) end
    data[XrayParser.DORMANT_KEY] = nil
    return data
end

--- The books whose X-Rays the reader may see together, in the group's order.
--- @param group table
--- @param anchor string anchorOf
--- @param reveal number|nil later books confirmed on this look
--- @return table view { books = { { file, title, data, entry, number = its
---   place in the group, revealed, gone = its file is gone: what the others keep
---   of it, no entry }, ... }, bare = the files in reach that have no X-Ray, next
---   = the next book held back ({ file, title, number }) or nil, ordered, total =
---   the group's books, stamp = changes with any of it }
function SeriesXray.booksInView(group, anchor, reveal)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local BookGroups = require("koassistant.books.book_groups")
    local at = {}
    for i, path in ipairs(group.books or {}) do at[path] = at[path] or i end
    local list, stamp, bare = ActionCache.groupXrays(anchor, { group = group, reveal = reveal })
    local own = ActionCache.parsedXrayFor(anchor)
    if own then list[#list + 1] = own else bare[#bare + 1] = anchor end
    local books = {}
    for i, px in ipairs(list) do
        books[i] = { file = px.file, title = px.title, data = px.data, entry = px.entry,
            number = at[px.file], revealed = px.revealed }
    end
    local gone = {}
    for _idx, file in ipairs(bare) do
        if not BookGroups.fileExists(file) then gone[#gone + 1] = file end
    end
    local given = #gone > 0 and givenBy(gone, list) or nil
    local never = given and SeriesXray.neverPairs(books)
    for _idx, file in ipairs(gone) do
        local rows = given[file]
        if #rows > 0 then
            books[#books + 1] = { file = file, title = rows[1].source or BookGroups.displayTitle(file),
                data = madeOf(rows, never), number = at[file], gone = true }
            stamp = stamp .. "|gone:" .. at[file]
        end
    end
    table.sort(books, function(a, b) return a.number < b.number end)
    table.sort(bare, function(a, b) return at[a] < at[b] end)
    local held = ActionCache.nextHeldBackLaterXray(anchor, reveal, group)
    return {
        books = books, bare = bare, total = #(group.books or {}),
        next = held and { file = held.file, title = held.title, number = at[held.file] } or nil,
        ordered = BookGroups.isOrdered(group),
        stamp = stamp .. "|own:" .. (own and own.stamp or "-") .. "|next:" .. (held and held.file or "-"),
    }
end

--- The reader's Never pairs of these books: what they keep apart in one of
--- them is kept apart here.
--- @param books table booksInView's
--- @return table pairs
function SeriesXray.neverPairs(books)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local out = {}
    for _idx, book in ipairs(books) do
        for _idx2, pair in ipairs(ActionCache.getNeverMergePairs(book.file) or {}) do out[#out + 1] = pair end
    end
    return out
end

-- The text of an entry, whichever field its kind keeps it in
local function textOf(item)
    return item.description or item.definition or item.significance or ""
end

-- A joined row that was taken into another one leads to it
local function standsFor(row)
    while row.into do row = row.into end
    return row
end

-- Two rows are one, unless a book has an entry in each: its two entries are two
local function unite(one, other)
    one, other = standsFor(one), standsFor(other)
    if one == other then return end
    for book in pairs(other.of) do
        if one.of[book] then return end
    end
    for _idx, part in ipairs(other.parts) do one.parts[#one.parts + 1] = part end
    for book in pairs(other.of) do one.of[book] = true end
    other.into = one
end

-- Every entry of the books before `b`, the nearest book first, as rows for the
-- carry's rule; those the reader keeps apart from somebody of book `b` say so
local function rowsBefore(books, b, never)
    local rows = {}
    for a = b - 1, 1, -1 do
        for _idx, row in ipairs(XrayParser.entriesAsRows(books[a].data)) do
            row.file, row.source = books[a].file, books[a].title
            local text = textOf(row.item)
            row.description = text ~= "" and text or "-"
            rows[#rows + 1] = row
        end
    end
    if #never > 0 then
        -- (markNever writes on the carried list it is handed: a view of the
        -- book without its own, since these parses are shared)
        local view = setmetatable({ [XrayParser.DORMANT_KEY] = {} }, { __index = books[b].data })
        XrayParser.markNever(view, never, rows)
    end
    return rows
end

-- What a joined row is called: the name most of its books give it, the later
-- book's where they are even
local function nameRow(row)
    table.sort(row.parts, function(a, b) return a.book < b.book end)
    local times, best = {}, nil
    for _idx, part in ipairs(row.parts) do
        local low = part.name:lower()
        times[low] = (times[low] or 0) + 1
    end
    for _idx, part in ipairs(row.parts) do
        if not best or times[part.name:lower()] >= times[best:lower()] then best = part.name end
    end
    local last = row.parts[#row.parts]
    row.name, row.item, row.category_key = best, last.item, last.category_key
end

--- The entries of these books, joined, by kind.
--- @param books table booksInView's, in order
--- @param never table|nil neverPairs
--- @return table kinds { { key, category_key = as the first book has it, label,
---   event = true for a list of events (each book's own, never joined), rows =
---   { { name, item, category_key = as the last of its books has it, parts =
---   { { book = index into books, name, item, category_key }, ... } }, ... } },
---   ... }: entries by how many books have them, then by name; events in the
---   books' order
function SeriesXray.join(books, never)
    never = never or {}
    local kinds, by_key, row_of = {}, {}, {}
    for b, book in ipairs(books) do
        for _idx, cat in ipairs(XrayParser.getCategories(book.data)) do
            local how = XrayParser.kindOf(cat.key)
            if how ~= "status" and type(cat.items) == "table" and #cat.items > 0 then
                local key = XrayParser.CATEGORY_FAMILY[cat.key] or cat.key
                local kind = by_key[key]
                if not kind then
                    kind = { key = key, category_key = cat.key, label = cat.label,
                        event = how == "event" or nil, rows = {} }
                    by_key[key] = kind
                    kinds[#kinds + 1] = kind
                elseif kind.label ~= cat.label then
                    kind.label = NEUTRAL[key] or kind.label
                end
                for _idx2, item in ipairs(cat.items) do
                    if type(item) == "table" then
                        local row = { of = { [b] = true }, parts = { {
                            book = b, item = item, category_key = cat.key,
                            name = XrayParser.getItemName(item, cat.key),
                        } } }
                        row_of[item] = row
                        kind.rows[#kind.rows + 1] = row
                    end
                end
            end
        end
    end
    for b = 2, #books do
        local rows = rowsBefore(books, b, never)
        local whose = XrayParser.entriesOfRows(books[b].data, rows)
        -- (an entry two of one book may be is first the one of its own name)
        for _idx, own_name in ipairs({ true, false }) do
            for i, row in ipairs(rows) do
                local item = whose[i]
                local here = item and row_of[item]
                if here and (row.name:lower() == here.parts[1].name:lower()) == own_name then
                    unite(row_of[row.item], here)
                end
            end
        end
    end
    for _idx, kind in ipairs(kinds) do
        local rows = {}
        for _idx2, row in ipairs(kind.rows) do
            if not row.into then
                nameRow(row)
                row.of = nil
                rows[#rows + 1] = row
            end
        end
        if not kind.event then
            local fold = {}
            for i, row in ipairs(rows) do fold[row] = { #row.parts, XrayParser.foldCase(row.name), i } end
            table.sort(rows, function(x, y)
                local a, b = fold[x], fold[y]
                if a[1] ~= b[1] then return a[1] > b[1] end
                if a[2] ~= b[2] then return a[2] < b[2] end
                return a[3] < b[3]
            end)
        end
        kind.rows = rows
    end
    return kinds
end

--- Every other name a joined entry has in any of its books.
--- @param row table
--- @return table names in the books' order, each once
function SeriesXray.otherNames(row)
    local out, seen = {}, { [row.name:lower()] = true }
    local function take(name)
        if type(name) == "string" and name ~= "" and not seen[name:lower()] then
            seen[name:lower()] = true
            out[#out + 1] = name
        end
    end
    for _idx, part in ipairs(row.parts) do
        take(part.name)
        for _idx2, name in ipairs(XrayParser.otherNames(part.item)) do take(name) end
    end
    return out
end

--- "1–3", "1, 3", "2": the numbers of some books in short.
--- @param numbers table in order
--- @return string
function SeriesXray.numbers(numbers)
    local out, i = {}, 1
    while i <= #numbers do
        local j = i
        while numbers[j + 1] == numbers[j] + 1 do j = j + 1 end
        if j > i + 1 then
            out[#out + 1] = numbers[i] .. "\u{2013}" .. numbers[j]
        else
            for n = i, j do out[#out + 1] = tostring(numbers[n]) end
        end
        i = j + 1
    end
    return table.concat(out, ", ")
end

--- Which of the books a row is in, for the row's end: by their numbers in a
--- series; in a project the one book's title, or how many they are.
--- @param row table
--- @param view table booksInView's
--- @return string
function SeriesXray.booksLabel(row, view)
    if not view.ordered then
        if #row.parts == 1 then return view.books[row.parts[1].book].title end
        return T(_("%1 books"), #row.parts)
    end
    local numbers = {}
    for i, part in ipairs(row.parts) do numbers[i] = view.books[part.book].number end
    if #numbers == 1 then return T(_("Book %1"), numbers[1]) end
    return T(_("Books %1"), SeriesXray.numbers(numbers))
end

--- A book by its place and its title: "Book 2 · <title>".
--- @param book table one of booksInView's
--- @param ordered boolean
--- @return string
function SeriesXray.bookName(book, ordered)
    return ordered and T(_("Book %1"), book.number) .. " \u{00B7} " .. book.title or book.title
end

--- A book's name over what it says, with how far its X-Ray goes when that is
--- not the end, or that it is what the others keep of a book that is gone.
--- @param book table one of booksInView's
--- @param ordered boolean
--- @return string
function SeriesXray.bookTitle(book, ordered)
    local title = SeriesXray.bookName(book, ordered)
    if book.gone then return T(_("%1 (kept by the other books)"), title) end
    local reach = SeriesXray.reachOf(book.entry)
    if reach and reach < 1 then title = title .. " (" .. math.floor(reach * 100 + 0.5) .. "%)" end
    return title
end

--- How far an X-Ray goes (0..1); nil when it does not say.
function SeriesXray.reachOf(entry)
    if type(entry) ~= "table" then return nil end
    if entry.full_document then return 1 end
    local reach = tonumber(entry.progress_decimal)
    return reach and (reach >= 0.995 and 1 or reach) or nil
end

-- What one book says of an entry, as an X-Ray page's blocks: its own text,
-- without the name (the page's), its other names (under it), what other books
-- gave to it (they stand here themselves) and any heading inside it: on this
-- page a heading is a book
local function saidBy(part)
    local _text, pieces = XrayParser.itemDetail(part.item, part.category_key, { omit_connections = true })
    local out = {}
    for _idx, piece in ipairs(pieces) do
        if piece.kind == "name" then
            if piece.note then out[#out + 1] = { kind = "quiet", text = piece.note } end
        elseif piece.kind ~= "quiet" and piece.kind ~= "book" and piece.kind ~= "heading" then
            out[#out + 1] = piece
        end
    end
    return out
end

--- The page of one joined entry: its names, then what each book says of it.
--- @param row table
--- @param view table booksInView's
--- @return table blocks for XrayPage.show
function SeriesXray.entryBlocks(row, view)
    local blocks = { { kind = "name", text = row.name, line = row.name } }
    local names = SeriesXray.otherNames(row)
    if #names > 0 then
        blocks[2] = { kind = "quiet", text = _("Also known as:") .. " " .. table.concat(names, ", ") }
    end
    for _idx, part in ipairs(row.parts) do
        blocks[#blocks + 1] = { kind = "heading",
            text = SeriesXray.bookTitle(view.books[part.book], view.ordered) }
        for _idx2, piece in ipairs(saidBy(part)) do blocks[#blocks + 1] = piece end
    end
    return blocks
end

--- Where each book stands: its Conclusion, or its Current State.
--- @param view table booksInView's
--- @return table blocks for XrayPage.show ({} when no book says it)
--- @return number how many books say it
function SeriesXray.statusBlocks(view)
    local blocks, count = {}, 0
    for _idx, book in ipairs(view.books) do
        for _idx2, cat in ipairs(XrayParser.getCategories(book.data)) do
            local item = XrayParser.kindOf(cat.key) == "status" and type(cat.items) == "table" and cat.items[1]
            if type(item) == "table" then
                local said = saidBy({ item = item, category_key = cat.key })
                if #said > 0 then
                    count = count + 1
                    blocks[#blocks + 1] = { kind = "heading", text = SeriesXray.bookTitle(book, view.ordered) }
                    for _idx3, piece in ipairs(said) do blocks[#blocks + 1] = piece end
                end
                break
            end
        end
    end
    return blocks, count
end

local FOUND_BY = { name = 1, alias = 2, description = 3 }

--- The entries (and events) whose name, other names or text hold the words, by
--- the rule of an X-Ray's own search.
--- @param kinds table join's
--- @param query string
--- @return table hits { { row, kind, match_field, item, category_key = the
---   entry that holds the words }, ... }: found by name first, then by another
---   name, then by text
--- @return function holds the rule for one text (XrayParser.searchMatcher)
function SeriesXray.search(kinds, query)
    local holds = XrayParser.searchMatcher(query)
    local hits = {}
    for _idx, kind in ipairs(kinds) do
        for _idx2, row in ipairs(kind.rows) do
            local field, by
            if holds(row.name) then field = "name" end
            if not field then
                for _idx3, name in ipairs(SeriesXray.otherNames(row)) do
                    if holds(name) then field = "alias" break end
                end
            end
            if not field then
                for _idx3, part in ipairs(row.parts) do
                    if holds(textOf(part.item)) then field, by = "description", part break end
                end
            end
            if field then
                hits[#hits + 1] = { row = row, kind = kind, match_field = field, place = #hits + 1,
                    item = by and by.item or row.item, category_key = by and by.category_key or row.category_key }
            end
        end
    end
    table.sort(hits, function(a, b)
        if a.match_field ~= b.match_field then return FOUND_BY[a.match_field] < FOUND_BY[b.match_field] end
        return a.place < b.place
    end)
    return hits, holds
end

return SeriesXray
