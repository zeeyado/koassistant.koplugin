--[[--
What a text is: the Types a reader can give it, and what follows from each (B973).

ONE list for everything that depends on it: the word a request names the text
with, the shape of a new X-Ray, whether its requests handle it as research, and
whether there is anything in it to spoil. WHO decides the Type of a text (the
text itself, the group it follows, its folder, the choice for every text, a sign
in its file) is BookSettings.resolveType; here stands only what a Type means.

A stored value is AUTO, the id of a listed Type, or OWN and a word the reader
typed ("own:Sermon"). Pure: nothing is read or written here.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local WorkType = {}

WorkType.AUTO = "auto"
WorkType.OWN = "own:"
-- The longest word a reader can type, in bytes (cut between two letters)
WorkType.MAX_WORD = 60

-- word            what the model is told, inside a sentence ("the paper")
-- xray            the shape of a new X-Ray (Actions.normalizeXrayType's values;
--                 none = the AI decides between fiction and nonfiction)
-- research        its requests are handled as a paper's (BookSettings.resolveResearch)
-- nothing_to_spoil  spoiler protection is off where a reader picked it (where only
--                 the file says so: BookSettings.resolveType)
-- emoji           stands before the name of such a text in a list (none: a book's)
WorkType.LIST = {
    { id = "book", word = "book" },
    -- (a novel and a biography are named as what they are to anybody: a book)
    { id = "fiction", word = "book", xray = "fiction" },
    { id = "nonfiction", word = "book", xray = "nonfiction" },
    { id = "academic_book", word = "academic book", xray = "nonfiction", nothing_to_spoil = true, emoji = "🎓" },
    { id = "textbook", word = "textbook", xray = "nonfiction", nothing_to_spoil = true, emoji = "🎒" },
    { id = "paper", word = "paper", xray = "academic", research = true, nothing_to_spoil = true, emoji = "🔬" },
    { id = "article", word = "article", xray = "nonfiction", nothing_to_spoil = true, emoji = "📰" },
    { id = "manual", word = "manual", xray = "nonfiction", nothing_to_spoil = true, emoji = "🛠️" },
}

local BY_ID = {}
for _idx, t in ipairs(WorkType.LIST) do BY_ID[t.id] = t end

local BOOK_EMOJI, OWN_EMOJI = "📖", "📃"

local LABELS = {
    auto = _("Automatic"),
    book = _("Book"),
    fiction = _("Fiction"),
    nonfiction = _("Nonfiction"),
    academic_book = _("Academic book"),
    textbook = _("Textbook"),
    paper = _("Paper"),
    article = _("Article"),
    manual = _("Manual"),
}

-- The word of a value the reader typed; nil for any other value
local function ownWord(value)
    if type(value) == "string" and value:sub(1, #WorkType.OWN) == WorkType.OWN then
        return value:sub(#WorkType.OWN + 1)
    end
    return nil
end

--- A word the reader typed, as a value to store: one line, no quotes and no
--- braces (it stands in front of a title in a request). A listed Type typed by
--- its name is that Type. nil when nothing is left of it.
--- @param word string|nil
--- @return string|nil
function WorkType.fromWord(word)
    if type(word) ~= "string" then return nil end
    word = word:gsub("[%c\"{}]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub("[ :%.]+$", "")
    local ScopeResolver = require("koassistant.request.scope_resolver")
    if word == "" or ScopeResolver.utf8FirstBad(word) then return nil end
    word = ScopeResolver.utf8Head(word, WorkType.MAX_WORD):gsub(" $", "")
    local lower = word:lower()
    for _idx, t in ipairs(WorkType.LIST) do
        if lower == t.id or lower == t.word or word == LABELS[t.id] or lower == LABELS[t.id]:lower() then
            return t.id
        end
    end
    if lower == WorkType.AUTO or word == LABELS.auto then return WorkType.AUTO end
    return WorkType.OWN .. word
end

--- A stored value as this version knows it; nil for anything else (nothing
--- set, a value of a later version).
function WorkType.clean(value)
    if type(value) ~= "string" then return nil end
    if value == WorkType.AUTO or BY_ID[value] then return value end
    local word = ownWord(value)
    return word and WorkType.fromWord(word) or nil
end

--- The reader's own words (features.own_work_types) as values, the newest first.
--- @param features table|nil
--- @return table
function WorkType.ownValues(features)
    local out = {}
    for _idx, word in ipairs(features and type(features.own_work_types) == "table" and features.own_work_types or {}) do
        local value = WorkType.fromWord(word)
        if value and ownWord(value) then out[#out + 1] = value end
    end
    return out
end

--- That list with a word added in front (or taken out of it).
--- @param features table
--- @param value string an own word's value
--- @param remove boolean|nil
--- @return table the new list, of plain words
function WorkType.withOwn(features, value, remove)
    local word = ownWord(value)
    local out = {}
    if word and not remove then out[1] = word end
    for _idx, v in ipairs(WorkType.ownValues(features)) do
        local w = ownWord(v)
        if not word or w:lower() ~= word:lower() then out[#out + 1] = w end
    end
    return out
end

function WorkType.isOwn(value) return ownWord(value) ~= nil end

--- A value as the screen names it.
function WorkType.label(value)
    return LABELS[value] or ownWord(value) or LABELS.auto
end

--- The emoji before a text's name in a list (BookSettings.withTypeEmoji); a book's
--- too where nothing is known about the text.
function WorkType.emoji(value)
    return BY_ID[value] and BY_ID[value].emoji or ownWord(value) and OWN_EMOJI or BOOK_EMOJI
end

--- The word a request uses for the text inside a sentence ("the paper"); a
--- typed one as it was typed. nil when nothing is known about the text.
function WorkType.word(value)
    return BY_ID[value] and BY_ID[value].word or ownWord(value)
end

--- That word in front of a title: `Paper: "..."`.
--- @param word string|nil WorkType.word's
function WorkType.heading(word)
    return word and (word:gsub("^%l", string.upper)) or nil
end

--- The shape a new X-Ray takes; nil = the AI decides.
function WorkType.xrayShape(value)
    return BY_ID[value] and BY_ID[value].xray or nil
end

function WorkType.isResearch(value)
    return BY_ID[value] ~= nil and BY_ID[value].research == true
end

function WorkType.nothingToSpoil(value)
    return BY_ID[value] ~= nil and BY_ID[value].nothing_to_spoil == true
end

local TOLD = {
    book = _("The AI is told that it is a book."),
    academic_book = _("The AI is told that it is an academic book."),
    textbook = _("The AI is told that it is a textbook."),
    paper = _("The AI is told that it is a paper, and actions treat it as research: they keep to the text, and more of them may search the web."),
    article = _("The AI is told that it is an article."),
    manual = _("The AI is told that it is a manual."),
}

local XRAY = {
    fiction = _("A new X-Ray holds characters, places and the story."),
    nonfiction = _("A new X-Ray holds people, concepts and the argument."),
    academic = _("A new X-Ray holds concepts, methods, findings and cited works."),
}

-- Under AUTO: what the file says the text is, and what follows, by the sign
local FOUND = {
    doi = _("The file has a DOI or an arXiv number, so the AI is told that this is a paper, and actions treat it as research."),
    long_doi = _("The file is long and has a DOI, so the AI is told that this is an academic book, and actions treat it as research. Spoiler protection stays as it is set."),
    page = _("The first page looks like a paper's, so the AI is told that this is one, and actions treat it as research."),
    web = _("It was saved from the web, so the AI is told that this is an article."),
    number = _("The file has the number of a book or belongs to a series, so the AI is told that this is a book."),
}
local LEFT_TO_AI = _("Whether a new X-Ray is for fiction or for nonfiction, the AI decides.")

--- What a value does, in two or three sentences for the reader: under the title
--- of the picker, for the value in effect there.
--- @param value string|nil a value (nil = AUTO)
--- @param by_sign table|nil under AUTO: what a sign in the file says
---   (BookSettings.resolveType's answer: found, type, nothing_to_spoil)
--- @return string
function WorkType.about(value, by_sign)
    if value == nil or value == WorkType.AUTO then
        local found = by_sign and by_sign.found
        if not found then
            return _("The AI is told the title alone, unless the file says what it is: a paper by a DOI, an arXiv number or its abstract, an article by where it was saved from, a book by its ISBN.")
                .. " " .. LEFT_TO_AI
        end
        local said = { FOUND[found == "doi" and by_sign.type ~= "paper" and "long_doi" or found] }
        if by_sign.nothing_to_spoil then
            said[#said + 1] = _("Spoiler protection is off, unless you turn it on for this text.")
        end
        said[#said + 1] = by_sign.type == "paper" and _("For the X-Ray made for papers, pick Paper.") or LEFT_TO_AI
        return table.concat(said, " ")
    end
    local t = BY_ID[value]
    local lines = { TOLD[value] or t and TOLD.book or T(_("The AI is told what it is: %1."), WorkType.label(value)) }
    lines[#lines + 1] = t and XRAY[t.xray] or LEFT_TO_AI
    if t and t.nothing_to_spoil then lines[#lines + 1] = _("Spoiler protection is off.") end
    return table.concat(lines, " ")
end

return WorkType
