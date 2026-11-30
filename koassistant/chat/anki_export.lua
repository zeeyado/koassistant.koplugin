--[[--
The saved answers of one book as a text file Anki imports (B722).

A file, not cards: Anki's own File > Import makes the notes, in whatever note
type the reader uses, and tells new rows from known ones by that note type's
first field. So the whole file is written at every export and nothing is
appended.

One row per highlight whose note holds an answer the plugin saved there
(koassistant/chat/highlight_note.lua's record) from an action ticked for the
export (features.anki_export_actions, Constants.resolveAnkiExportActions).
Columns, AnkiExport.COLUMNS (every one the file can carry):

- ID: the highlight's creation time. KOReader keeps it for the highlight's
  whole life, so the same highlight is the same row at every export, and the
  same words highlighted in two places are two rows.
- Front: the highlighted passage.
- Back: the note as it reads NOW (a corrected answer and a line the reader
  added are on the card), without the saved answers of actions left unticked.
- Book, Chapter, Page, Kind (the actions' names), Tags.
- Model (what answered: the model, or the dictionary's name for a definition
  kept from KOReader's dictionary) and Saved (the day the newest of the row's
  answers was saved), both from the record and both left out until ticked.
- Headword (B794): the dictionary's entry word of a definition kept from
  KOReader's dictionary ("sow" for a highlighted "sowed"), from the record,
  left out until ticked. A card shows the headword with the word, never with
  the definition (the maintainer, 2026-11-30: on a reversed card the Back is
  the question and the headword would be its answer), so the line the note
  shows it on is NOT part of Back: a note type puts the column where it
  belongs. Filled by the reader's choice for the note's line (where it is not
  the highlighted word / always / never).

Anki fills a note type's fields from the columns of the same NAME, and gives
an unmatched first field the first column: "Front" and "Back" fill Anki's
stock note types by themselves. Which columns are in the file, in which order
and under which names is the reader's one setup for all books (B789;
features.anki_columns, AnkiExport.columns): a note type of their own fills
from columns named after its fields.

The cells are HTML (`#html:true`): a translation is its lines, a chat or
dictionary answer goes through the viewer's own Markdown conversion, the
reader's own words follow what KOReader's note window makes of the note.
Everything but forBook, forAllBooks and markdown is pure.
]]

local _ = require("koassistant.core.gettext")

local AnkiExport = {}

--- Every column the file can carry, by the name it has until the reader
--- gives it another: a row's cells stand in this order (AnkiExport.row)
AnkiExport.COLUMNS = { "ID", "Front", "Back", "Book", "Chapter", "Page", "Kind", "Tags", "Model", "Saved", "Headword" }
--- The columns' fixed ids, the same order: what the reader's setup is stored by
AnkiExport.IDS = { "id", "front", "back", "book", "chapter", "page", "kind", "tags", "model", "saved", "headword" }
--- The columns a file has only once the reader ticks them
AnkiExport.OFF_BY_DEFAULT = { model = true, saved = true, headword = true }
--- How many columns the setting before the list could name, counted from the
--- first (features.anki_column_names, "a, b, c": still read where no list is stored)
AnkiExport.RENAMED = 3

local ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }

local function trim(text)
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Plain text as HTML, pure: its lines kept as lines
function AnkiExport.plainHtml(text)
    text = trim((text or ""):gsub("\r\n?", "\n"))
    return (text:gsub('[&<>"]', ESCAPES):gsub("\n", "<br>"))
end

--- HTML on one line, pure (a row of the file is one line): a line break
--- inside a code block becomes <br>, any other is white space HTML does not
--- show; a lone paragraph loses its wrapper, so a one-line answer is a bare
--- line in the field
function AnkiExport.oneLine(html)
    html = (html or ""):gsub("\r", "")
    html = html:gsub("(<pre[^>]*>)(.-)(</pre>)", function(open, body, close)
        return open .. (body:gsub("\n", "<br>")) .. close
    end)
    html = trim((html:gsub("%s*\n%s*", " ")))
    local inner = html:match("^<p>(.*)</p>$")
    if inner and not inner:find("<p[ >]") and not inner:find("</p>", 1, true) then
        return inner
    end
    return html
end

--- How KOReader's own note window reads a note, pure: "md", "html" or nil
--- (plain text): the format named on the annotation, else its first character
--- (ReaderHighlight:showHighlightNoteOrDialog)
function AnkiExport.noteFormat(annotation)
    local named = annotation.note_format
    if named == "md" or named == "html" then return named end
    if named ~= nil then return nil end
    local first = (annotation.note or ""):gsub("^%s*", ""):sub(1, 1)
    if first == "<" then return "html" end
    if first == "#" or first == "*" or first == "[" then return "md" end
    return nil
end

--- The test for "this saved answer goes into the export", from the set of
--- ticked action ids. An answer whose action was not recorded follows its
--- kind: a translation goes with Translate, a dictionary answer with Dictionary
function AnkiExport.wanted(ticked)
    return function(piece)
        if piece.action then return ticked[piece.action] == true end
        return (piece.kind == "translate" and ticked.translate == true)
            or (piece.kind == "dictionary" and ticked.dictionary == true)
            or false
    end
end

local KIND_NAME = {
    translate = function() return _("Translate") end,
    dictionary = function() return _("Dictionary") end,
}

-- What a saved answer is called in the Kind column: its action as the reader saw it
local function kindName(piece)
    if piece.action_name then return piece.action_name end
    local named = KIND_NAME[piece.kind]
    return named and named() or _("Chat")
end

--- One word for Anki's tag list (tags are separated by spaces), pure
function AnkiExport.tag(text)
    return (trim(text or ""):gsub("%s+", "_"):gsub('["\t]', ""))
end

-- A saved answer's tag: a built-in action's own id, else its name as one word
local function kindTag(piece)
    if piece.action and piece.action:find("^[%l_]+$") then return piece.action end
    return AnkiExport.tag(kindName(piece)):lower()
end

local BLOCKS = {
    p = true, ul = true, ol = true, pre = true, blockquote = true, table = true, div = true,
    h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true, hr = true,
}

-- Pieces of HTML one under the other: a blank line between two that are
-- lines of text, nothing where a block already stands apart
local function stack(parts)
    local out = {}
    for i, part in ipairs(parts) do
        if i > 1 then
            local before = parts[i - 1]:match("</(%w+)>%s*$")
            local after = part:match("^%s*<(%w+)")
            if not (BLOCKS[before or ""] or BLOCKS[after or ""]) then out[#out + 1] = "<br><br>" end
        end
        out[#out + 1] = part
    end
    return table.concat(out)
end

--- The headword of the row's own word, pure (B794): the entry word of the
--- first definition kept from the dictionary for the highlighted passage
--- itself, among the answers that go into the export. A definition kept from
--- a lookup made onward inside the dictionary (`onward`, B800) is another
--- word's: its headword is a label in the note, never the row's.
function AnkiExport.headword(pieces, wanted)
    for _idx, piece in ipairs(pieces or {}) do
        if type(piece.headword) == "string" and piece.headword ~= "" and not piece.onward and wanted(piece) then
            return piece.headword
        end
    end
    return nil
end

-- The stretches of the note that are the row's own headword on a line of its
-- own, as the plugin wrote it above a definition (the word, in bold where
-- Markdown allows): { from, to } in bytes, in the note's order. By the
-- record's place for the line, so a definition the reader corrected since
-- still loses it; a line they rewrote is theirs.
local function headwordLines(note, pieces, headword, same)
    local cuts = {}
    if not headword then return cuts end
    for _idx, piece in ipairs(pieces) do
        local lead = piece.lead
        if type(piece.headword) == "string" and not piece.onward and type(lead) == "number" and lead > 0
                and type(piece.from) == "number" and same(piece.headword, headword) then
            local line = note:sub(piece.from, piece.from + lead - 1)
            if line:sub(-2) == "\n\n" and (line:sub(1, -3) == piece.headword
                    or line:sub(1, -3) == "**" .. piece.headword .. "**") then
                cuts[#cuts + 1] = { from = piece.from, to = piece.from + lead - 1 }
            end
        end
    end
    return cuts
end

--- The note as the card's back, pure but for `opts.markdown`: the note as it
--- reads now, cut into the saved answers that still stand as saved and the
--- words around them. A standing answer of an action left out of the export
--- is left out; a standing translation is its lines; a standing chat or
--- dictionary answer is drawn as Markdown; every other stretch (the reader's
--- own words, an answer they corrected) follows the note's own format. The
--- line that shows the row's own headword is left out (`opts.headword`): on a
--- card the headword goes with the word, in its own column.
-- @param annotation table { note, note_format }
-- @param pieces table HighlightNote.piecesOf: every answer on record, a standing one with its text
-- @param opts table { wanted = function(piece), markdown = function(text) -> html|nil,
--   headword = the row's own headword (AnkiExport.headword), same = function(a, b) the same word }
function AnkiExport.back(annotation, pieces, opts)
    local whole = annotation.note
    local format = AnkiExport.noteFormat(annotation)
    local cuts = headwordLines(whole, pieces, opts.headword, opts.same or function(a, b) return a == b end)
    -- the note's bytes from..to without the headword's lines
    local note = { sub = function(_self, from, to)
        to = to or #whole
        local out, at = {}, from
        for _idx, cut in ipairs(cuts) do
            if cut.to >= at and cut.from <= to then
                out[#out + 1] = whole:sub(at, cut.from - 1)
                at = cut.to + 1
            end
        end
        out[#out + 1] = whole:sub(at, to)
        return table.concat(out)
    end }
    local function markdown(text)
        local html = opts.markdown and opts.markdown(text) or nil
        return html and AnkiExport.oneLine(html) or AnkiExport.plainHtml(text)
    end
    local function own(text)
        if not text:find("%S") then return nil end
        if format == "html" then return AnkiExport.oneLine(text) end
        if format == "md" then return markdown(trim(text)) end
        return AnkiExport.plainHtml(text)
    end
    local parts, at = {}, 1
    for _idx, piece in ipairs(pieces) do
        if piece.text and type(piece.from) == "number" and piece.from >= at then
            parts[#parts + 1] = own(note:sub(at, piece.from - 1))
            if opts.wanted(piece) then
                local text = note:sub(piece.from, piece.from + #piece.text - 1)
                parts[#parts + 1] = piece.kind == "translate" and AnkiExport.plainHtml(text)
                    or markdown(text)
            end
            at = piece.from + #piece.text
        end
    end
    parts[#parts + 1] = own(note:sub(at))
    return stack(parts)
end

--- One highlight as a row of the file, or nil when it is none: no note, no
--- passage, or no saved answer of a ticked action in its note.
-- @param opts table { wanted, markdown, title = the book's title,
--   headword_mode = the reader's choice for a kept definition's headword
--   ("differs" when nil), same = function(a, b) the same word (DictButtons.sameWord) }
-- @return table|nil the cells in AnkiExport.COLUMNS' order
function AnkiExport.row(annotation, pieces, opts)
    local note, passage = annotation.note, annotation.text
    if type(note) ~= "string" or not note:find("%S") then return nil end
    if type(passage) ~= "string" or not passage:find("%S") then return nil end
    if type(pieces) ~= "table" then return nil end
    local kinds, tags, seen = {}, { "KOAssistant" }, {}
    for _idx, piece in ipairs(pieces) do
        if opts.wanted(piece) then
            local name = kindName(piece)
            if not seen[name] then
                seen[name] = true
                kinds[#kinds + 1] = name
                tags[#tags + 1] = kindTag(piece)
            end
        end
    end
    if #kinds == 0 then return nil end
    local title = opts.title or ""
    if title ~= "" then tags[#tags + 1] = AnkiExport.tag(title) end
    local page = annotation.pageref or annotation.pageno
    if page == nil and type(annotation.page) == "number" then page = annotation.page end
    -- from the record: what answered, and the day of the newest answer in the row
    local models, known, newest = {}, {}, nil
    for _idx, piece in ipairs(pieces) do
        if opts.wanted(piece) then
            local model = piece.model
            if type(model) == "string" and model:find("%S") and not known[model] then
                known[model] = true
                models[#models + 1] = model
            end
            if type(piece.at) == "number" and (not newest or piece.at > newest) then newest = piece.at end
        end
    end
    -- the row's own headword: its cell by the reader's choice, its line never in Back
    local same = opts.same or function(a, b) return a == b end
    local headword = AnkiExport.headword(pieces, opts.wanted)
    local shown = headword
    if opts.headword_mode == "never" or (opts.headword_mode ~= "always" and headword and same(headword, passage)) then
        shown = nil
    end
    return {
        tostring(annotation.datetime),
        AnkiExport.plainHtml(passage),
        AnkiExport.back(annotation, pieces, { wanted = opts.wanted, markdown = opts.markdown,
            headword = headword, same = same }),
        AnkiExport.plainHtml(title),
        AnkiExport.plainHtml(annotation.chapter or ""),
        page ~= nil and AnkiExport.plainHtml(tostring(page)) or "",
        AnkiExport.plainHtml(table.concat(kinds, ", ")),
        table.concat(tags, " "),
        AnkiExport.plainHtml(table.concat(models, ", ")),
        newest and os.date("%Y-%m-%d", newest) or "",
        shown and AnkiExport.plainHtml(shown) or "",
    }
end

--- A book's rows, in the book's own order of highlights.
-- @param pieces_of function(annotation) -> HighlightNote.piecesOf's result
function AnkiExport.rows(annotations, pieces_of, opts)
    local rows = {}
    for _idx, annotation in ipairs(annotations or {}) do
        if type(annotation) == "table" and annotation.datetime then
            local row = AnkiExport.row(annotation, pieces_of(annotation), opts)
            if row then rows[#rows + 1] = row end
        end
    end
    return rows
end

--- The names the setting before the list could hold, pure: "a, b, c" as the
--- first three columns' names, or nil and why. Read where no list is stored
--- yet, so that a reader's three names carry over into the list.
function AnkiExport.parseColumnNames(text)
    if type(text) ~= "string" then return nil, "empty" end
    local own = {}
    for chunk in (text .. ","):gmatch("([^,]*),") do
        local name = trim(chunk)
        if name == "" or name:find("[\t\r\n\"]") then return nil, "name" end
        own[#own + 1] = name
    end
    if #own ~= AnkiExport.RENAMED then return nil, "count" end
    local taken = {}
    for i = AnkiExport.RENAMED + 1, #AnkiExport.COLUMNS do taken[AnkiExport.COLUMNS[i]] = true end
    for _idx, name in ipairs(own) do
        if taken[name] then return nil, "twice" end
        taken[name] = true
    end
    return own
end

local CELL_OF = {}
for i, id in ipairs(AnkiExport.IDS) do CELL_OF[id] = i end

local HOLDS = {
    id = function() return _("the highlight's id") end,
    front = function() return _("the highlighted text") end,
    back = function() return _("the note") end,
    book = function() return _("the book's title") end,
    chapter = function() return _("the chapter") end,
    page = function() return _("the page") end,
    kind = function() return _("the actions' names") end,
    tags = function() return _("tags, the book among them") end,
    model = function() return _("what answered") end,
    saved = function() return _("the day it was saved") end,
    headword = function() return _("the dictionary's headword") end,
}

--- What a column holds, in a few words: said beside each column of the list,
--- since a column may carry any name
function AnkiExport.holds(id)
    local said = HOLDS[id]
    return said and said() or ""
end

-- The columns as they are with nothing stored
local function defaultColumns()
    local list = {}
    for i, id in ipairs(AnkiExport.IDS) do
        list[i] = { id = id, name = AnkiExport.COLUMNS[i], on = not AnkiExport.OFF_BY_DEFAULT[id], cell = i }
    end
    return list
end

--- The reader's setup of the columns, pure: EVERY column once, in the file's
--- order, each with its name, whether it is in the file (`on`) and which cell
--- of a row it shows (`cell`). From `features.anki_columns` (a list of { id,
--- name, on }) once the reader changed anything; before that the columns as
--- shipped, with the three names of the older setting read through. A stored
--- list that misses a column (one added by a later release) gets it at the
--- end, unticked; an id it does not know is dropped; a name the file cannot
--- carry or that another column has falls back to the column's own.
function AnkiExport.columns(features)
    features = features or {}
    local stored = features.anki_columns
    if type(stored) ~= "table" then
        local list = defaultColumns()
        local own = AnkiExport.parseColumnNames(features.anki_column_names)
        if own then
            for i, name in ipairs(own) do list[i].name = name end
        end
        return list
    end
    local list, seen, names = {}, {}, {}
    -- a name no other column of the list has: the stored one where the file
    -- can carry it, else the column's own
    local function free(name, own)
        name = type(name) == "string" and trim(name) or ""
        if name == "" or name:find("[\t\r\n\"]") or names[name] then name = own end
        while names[name] do name = name .. "_" end
        names[name] = true
        return name
    end
    for _idx, entry in ipairs(stored) do
        local cell = type(entry) == "table" and CELL_OF[entry.id]
        if cell and not seen[entry.id] then
            seen[entry.id] = true
            list[#list + 1] = { id = entry.id, name = free(entry.name, AnkiExport.COLUMNS[cell]),
                on = entry.on == true, cell = cell }
        end
    end
    for i, id in ipairs(AnkiExport.IDS) do
        if not seen[id] then
            list[#list + 1] = { id = id, name = free(nil, AnkiExport.COLUMNS[i]), on = false, cell = i }
        end
    end
    return list
end

--- The columns of the file, pure: the ticked ones, in order
function AnkiExport.fileColumns(features)
    local out = {}
    for _idx, column in ipairs(AnkiExport.columns(features)) do
        if column.on then out[#out + 1] = column end
    end
    return out
end

--- What the setting's row says, pure: the first three names of the file's
--- columns and how many more there are
function AnkiExport.columnsSummary(features)
    local names = {}
    for _idx, column in ipairs(AnkiExport.fileColumns(features)) do names[#names + 1] = column.name end
    local shown = table.concat(names, ", ", 1, math.min(3, #names))
    if #names > 3 then shown = shown .. " +" .. (#names - 3) end
    return shown
end

-- A copy of a setup the caller may change
local function copyColumns(columns)
    local out = {}
    for i, column in ipairs(columns) do
        out[i] = { id = column.id, name = column.name, on = column.on, cell = column.cell }
    end
    return out
end

local function indexOf(columns, id)
    for i, column in ipairs(columns) do
        if column.id == id then return i end
    end
end

--- A column ticked or unticked, pure: the new setup, or nil and "last" (a
--- file needs one column)
function AnkiExport.toggled(columns, id)
    local out = copyColumns(columns)
    local at = indexOf(out, id)
    if not at then return nil, "unknown" end
    if out[at].on then
        local others = 0
        for i, column in ipairs(out) do
            if i ~= at and column.on then others = others + 1 end
        end
        if others == 0 then return nil, "last" end
    end
    out[at].on = not out[at].on
    return out
end

--- A column moved one place up or down the list, pure
function AnkiExport.moved(columns, id, direction)
    local out = copyColumns(columns)
    local at = indexOf(out, id)
    local to = at and (direction == "up" and at - 1 or at + 1)
    if not at or to < 1 or to > #out then return out end
    out[at], out[to] = out[to], out[at]
    return out
end

--- A column given the reader's name, pure: the new setup, or nil and why
--- ("name": empty, or a tab, a line break or a quotation mark in it; "twice":
--- another column has it). An empty name is the column's own again where free.
function AnkiExport.renamed(columns, id, name)
    local out = copyColumns(columns)
    local at = indexOf(out, id)
    if not at then return nil, "unknown" end
    name = type(name) == "string" and trim(name) or ""
    if name == "" or name:find("[\t\r\n\"]") then return nil, "name" end
    for i, column in ipairs(out) do
        if i ~= at and column.name == name then return nil, "twice" end
    end
    out[at].name = name
    return out
end

--- What is stored for a setup, pure: the list of { id, name, on }, or nil for
--- the columns as shipped (nothing stored = the defaults, as before the list)
function AnkiExport.storedColumns(columns)
    local same = #columns == #AnkiExport.IDS
    local out = {}
    for i, column in ipairs(columns) do
        out[i] = { id = column.id, name = column.name, on = column.on == true }
        if same then
            same = column.id == AnkiExport.IDS[i] and column.name == AnkiExport.COLUMNS[i]
                and (column.on == true) == (not AnkiExport.OFF_BY_DEFAULT[column.id])
        end
    end
    if same then return nil end
    return out
end

-- One cell of a row: no tab and no line break can stand in it, and a cell
-- that holds a double quote is quoted the way a separated file quotes
-- (a cell that STARTS with one would otherwise be read as a quoted cell)
local function cell(value)
    value = tostring(value or ""):gsub("[\r\n]+", " "):gsub("\t", " ")
    if value:find('"', 1, true) then
        return '"' .. value:gsub('"', '""') .. '"'
    end
    return value
end

--- The file's whole text, pure: Anki's header lines, then a row a line.
-- @param rows table AnkiExport.row's results
-- @param columns table AnkiExport.fileColumns' result: the file's columns in order
-- @param empty_tags string|nil the tags column's name where it is NOT among
--   `columns` (AnkiExport.fileFor hands it over): the file then ends with an
--   empty column of that name, named as the tags. Anki takes the first column
--   no field of the note type asks for as the tags when a file names no tags
--   column or names column 0 (measured with its importer, 25.09: a book's
--   title arrived as four tags), so "no tags" has to be said with a column.
function AnkiExport.fileText(rows, columns, empty_tags)
    local names, tags_at = {}, nil
    for i, column in ipairs(columns) do
        names[i] = column.name
        if column.id == "tags" then tags_at = i end
    end
    local pad = not tags_at and type(empty_tags) == "string"
    if pad then
        names[#names + 1] = empty_tags
        tags_at = #names
    end
    local lines = {
        "#separator:tab",
        "#html:true",
        "#columns:" .. table.concat(names, "\t"),
    }
    if tags_at then lines[#lines + 1] = "#tags column:" .. tags_at end
    for _idx, row in ipairs(rows) do
        local cells = {}
        for i, column in ipairs(columns) do cells[i] = cell(row[column.cell]) end
        if pad then cells[#cells + 1] = "" end
        lines[#lines + 1] = table.concat(cells, "\t")
    end
    return table.concat(lines, "\n") .. "\n"
end

--- The file's text for the reader's setup: its ticked columns, and "no tags"
--- said Anki's way where the tags column is unticked
function AnkiExport.fileFor(rows, features)
    local file, tags_name = {}, nil
    for _idx, column in ipairs(AnkiExport.columns(features)) do
        if column.on then
            file[#file + 1] = column
        elseif column.id == "tags" then
            tags_name = column.name
        end
    end
    return AnkiExport.fileText(rows, file, tags_name)
end

--- A chat or dictionary answer's Markdown as HTML: the viewer's own
--- conversion up to the Markdown library (the passes after it only serve the
--- e-reader's page engine), with numbered lists as the answer numbered them.
--- nil when it cannot be converted (the caller then writes the text's lines).
function AnkiExport.markdown(text)
    local ok, html = pcall(function()
        local blocks = require("koassistant.ui.chatgptviewer").markdownBlocks(text, { features = {} })
        return blocks and require("koassistant.ui.list_numbers").resolve(blocks) or nil
    end)
    return ok and html or nil
end

-- The whole file or nothing: written beside its place, then moved over the old one
local function writeWhole(path, text)
    local tmp = path .. ".tmp"
    local handle, err = io.open(tmp, "w")
    if not handle then return false, err end
    local ok, write_err = handle:write(text)
    handle:close()
    if not ok then
        os.remove(tmp)
        return false, write_err
    end
    local moved, move_err = os.rename(tmp, path)
    if not moved then
        os.remove(tmp)
        return false, move_err
    end
    return true
end

-- "The same word" for a headword and a highlighted passage, as the note's own
-- line is decided (DictButtons.sameWord with the app's lowercase and, where a
-- dictionary module is at hand, its cleaning of a looked-up word)
local function sameWord(ui)
    local DictButtons = require("koassistant.ui.dict_buttons")
    local how = {}
    local ok, parser = pcall(require, "koassistant.xray.xray_parser")
    if ok and type(parser) == "table" then how.fold = parser.foldCase end
    local dictionary = ui and ui.dictionary
    if dictionary and dictionary.cleanSelection then
        how.clean = function(word) return dictionary:cleanSelection(word) end
    end
    return function(a, b) return DictButtons.sameWord(a, b, how) end
end

-- A book's rows: the open book's live highlights, a closed book's from its own file
local function bookRows(file, title, ui, ticked, features)
    local annotations
    if ui and ui.document and ui.document.file == file and ui.annotation then
        annotations = ui.annotation.annotations
    else
        annotations = require("koassistant.request.context_extractor").readSidecarAnnotations(file)
    end
    local HighlightNote = require("koassistant.chat.highlight_note")
    local ds = require("koassistant.storage.doc_settings").resolve(file, ui)
    return AnkiExport.rows(annotations, function(annotation)
        return HighlightNote.piecesOf(ds, annotation)
    end, { wanted = AnkiExport.wanted(ticked), markdown = AnkiExport.markdown, title = title,
        headword_mode = require("koassistant.ui.dict_buttons").headwordMode((features or {}).dict_note_headword),
        same = sameWord(ui) })
end

--- Write ONE file with the saved answers of every book handed over (B788; the
--- reader of discussion 127: one file, the books told apart in Anki by their
--- tag). The books' rows one after the other in the order given, each row
--- with its book in the Book column and as a tag; the ids are the per-book
--- file's (a highlight's creation time), so importing both adds nothing twice.
--- A book with no saved answer on record is not read any further than its
--- own small settings file.
-- @param opts table { books = { { file, title }, ... }, title_of = function(file) for a book
--   handed over without a title (asked only for a book that has rows), ui, features, dir }
-- @return table|nil { path, count, books = how many books have rows }; nil and "none" when no
--   book has a saved answer to export, nil and the error's text when the file could not be written
function AnkiExport.forAllBooks(opts)
    local features = opts.features or {}
    local HighlightNote = require("koassistant.chat.highlight_note")
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local ticked = require("koassistant.core.constants").resolveAnkiExportActions(features.anki_export_actions)
    local rows, books = {}, 0
    for _idx, book in ipairs(opts.books or {}) do
        local ok, ds = pcall(SafeDocSettings.resolve, book.file, opts.ui)
        local record = ok and ds and ds:readSetting(HighlightNote.RECORD_KEY)
        if type(record) == "table" and next(record) ~= nil then
            local title = book.title
            if (not title or title == "") and opts.title_of then title = opts.title_of(book.file) end
            local own = bookRows(book.file, title or "", opts.ui, ticked, features)
            if #own > 0 then
                books = books + 1
                for _i, row in ipairs(own) do rows[#rows + 1] = row end
            end
        end
    end
    if #rows == 0 then return nil, "none" end
    local path = opts.dir .. "/" .. require("koassistant.chat.export").getAnkiAllFilename()
    local ok, err = writeWhole(path, AnkiExport.fileFor(rows, features))
    if not ok then return nil, tostring(err) end
    return { path = path, count = #rows, books = books }
end

--- Write a book's file.
-- @param opts table { file = the book's path, ui = the reader or file browser,
--   features, title = the book's title, dir = the folder to write into }
-- @return table|nil { path, count }; nil and "none" when the book has no
--   saved answer to export, nil and the error's text when the file could not be written
function AnkiExport.forBook(opts)
    local features = opts.features or {}
    local ticked = require("koassistant.core.constants").resolveAnkiExportActions(features.anki_export_actions)
    local rows = bookRows(opts.file, opts.title, opts.ui, ticked, features)
    if #rows == 0 then return nil, "none" end
    local path = opts.dir .. "/" .. require("koassistant.chat.export").getAnkiFilename(opts.title)
    local ok, err = writeWhole(path, AnkiExport.fileFor(rows, features))
    if not ok then return nil, tostring(err) end
    return { path = path, count = #rows }
end

return AnkiExport
