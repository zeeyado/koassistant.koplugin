--[[--
A note saved on a passage of the book: KOReader's own highlight with
KOReader's own note, written without KOReader's note editor.

THE writer for every door that keeps an answer with the selection (the chat
windows' Save to Note and +Note, the minimal popup's mark, the automatic
save). What `save` does is what KOReader's "Edit note" dialog does when its
Save is tapped (ReaderBookmark:setBookmarkNote): the note on the annotation,
the note written into a PDF that keeps its highlights, the counters' event,
the change time, the page drawn again. `remove` takes one saved answer back
out. Nothing else in the plugin writes a highlight or a note.

A passage that is already a highlight gets the note, never a second highlight
over the first (KOReader's own translator does the same with the highlight it
was opened from). A highlight that already has a note keeps it: the new text
goes after a blank line, as KOReader's editor joins a text it is handed.

A part of a page picked as a picture (Select from Page Image, B1101) is a passage like
any other, but for its text: a scan has none. Its highlight says what was picked
("Word on page 14") until its words are read, and then has them (`opts.words`,
giveText): KOReader's lists, an export and the Anki file know it by them.

Which answers the plugin wrote is recorded per book (RECORD_KEY, in the book's
plugin settings file), by the annotation's creation time: KOReader's own
identity for an annotation, kept when a highlight is extended, while a field
of ours on the item would be lost there (the item is rebuilt from a fixed list
of fields). A line holds one PIECE per saved answer: its kind, the action the
answer came from, when, where it sits in the note and its fingerprint. So a
reader of the record can take the translation alone out of a note that holds
more, can say which action wrote a piece whatever the note's own text shows,
and can tell a piece the reader has changed since, which is then the reader's
(recordOf). Nothing is added to the note's text.

Two things read the record when a kept passage is tapped. KOReader shows a
note in its small plain-text window or in its large one that draws Markdown,
by the annotation's `note_format` or, without one, by the note's first
character: the plugin names the format of a note that is its own and holds
answers written in Markdown (wantsMarkdown, keepFormat), and the mark then
stays through what the reader changes in the note, until the note is gone.
And a note the plugin saved an answer in opens in the plugin's own popup
(piecesOf, popupParts), whatever action the answer came from, with the note's
buttons one tap further (editExisting, deleteNote, deleteHighlight: KOReader's
own, done here). Both follow what the note was MADE of, not whether the
reader has edited it since: an answer does not lose its formatting or its
popup to a word added under it.

"Edit before saving…" (edit) is KOReader's note editor with the answer filled
in. What its Save writes is recorded and formatted as a save at once would
be: the answer counts as the plugin's while it stands as proposed, and what
the reader changed there is theirs.
]]

local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")

local HighlightNote = {}

--- The per-book record:
--- { [annotation.datetime] = { md, parts = { { kind, action, action_name, model, provider, chat, headword, onward, lead, at, from, len, sum }, ... } } }
--- `action` = the action's id where the request named one, `action_name` = its
--- name as the reader saw it then (an id of the reader's own action can come to
--- mean another one, a name is in the language of that day: the pair says both).
--- `model`, `provider` = what answered (kept since v0.26; an answer saved before
--- has neither): where an answer came from, for a reader who asks (sourceText).
--- `chat` = the id of the chat the answer came from, the one it is saved under
--- when it is saved (a chat window's chats are, by default; a translation or a
--- lookup is not, and its id then names nothing): the way back, no door yet.
--- `md` (on the line) = the plugin named this note's format for KOReader
--- (keepFormat): only such a mark is the plugin's to take back.
--- `lead` = how many bytes of the piece stand before the answer (the line that
--- names the action, in a note saved as Question + Response; the headword's
--- line above a definition): the answer alone is the piece from there on.
--- 0 = the piece is the answer; absent = the piece is questions and answers,
--- or was saved before this field.
--- `headword` = the dictionary's entry word of a definition kept from
--- KOReader's dictionary (B794), whether or not the note shows it;
--- `onward` = that definition came from a lookup made inside another
--- dictionary window (B800): another word's than the passage's own.
HighlightNote.RECORD_KEY = "koassistant_written_notes"

--- A fingerprint of a text (its length and an Adler sum): enough to tell a
--- text that changed since, with nothing of the text kept. Pure.
function HighlightNote.fingerprint(text)
    if type(text) ~= "string" then return nil end
    local a, b = 1, 0
    for i = 1, #text do
        a = (a + text:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return #text .. ":" .. (b * 65536 + a)
end

-- KOReader's own rule for "the same annotation" (ReaderAnnotation:getMatchFunc)
-- without the creation time, which a selection does not have. Spelled out: its
-- function reads pos0.x of the item it is given, and a page bookmark has none.
local function samePassage(rolling, passage, item)
    if not (item.drawer and item.pos0 and item.pos1) then return false end
    if rolling then
        return passage.pos0 == item.pos0 and passage.pos1 == item.pos1
    end
    local a0, a1, b0, b1 = passage.pos0, passage.pos1, item.pos0, item.pos1
    if type(a0) ~= "table" or type(a1) ~= "table" or type(b0) ~= "table" or type(b1) ~= "table" then
        return false
    end
    return a0.page == b0.page and a0.x == b0.x and a0.y == b0.y and a1.x == b1.x and a1.y == b1.y
end

-- A page of a PDF or DjVu keeps where the finger was, another place at every touch, so
-- the same words are known by where they are drawn: as many rectangles, each with its
-- sides where the other's are, by less than half a letter. (How high one is depends on
-- who found the words.)
local function sameBoxes(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a == 0 or #a ~= #b then return false end
    for i, p in ipairs(a) do
        local q = b[i]
        local least, most = math.min(p.h, q.h), math.max(p.h, q.h)
        if math.abs(p.x - q.x) > least * 0.3 or math.abs(p.x + p.w - q.x - q.w) > least * 0.3
                or math.abs(p.y + p.h / 2 - q.y - q.h / 2) > least * 0.4 or most > least * 2 then
            return false
        end
    end
    return true
end

local function samePlace(passage, item)
    if not item.drawer then return false end
    local from, to = passage.pos0.page, passage.pos1.page
    if from ~= item.pos0.page or to ~= item.pos1.page then return false end
    if from == to then return sameBoxes(passage.pboxes, item.pboxes) end
    -- (a highlight over pages keeps them page by page)
    for page = from, to do
        local a, b = passage.ext and passage.ext[page], item.ext and item.ext[page]
        if not (a and b and sameBoxes(a.pboxes, b.pboxes)) then return false end
    end
    return true
end

--- The highlight that IS this passage, when the reader has one
-- @return number|nil its index in the book's annotations
function HighlightNote.find(ui, passage)
    local list = ui and ui.annotation and ui.annotation.annotations
    if not (list and passage and passage.pos0 and passage.pos1) then return nil end
    local rolling = ui.rolling ~= nil
    for index, item in ipairs(list) do
        if samePassage(rolling, passage, item) then return index end
    end
    if rolling or type(passage.pos0) ~= "table" or type(passage.pos1) ~= "table" then return nil end
    for index, item in ipairs(list) do
        if samePlace(passage, item) then return index end
    end
    return nil
end

local function copy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

-- The passage as KOReader's own Add note would save it: the punctuation around
-- a selection that already is a sentence segment taken in (reflowable books).
-- nil when nothing changes.
local function extended(ui, selection)
    local doc = ui.rolling and ui.document
    if not (doc and doc.extendXPointersToSentenceSegment) then return nil end
    local wider = doc:extendXPointersToSentenceSegment(selection.pos0, selection.pos1)
    if not wider then return nil end
    local passage = copy(selection)
    passage.pos0, passage.pos1, passage.text = wider.pos0, wider.pos1, wider.text
    return passage
end

local function noPassage(ui, selection)
    if not (ui and ui.highlight and ui.annotation and ui.annotation.annotations) then return "no_reader" end
    if not (selection and selection.pos0 and selection.pos1) then return "no_selection" end
    return nil
end

local function unusable(ui, selection, text)
    local why = noPassage(ui, selection)
    if why then return why end
    if type(text) ~= "string" or not text:find("%S") then return "no_text" end
    return nil
end

-- The reader's highlight of this passage: as selected first, then as KOReader
-- would extend it (a passage saved before was saved extended). An existing
-- highlight's ends are never changed.
local function existing(ui, selection, wider)
    return HighlightNote.find(ui, selection) or (wider and HighlightNote.find(ui, wider)) or nil
end

local function bookStore(ui, opts)
    if opts.store ~= nil then return opts.store end
    local path = ui.document and ui.document.file
    if not path then return nil end
    return require("koassistant.storage.doc_settings").resolve(path, ui)
end

-- The pieces of a record's line that stand in `note` as they were written, in
-- the note's order, each with its text. A piece the reader has changed, or
-- that an edit before it has moved, is not among them: it is the reader's now.
local function stored(part)
    return { kind = part.kind, action = part.action, action_name = part.action_name,
        model = part.model, provider = part.provider, chat = part.chat,
        headword = part.headword, onward = part.onward,
        lead = part.lead, at = part.at, from = part.from, len = part.len, sum = part.sum }
end

-- The text of a recorded piece where it still stands in `note` as written, else nil
local function standing(part, note)
    if type(note) ~= "string" or type(part.from) ~= "number" or type(part.len) ~= "number" then return nil end
    local text = note:sub(part.from, part.from + part.len - 1)
    if #text == part.len and HighlightNote.fingerprint(text) == part.sum then return text end
    return nil
end

local function intact(line, note)
    local out = {}
    if type(line) ~= "table" or type(line.parts) ~= "table" then return out end
    for _idx, part in ipairs(line.parts) do
        local text = type(part) == "table" and standing(part, note) or nil
        if text then
            local piece = stored(part)
            piece.text = text
            out[#out + 1] = piece
        end
    end
    return out
end

local function name(value)
    return type(value) == "string" and value ~= "" and value or nil
end

local function readRecord(ds)
    local all = ds:readSetting(HighlightNote.RECORD_KEY)
    if type(all) ~= "table" then all = {} end
    return all
end

-- A piece of the record for the text just written at the end of the note.
-- `who` = the save's own opts (kind, action, action_name, model, provider, chat, headword,
-- onward), `old` = the note the highlight had before. The lines of highlights that are gone
-- go with them.
local function remember(ds, annotations, annotation, who, old, text)
    if not (ds and annotation.datetime) then return end
    local all = readRecord(ds)
    local live = {}
    for _idx, item in ipairs(annotations) do
        if item.datetime then live[item.datetime] = true end
    end
    for stamp in pairs(all) do
        if not live[stamp] then all[stamp] = nil end
    end
    local line = all[annotation.datetime]
    local parts = {}
    for _idx, part in ipairs(intact(line, old)) do
        parts[#parts + 1] = stored(part)
    end
    parts[#parts + 1] = {
        kind = who.kind,
        action = name(who.action),
        action_name = name(who.action_name),
        model = name(who.model),
        provider = name(who.provider),
        chat = name(who.chat),
        headword = name(who.headword),
        onward = who.onward == true or nil,
        lead = type(who.lead) == "number" and who.lead >= 0 and who.lead < #text and who.lead or nil,
        at = os.time(),
        from = old and (#old + 3) or 1,
        len = #text,
        sum = HighlightNote.fingerprint(text),
    }
    all[annotation.datetime] = { parts = parts, md = type(line) == "table" and line.md or nil }
    ds:saveSetting(HighlightNote.RECORD_KEY, all)
end

-- The piece of `text` at the note's end leaves the record (its note left the highlight)
local function forget(ds, annotation, old, text, whole)
    if not (ds and annotation.datetime) then return end
    local all = readRecord(ds)
    local line = all[annotation.datetime]
    if type(line) ~= "table" then return end
    local parts = {}
    if not whole then
        local sum, from = HighlightNote.fingerprint(text), #old - #text + 1
        for _idx, part in ipairs(intact(line, old)) do
            if not (part.sum == sum and part.from == from) then parts[#parts + 1] = stored(part) end
        end
    end
    -- a line with no piece left stays while it holds the format's mark: the
    -- mark is taken back by keepFormat, which needs to know it was the plugin's
    all[annotation.datetime] = (#parts > 0 or (line.md and not whole)) and { parts = parts, md = line.md } or nil
    ds:saveSetting(HighlightNote.RECORD_KEY, all)
end

--- What the record says of an annotation's note.
-- @param ds the book's settings object (SafeDocSettings.resolve)
-- @return string|nil "ours" (every word of the note is the plugin's, as left),
--   "mixed" (it holds the plugin's pieces and other words), "changed" (a line
--   exists and no piece stands as written: the reader's now), nil (no line)
-- @return table the plugin's pieces that stand as written, in the note's
--   order: { kind, action, action_name, lead, at, from, len, text }
function HighlightNote.recordOf(ds, annotation)
    if not (ds and annotation and annotation.datetime) then return nil, {} end
    local line = readRecord(ds)[annotation.datetime]
    if type(line) ~= "table" then return nil, {} end
    return HighlightNote.stateOf(line, annotation.note)
end

--- What a record's line says of a note's text, pure: recordOf's two results
--- for a line that exists ("ours" | "mixed" | "changed", and the pieces that
--- stand as written).
function HighlightNote.stateOf(line, note)
    local parts = intact(line, note)
    if #parts == 0 then return "changed", parts end
    -- what stands between and around the pieces: white space, or someone's words
    local rest, at = {}, 1
    for _idx, part in ipairs(parts) do
        rest[#rest + 1] = note:sub(at, part.from - 1)
        at = part.from + part.len
    end
    rest[#rest + 1] = note:sub(at)
    if table.concat(rest):find("%S") then return "mixed", parts end
    return "ours", parts
end

--- Every answer on record for an annotation's note, in the note's order,
--- whether or not it still stands as it was saved: what the note was MADE of,
--- whatever the reader has done to it since. A piece that stands carries its
--- `text` (recordOf reports those alone); one the reader rewrote, or that
--- their words before it moved, has none.
-- @return table|nil { kind, action, action_name, model, provider, chat, headword, onward, lead, at, from, len, text }, ...;
--   nil = the plugin has saved nothing in this note
function HighlightNote.piecesOf(ds, annotation)
    if not (ds and annotation and annotation.datetime) then return nil end
    local line = readRecord(ds)[annotation.datetime]
    if type(line) ~= "table" or type(line.parts) ~= "table" then return nil end
    local out = {}
    for _idx, part in ipairs(line.parts) do
        if type(part) == "table" then
            local piece = stored(part)
            piece.text = standing(part, annotation.note)
            out[#out + 1] = piece
        end
    end
    return out
end

--- The saved answer a passage's note ends with, where it stands there as
--- saved: what the next answer kept on that passage will follow. For a caller
--- that labels its answers (a definition's headword) and asks whether the
--- label already stands. nil = no note, no record, or the reader's own words
--- (or a changed answer) end the note.
-- @param opts { extend, store } as save's
function HighlightNote.endsWith(ui, selection, opts)
    opts = opts or {}
    if unusable(ui, selection, "-") then return nil end
    local index = existing(ui, selection, opts.extend and extended(ui, selection) or nil)
    local annotation = index and ui.annotation.annotations[index]
    local note = annotation and annotation.note
    if type(note) ~= "string" or note == "" then return nil end
    local ok, pieces = pcall(HighlightNote.piecesOf, bookStore(ui, opts), annotation)
    local last = ok and type(pieces) == "table" and pieces[#pieces] or nil
    if last and last.text and type(last.from) == "number" and last.from + #last.text - 1 == #note then
        return last
    end
    return nil
end

--- The kinds of answer that are written in Markdown (a chat window's answers
--- and a dictionary window's). A translation is the passage in another
--- language: lines, not Markdown.
HighlightNote.MARKDOWN_KINDS = { chat = true, dictionary = true }

--- Whether KOReader should draw a note as Markdown, pure: the note is the
--- plugin's alone, it holds an answer written in Markdown, and nothing else in
--- it would be spoiled by Markdown, which reads one line break as a space (a
--- translation of several lines kept on the same passage would run together).
--- A note of translations alone stays plain text: KOReader shows that in its
--- small window, where a line or two belong, and its large one covers the page.
-- @param state, parts what recordOf returned
function HighlightNote.wantsMarkdown(state, parts)
    if state ~= "ours" or type(parts) ~= "table" then return false end
    local any = false
    for _idx, part in ipairs(parts) do
        if HighlightNote.MARKDOWN_KINDS[part.kind] then
            any = true
        elseif type(part.text) == "string" and part.text:find("[^\n]\n[^\n]") then
            return false
        end
    end
    return any
end

--- Name the note's format for KOReader, or take the plugin's own mark back,
--- as the note is NOW (after a save, after a removal, after KOReader's editor
--- saved an answer the reader looked over first, and when the passage is
--- tapped). KOReader reads `annotation.note_format` when it shows a note
--- ("md" = its large window with the Markdown drawn; nil = its guess from the
--- note's first character) and keeps the field through its own Edit note.
---
--- The mark is set for a note the plugin's own write leaves wanting it
--- (wantsMarkdown). From then on what the reader changes in the note does not
--- take it back: they change it in KOReader's editor, on the answer's
--- Markdown source, and an answer that shows its asterisks again because a
--- line was added under it is the worse fault. The mark goes when the note is
--- gone, and when the note is the plugin's alone again with nothing written
--- in Markdown left in it (the explanation taken back out of a note that
--- also holds a translation). A format the plugin did not set is never touched.
-- @param written the note as the plugin's write left it, where the reader could
--   change it before it was saved (KOReader's editor): the format is decided
--   as for a save at once. nil = the note as it is
-- @return string|nil "set" | "cleared" (nil = nothing changed)
function HighlightNote.keepFormat(ds, annotation, written)
    if not (ds and annotation and annotation.datetime) then return nil end
    local all = readRecord(ds)
    local line = all[annotation.datetime]
    if type(line) ~= "table" then return nil end
    local note = annotation.note
    if not (type(note) == "string" and note:find("%S")) then
        -- The note is gone (deleted in KOReader's window, or saved blank):
        -- nothing of the plugin's is left on this highlight, so its mark and
        -- its line go. A note the reader writes there later is theirs alone.
        local marked = line.md == true
        if marked and annotation.note_format == "md" then annotation.note_format = nil end
        all[annotation.datetime] = nil
        ds:saveSetting(HighlightNote.RECORD_KEY, all)
        return marked and "cleared" or nil
    end
    local state, parts = HighlightNote.stateOf(line, note)
    local wanted = HighlightNote.wantsMarkdown(state, parts)
        or (written ~= nil and HighlightNote.wantsMarkdown(HighlightNote.stateOf(line, written)))
        -- the plugin's own mark, through the reader's changes
        or (line.md == true and state ~= "ours")
    if wanted then
        if annotation.note_format ~= nil then return nil end
        annotation.note_format = "md"
        line.md = true
        ds:saveSetting(HighlightNote.RECORD_KEY, all)
        return "set"
    end
    if not line.md then return nil end
    if annotation.note_format == "md" then annotation.note_format = nil end
    line.md = nil
    if type(line.parts) ~= "table" or #line.parts == 0 then all[annotation.datetime] = nil end
    ds:saveSetting(HighlightNote.RECORD_KEY, all)
    return "cleared"
end

--- Whether a tap on a kept passage shows its note in the plugin's own popup,
--- pure: the pieces to hand the popup, or nil = KOReader's own note window
--- opens, as for any note. Every note the plugin has saved an answer in opens
--- there, whatever action the answer came from and however a NEW answer of
--- that action is shown: the Minimal Popup list and its mode say how an answer
--- arrives, and a saved one is shown again at no cost. It goes by what the
--- note was made of (piecesOf), so a note the reader has written in since, or
--- whose answer they corrected, still opens there, shown as it is now.
--- `kept_answer_popup` is the reader's switch (Show Saved Answers in the
--- Minimal Popup), on unless turned off.
-- @param pieces what piecesOf returned
-- @param features the reader's settings
function HighlightNote.popupParts(pieces, features)
    features = features or {}
    if features.kept_answer_popup == false then return nil end
    if type(pieces) ~= "table" or #pieces == 0 then return nil end
    return pieces
end

--- Where a note's saved answers came from, a line each, for a reader who asks
--- (the title of the popup's menu on a kept passage): what made the answer
--- (the action's name as the reader saw it, else the kind of answer), the
--- model where the record has it, the day it was saved.
-- @param pieces what piecesOf returned
-- @return string|nil
function HighlightNote.sourceText(pieces)
    if type(pieces) ~= "table" then return nil end
    local kinds = { translate = _("Translation"), dictionary = _("Dictionary answer"), chat = _("AI answer") }
    local lines = {}
    for _idx, piece in ipairs(pieces) do
        local bits = { name(piece.action_name) or kinds[piece.kind] or kinds.chat }
        if name(piece.model) then bits[#bits + 1] = piece.model end
        if type(piece.at) == "number" then bits[#bits + 1] = os.date("%Y-%m-%d", piece.at) end
        local line = table.concat(bits, " · ")
        if line ~= lines[#lines] then lines[#lines + 1] = line end
    end
    if #lines == 0 then return nil end
    return table.concat(lines, "\n")
end

local function redraw(ui)
    require("ui/uimanager"):setDirty(ui.highlight.dialog, "ui")
end

-- KOReader makes the highlight (its style, its colour, the PDF's own copy),
-- from a table of ours: saveHighlight writes onto what it is given
local function newHighlight(ui, passage)
    local hl = ui.highlight
    hl.selected_text = passage
    local index = hl:saveHighlight(false)
    hl:clear()
    if hl.selected_text == passage then hl.selected_text = nil end
    return index
end

--- A text whose lines are lines (a dictionary's definition, a part selected
--- out of a drawn answer) as a note that is drawn as Markdown: every line a
--- paragraph of its own, since one line break is a space there. Pure.
function HighlightNote.linesAsParagraphs(text)
    if type(text) ~= "string" then return "" end
    local lines = {}
    for raw in (text .. "\n"):gmatch("(.-)\n") do
        local line = raw:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" then lines[#lines + 1] = line end
    end
    return table.concat(lines, "\n\n")
end

--- Save `text` as the note of the selection's highlight, at once.
-- @param ui the reader (ReaderUI)
-- @param selection { pos0, pos1, text, sboxes, pboxes, ext, drawer, color } as captured at the selection; never written to
-- @param text the note
-- @param opts { extend = the passage as KOReader's Add note saves it (not for a looked-up word),
--               kind = "translate" | "dictionary" | "chat",
--               action = the id of the action the answer came from, action_name = its name as shown,
--               model, provider = what answered,
--               chat = the id of the chat it came from,
--               headword = a kept definition's entry word, onward = it is another word's than the passage's,
--               lead = how many bytes of `text` stand before the answer (all eight optional),
--               words = function(annotation), for a passage whose text only says what it is:
--               called once its note is there, it reads the words and hands them to giveText,
--               store = the book's settings object (tests) }
-- @return table|nil { index, annotation, text = what was written, created = a highlight was made,
--                     appended = it had a note, already = nothing to write }
-- @return string|nil why not: "no_reader" | "no_selection" | "no_text" | "no_highlight"
function HighlightNote.save(ui, selection, text, opts)
    opts = opts or {}
    local why = unusable(ui, selection, text)
    if why then return nil, why end
    text = text:gsub("%s+$", "")
    local hl = ui.highlight
    local wider = opts.extend and extended(ui, selection) or nil
    local index = existing(ui, selection, wider)
    local created = false
    if not index then
        index = newHighlight(ui, copy(wider or selection))
        if not index then return nil, "no_highlight" end
        created = true
    end
    local annotation = ui.annotation.annotations[index]
    local old = annotation.note
    if old == "" then old = nil end
    if old and old:find(text, 1, true) then
        return { index = index, annotation = annotation, text = text, created = false, appended = false, already = true }
    end

    -- KOReader's "Edit note" Save, step for step
    annotation.note = old and (old .. "\n\n" .. text) or text
    hl:writePdfAnnotation("content", annotation, annotation.note)
    if old then
        ui.annotation:onAnnotationsModified({ annotation })
    else
        local Event = require("ui/event")
        ui:handleEvent(Event:new("AnnotationsModified",
            { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
    end
    redraw(ui)

    local ds = bookStore(ui, opts)
    local ok, err = pcall(function()
        remember(ds, ui.annotation.annotations, annotation, opts, old, text)
        HighlightNote.keepFormat(ds, annotation)
    end)
    if not ok then logger.warn("KOAssistant: the note was saved, its record was not:", err) end
    if opts.words then opts.words(annotation) end
    return { index = index, annotation = annotation, text = text, created = created, appended = old ~= nil, already = false }
end

--- The passage as a highlight with no note, as KOReader's own Highlight makes
--- one (the dictionary popup's button of that name, the row of the menu on a
--- picked part of a page). One the reader has already stays as it is.
-- @return table|nil { annotation, marked = true, created = false where the passage was a highlight before }
-- @return string|nil why not: "no_reader" | "no_selection" | "no_highlight"
function HighlightNote.mark(ui, selection)
    local why = noPassage(ui, selection)
    if why then return nil, why end
    local index = existing(ui, selection)
    local created = index == nil
    if created then
        index = newHighlight(ui, copy(selection))
        if not index then return nil, "no_highlight" end
    end
    return { annotation = ui.annotation.annotations[index], marked = true, created = created }
end

--- KOReader's Select on a passage: a highlight of KOReader's own marks where it begins,
--- and the sign in the corner says that KOReader waits for the end. Who picks the end
--- calls `finish` (page_hold.lua).
-- @return table|nil that highlight, KOReader's annotation
function HighlightNote.begin(ui, selection)
    if noPassage(ui, selection) then return nil end
    local hl = ui.highlight
    if hl.select_mode then
        -- (one that waits already: KOReader knows of one alone)
        local open = ui.annotation.annotations[hl.highlight_idx]
        hl.select_mode = false
        if open and open.is_tmp then hl:deleteHighlight(hl.highlight_idx) end
    end
    hl.selected_text = copy(selection)
    hl:startSelection()
    hl:clear()
    hl.selected_text = nil
    redraw(ui)
    return ui.annotation.annotations[hl.highlight_idx]
end

--- Whether KOReader still waits (a tap on that highlight, or on the sign, ends it).
--- Where a bookmark made since has moved the highlight in its list, KOReader is told.
function HighlightNote.isOpen(ui, annotation)
    local hl = ui and ui.highlight
    if not (hl and hl.select_mode) then return false end
    for index, item in ipairs(ui.annotation.annotations) do
        if item == annotation then
            hl.highlight_idx = index
            return true
        end
    end
    return false
end

--- The end was picked: the highlight that marked the beginning goes, as KOReader's does.
function HighlightNote.finish(ui, annotation)
    if not HighlightNote.isOpen(ui, annotation) then return end
    ui.highlight.select_mode = false
    ui.highlight:deleteHighlight(ui.highlight.highlight_idx)
end

--- Whether a highlight of the open book has no words yet: its text says what was picked
--- (`called`), or nothing at all, as one KOReader made on a page without text.
function HighlightNote.isWordless(ui, annotation, called)
    if not (ui and ui.document) then return false end
    for _idx, item in ipairs(ui.annotation and ui.annotation.annotations or {}) do
        if item == annotation then
            local text = annotation.text or ""
            return text == called or not text:find("%S")
        end
    end
    return false
end

--- The words of such a highlight, as KOReader's own "Edit text" writes them.
-- @return boolean  false where it has others by now, or is gone: nothing is written
function HighlightNote.giveText(ui, annotation, text, called)
    if not HighlightNote.isWordless(ui, annotation, called) then return false end
    annotation.text = require("util").cleanupSelectedText(text)
    ui.annotation:onAnnotationsModified({ annotation })
    return true
end

--- Take a saved answer back out (the popup's tick tapped again): the
--- highlight too when the save made it and its note is still that answer
--- alone, else the answer's text from the end of the note, as KOReader's own
--- "Delete note" does it. A note that is no longer as the save left it is not
--- touched. A highlight that was all there was to save (mark) goes where it was
--- made for it, unless it has a note by now.
-- @param saved what save (or mark) returned
-- @return string|nil "highlight" | "note" (what was removed)
-- @return string|nil why not: "no_reader" | "gone" (the highlight is no longer there) | "changed"
function HighlightNote.remove(ui, saved, opts)
    opts = opts or {}
    if not (ui and ui.highlight and ui.annotation and ui.annotation.annotations) then return nil, "no_reader" end
    if not (saved and saved.annotation and (saved.marked or type(saved.text) == "string")) then return nil, "gone" end
    local annotation, hl, text = saved.annotation, ui.highlight, saved.text
    local index
    for i, item in ipairs(ui.annotation.annotations) do
        if item == annotation then index = i break end
    end
    if not index then return nil, "gone" end
    local note = annotation.note
    if saved.marked then
        if note and note ~= "" then return nil, "changed" end
        -- (one the reader had before stays)
        if saved.created then hl:deleteHighlight(index) end
        return "highlight"
    end
    local removed
    if note == text and saved.created then
        -- KOReader's own delete: the PDF's copy, the list, the counters, the page
        hl:deleteHighlight(index)
        removed = "highlight"
    elseif note == text then
        annotation.note = nil
        local Event = require("ui/event")
        ui:handleEvent(Event:new("AnnotationsModified",
            { annotation, nb_highlights_added = 1, nb_notes_added = -1 }))
        hl:writePdfAnnotation("content", annotation, "")
        redraw(ui)
        removed = "note"
    elseif type(note) == "string" and note:sub(-(#text + 2)) == "\n\n" .. text then
        annotation.note = note:sub(1, #note - #text - 2)
        hl:writePdfAnnotation("content", annotation, annotation.note)
        ui.annotation:onAnnotationsModified({ annotation })
        redraw(ui)
        removed = "note"
    else
        return nil, "changed"
    end
    local ds = bookStore(ui, opts)
    local ok, err = pcall(function()
        forget(ds, annotation, note, text, removed == "highlight")
        if removed ~= "highlight" then HighlightNote.keepFormat(ds, annotation) end
    end)
    if not ok then logger.warn("KOAssistant: the note was removed, its record was not:", err) end
    return removed
end

-- The newest open window that takes typing (KOReader's InputDialog; its
-- keyboard is a window of its own, over it)
local function typingWindow()
    local stack = require("ui/uimanager")._window_stack
    for i = #(type(stack) == "table" and stack or {}), 1, -1 do
        local widget = stack[i].widget
        if type(widget) == "table" and type(widget.getInputText) == "function" then return widget end
    end
end

--- KOReader's note editor with `text` filled in ("Edit before saving…"), on
--- the same highlight rule: the passage's own highlight when there is one,
--- else a new one as KOReader's Add note makes it (the reader's question
--- about the highlight's style where they have one set, the punctuation around
--- a sentence taken in; the word alone for a looked-up word). Nothing is
--- saved before the editor's Save, and its Cancel leaves no highlight behind.
---
--- What the Save writes is recorded as a save at once records it, at the
--- place the editor put the answer: the piece counts as the plugin's while it
--- stands there as proposed, and whatever the reader changed or added is
--- theirs (recordOf). The note's format is decided as for a save at once
--- (keepFormat), whatever the reader changed.
-- @param opts as save's (extend, kind, action, action_name, model, provider, chat, lead, words, store)
-- @return boolean|nil the editor is opening (after KOReader's own question, where the reader has one)
-- @return string|nil why not (as save)
function HighlightNote.edit(ui, selection, text, opts)
    opts = opts or {}
    local why = unusable(ui, selection, text)
    if why then return nil, why end
    text = text:gsub("%s+$", "")
    local hl = ui.highlight
    -- The editor as ReaderHighlight:editNote opens it, through the function it
    -- calls
    local function open(index, is_new)
        local annotation = ui.annotation.annotations[index]
        local old = annotation.note
        local heard = false
        local function saved()
            heard = true
            redraw(ui)
            local ok, err = pcall(function()
                local ds = bookStore(ui, opts)
                -- a blank editor saved leaves no note: nothing to record
                if type(annotation.note) == "string" and annotation.note ~= "" then
                    remember(ds, ui.annotation.annotations, annotation, opts, old, text)
                end
                HighlightNote.keepFormat(ds, annotation, old and (old .. "\n\n" .. text) or text)
            end)
            if not ok then logger.warn("KOAssistant: the note was saved, its record was not:", err) end
            if opts.words then opts.words(annotation) end
        end
        -- KOReader up to 2026.07 runs a caller's function once Save has written
        -- the note. Builds since 2026-12-12 drop it without a word (B1087): there
        -- the editor's window is watched instead. Both its buttons close it, and
        -- Save writes the note after that, in the same tap: a tick later a note
        -- that changed was saved, and one that did not was cancelled.
        local before = typingWindow()
        ui.bookmark:setBookmarkNote(index, is_new, text, saved)
        local editor = typingWindow()
        if not editor or editor == before then return end
        local closing = editor.onCloseWidget
        editor.onCloseWidget = function(...)
            require("ui/uimanager"):nextTick(function()
                if not heard and annotation.note ~= old then saved() end
            end)
            if closing then return closing(...) end
        end
    end
    local index = existing(ui, selection, opts.extend and extended(ui, selection) or nil)
    if index then
        open(index, false)
        return true
    end
    local passage = copy(selection)
    hl.selected_text = passage
    local function made(new_index)
        hl:clear()
        if hl.selected_text == passage then hl.selected_text = nil end
        if new_index then open(new_index, true) end
    end
    if opts.extend and hl.showHighlightPrompt then
        -- KOReader's own Add note, step for step, with the editor opened here
        hl:showHighlightPrompt(made)
        return true
    end
    -- a looked-up word, or a KOReader from before that question: its Add note of then
    index = hl:saveHighlight(opts.extend == true)
    made(index)
    if not index then return nil, "no_highlight" end
    return true
end

-- The highlight's place in the book's list as it is now (it moves when the
-- reader adds or deletes a highlight before it)
local function placeOf(ui, annotation)
    if not (ui and ui.highlight and ui.annotation and ui.annotation.annotations) then return nil, "no_reader" end
    for index, item in ipairs(ui.annotation.annotations) do
        if item == annotation then return index end
    end
    return nil, "gone"
end

--- KOReader's "Edit note", for a window of the plugin's that shows a kept note
--- (the popup's menu): KOReader's own editor on the note as it is. What the
--- reader saves there is read against the record at the next tap, as after
--- KOReader's own button.
-- @return boolean|nil the editor is opening
-- @return string|nil why not: "no_reader" | "gone" (the highlight is no longer there)
function HighlightNote.editExisting(ui, annotation)
    local index, why = placeOf(ui, annotation)
    if not index then return nil, why end
    ui.highlight:editNote(index)
    return true
end

--- KOReader's "Delete note", step for step: the note leaves the highlight,
--- which stays. The plugin's record of the note goes with it, and the format
--- it named (keepFormat).
-- @param opts { store = the book's settings object (tests) }
-- @return boolean|nil removed
-- @return string|nil why not (as editExisting)
function HighlightNote.deleteNote(ui, annotation, opts)
    local index, why = placeOf(ui, annotation)
    if not index then return nil, why end
    annotation.note = nil
    local Event = require("ui/event")
    ui:handleEvent(Event:new("AnnotationsModified",
        { annotation, nb_highlights_added = 1, nb_notes_added = -1 }))
    ui.highlight:writePdfAnnotation("content", annotation, "")
    redraw(ui)
    local ok, err = pcall(function()
        HighlightNote.keepFormat(bookStore(ui, opts or {}), annotation)
    end)
    if not ok then logger.warn("KOAssistant: the note was deleted, its record was not:", err) end
    return true
end

--- KOReader's "Delete highlight": its own delete (the PDF's copy, the list,
--- the counters, the page), then the record's line.
-- @return boolean|nil removed
-- @return string|nil why not (as editExisting)
function HighlightNote.deleteHighlight(ui, annotation, opts)
    local index, why = placeOf(ui, annotation)
    if not index then return nil, why end
    ui.highlight:deleteHighlight(index)
    local ok, err = pcall(function()
        forget(bookStore(ui, opts or {}), annotation, nil, nil, true)
    end)
    if not ok then logger.warn("KOAssistant: the highlight was deleted, its record was not:", err) end
    return true
end

return HighlightNote
