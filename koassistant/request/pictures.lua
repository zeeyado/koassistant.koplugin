--[[--
A picture that goes with a message (B085): where its bytes are kept, how each
provider wants it, and how it gets into the request.

A message keeps its text in `content`, as every message does, and gets a list
`pictures` beside it. An entry of that list is a RECORD: a few plain values (an
id, the format, the size in pixels and bytes, what was picked, the page). The
record is what the conversation, the saved chat and every copy of a message
carry. The bytes stay here, in this session's memory. What a saved chat can have
back of them in another session is chat_pictures.lua's.

On its way out a picture is a MARKER until the very end. The body builder of
each provider asks `Pictures.content` for the message's content in its own
wire's shape, with a short marker where the picture's data belongs. The body is
then encoded, printed for debugging and decoded again for streaming with the
marker in it, and only the forked process that sends the request puts the data
in (`Pictures.outgoing`). So a page of the reader's book is never in a log, a
debug view or a saved chat, and the app's own process never holds the encoded
request.

A picture that is no longer here, and a picture for a model that reads none,
become one line of text for the model, so that the rest of the conversation
still works.

Pure but for LuaSocket's base64 encoder: no KOReader requires.

@module koassistant.request.pictures
]]

local Pictures = {}

-- One picture at most. The smallest limits a provider states are 4 MB for the
-- encoded picture (Groq) and 3.75 MB for the data (Amazon Bedrock); encoding
-- adds a third.
Pictures.MAX_BYTES = 3 * 1000 * 1000
-- All pictures this session holds together: the oldest go first, the newest
-- always stays.
Pictures.HELD_BYTES = 6 * 1000 * 1000

-- What stands in the text for a picture that does not go out (words for the
-- model, untranslated like every other label of the request).
Pictures.GONE = "[A picture was attached here. It is no longer available.]"
Pictures.UNREAD = "[A picture was attached here. It was left out: this model does not read pictures.]"
-- A message is never without text (the body builders skip an empty one).
Pictures.WORDLESS = "[Picture]"
-- What a prompt says where it quotes the passage, when a picture is the passage.
Pictures.STAND_IN = "[the attached picture]"
-- A picture of so many words and nothing else is about those words: a dictionary
-- can take it (a term, a phrasal verb).
Pictures.FEW = 5

local FORMATS = { ["image/png"] = "png", ["image/jpeg"] = "jpeg" }

-- Ids carry this start's own number, so that a chat saved in an earlier session
-- never picks up a picture of this one.
local session = os.time() .. "x" .. math.random(100000, 999999)
local counter = 0
local data_of, order, held = {}, {}, 0
-- The book each picture of this session is of
local book_of = {}

local MARK, MARK_END = "koa-picture-", "-here"

local function dropOldest(keep)
    while held > Pictures.HELD_BYTES and #order > 1 and order[1] ~= keep do
        local id = table.remove(order, 1)
        held = held - #data_of[id]
        data_of[id] = nil
    end
end

-- Hold a picture's data under an id
local function hold(id, data)
    data_of[id] = data
    order[#order + 1] = id
    held = held + #data
    dropOldest(id)
end

--- Keep a picture for this session.
--- @param p table { data = the file's bytes, mime = "image/png"|"image/jpeg",
---        w, h = pixels, kind = "page"|"area"|"item" (what was picked), page = number|nil,
---        unit = "word"|"line"|"paragraph"|"formula"|"figure"|nil (what part of the
---        page), words = how many were picked, when nothing else was, lines = how many
---        boxes stand around what was picked, in a picture of the lines it stands in,
---        broken = true: they run over the end of a line, goes_on = true: over the end of a
---        page (`page` names both), book = the path of the book it is of, at = the place its
---        file can draw it from again (page_capture.lua's), nil where it cannot }
--- @return table|nil record  what a message carries for it
--- @return string|nil err  "empty", "format" or "too_large"
function Pictures.add(p)
    if type(p) ~= "table" or type(p.data) ~= "string" or p.data == "" then return nil, "empty" end
    if not FORMATS[p.mime] then return nil, "format" end
    if #p.data > Pictures.MAX_BYTES then return nil, "too_large" end
    counter = counter + 1
    local id = session .. "-" .. counter
    hold(id, p.data)
    book_of[id] = p.book
    return {
        id = id, mime = p.mime, size = #p.data,
        w = tonumber(p.w), h = tonumber(p.h),
        kind = p.kind, unit = p.unit, words = p.words, lines = p.lines, broken = p.broken, goes_on = p.goes_on,
        page = p.page, at = p.at,
    }
end

--- The path of the book a picture is of: known for the ones this session took.
function Pictures.bookOf(record)
    return book_of[record.id]
end

--- A picture of an earlier session back under the id it had (a chat opened
--- again: chat_pictures.lua), or one that made room for others.
--- @param record table  the message's; it takes the format and the size
--- @param data string|nil, mime string|nil, w number|nil, h number|nil
--- @return boolean
function Pictures.restore(record, data, mime, w, h)
    if type(data) ~= "string" or data == "" or #data > Pictures.MAX_BYTES then return false end
    if not data_of[record.id] then hold(record.id, data) end
    record.mime, record.size = mime or record.mime, #data
    record.w, record.h = w or record.w, h or record.h
    return true
end

--- The picture's data, or nil when this session does not hold it (any more).
function Pictures.get(record)
    return type(record) == "table" and type(record.id) == "string" and data_of[record.id] or nil
end

function Pictures.has(record)
    return Pictures.get(record) ~= nil
end

--- Let go of one picture.
function Pictures.drop(record)
    local data = Pictures.get(record)
    if not data then return end
    data_of[record.id] = nil
    held = held - #data
    for i, id in ipairs(order) do
        if id == record.id then
            table.remove(order, i)
            break
        end
    end
end

--- The pictures of a list of messages that would go out, in order.
--- @param messages table|nil
--- @return table records  (empty when there are none)
function Pictures.ofMessages(messages)
    local list = {}
    for _idx, msg in ipairs(type(messages) == "table" and messages or {}) do
        for _i, record in ipairs(type(msg) == "table" and type(msg.pictures) == "table" and msg.pictures or {}) do
            if Pictures.has(record) then list[#list + 1] = record end
        end
    end
    return list
end

--- About how many tokens a picture costs, for the size sums made before a
--- request goes out. Providers count between 260 and 2,000 for a page on a
--- reader's screen (measured 2026-08-14 on eight of them); this is the upper
--- end's rule (Anthropic, Perplexity: pixels / 750), capped where they shrink a
--- larger picture first.
--- @param record table
--- @return number
function Pictures.tokens(record)
    local w, h = tonumber(record and record.w), tonumber(record and record.h)
    if not w or not h then return 1500 end
    return math.min(5000, math.max(1, math.ceil(w * h / 750)))
end

--------------------------------------------------------------------------------
-- A picture as the passage of a run
--------------------------------------------------------------------------------

--- The picture a run is about, or nil when it is about words.
--- The page picker's menu hands a run a short text in place of the passage
--- ("Picture: part of page 12": what the window, the chat's title and an export
--- show) and `features._picture` = { label = that text, record = the picture,
--- page = the document's own number of the page it is on, place = where on it
--- the picture stands (for an answer shown beside it), around = function(above,
--- below) -> the record of a picture of the lines it stands in (page_capture.lua),
--- target = { provider, model }|nil (the model the reader picked for it) } on the
--- run's own config. Which of the two pictures goes out: PictureMenu.sent.
--- The picture counts for that text alone: a config copied for a run on other
--- words (a selection in the answer) carries none.
--- @param features table|nil
--- @param text string|nil  what the run was handed as its passage
--- @return table|nil the entry (`record`, `page`, `place`, `around`, `target`)
function Pictures.passage(features, text)
    local p = type(features) == "table" and features._picture
    if type(p) ~= "table" or type(p.record) ~= "table" then return nil end
    if type(text) ~= "string" or p.label ~= text then return nil end
    return p
end

--- The model the reader keeps for what is picked from a page (Select from Page Image's own
--- setting, `picture_model`); nil: the one they chat with. It does the whole work, the
--- reading and the answer, in the one request (docs/vision_plan.md 17).
--- @return table|nil { provider, model }
function Pictures.keptModel(features)
    local kept = type(features) == "table" and features.picture_model
    if type(kept) ~= "table" or type(kept.provider) ~= "string" or kept.provider == ""
            or type(kept.model) ~= "string" or kept.model == "" then
        return nil
    end
    return { provider = kept.provider, model = kept.model }
end

--- That model for ONE run: where it is about something picked from a page, no other
--- model was picked for its chat, and the action has none of its own that reads
--- pictures. (One picked for this run alone comes before it: Gates.dispatchTarget.)
--- @param features table  the run's
--- @param action table|nil  nil = a message the reader typed
--- @param picked boolean|nil  the run is about a pick, said by a menu that has no run
---   of it yet; nil = as the features say
--- @return table|nil { provider, model }
function Pictures.modelFor(features, action, picked)
    local kept = Pictures.keptModel(features)
    if not kept or not picked and type(features._picture) ~= "table" then return nil end
    if features._model_override_active or features._session_model then return nil end
    if action and action.provider and require("koassistant.request.model_constraints")
            .readsPictures(action.provider, action.model) ~= false then
        return nil
    end
    return kept
end

-- What was picked, for the model.
local PICKED = {
    page = "a whole page",
    area = "a part of a page",
    item = "a picture on a page",
    word = "a word", line = "a line", paragraph = "a paragraph", formula = "a formula",
    words = "a few words", passage = "a passage",
}

--- Whether what was picked is a word or a few, and nothing else.
function Pictures.isFewWords(record)
    local words = type(record) == "table" and tonumber(record.words) or nil
    return words ~= nil and words <= Pictures.FEW
end

--- Whether what was picked is text: words and nothing else, or all of a page.
function Pictures.isText(record)
    return type(record) == "table" and (record.words ~= nil or record.kind == "page")
end

function Pictures.what(record)
    if type(record) ~= "table" then return "a picture" end
    return PICKED[record.unit or ""] or Pictures.isFewWords(record) and PICKED.words
        or record.words and PICKED.passage or PICKED[record.kind or ""] or "a picture"
end

-- What stands in the box, in a picture of the lines around it ("the word in the box";
-- a passage of several lines has a box around each), and its name
local function inBox(record)
    local name = record.unit == "word" and "word" or Pictures.isFewWords(record) and "words"
        or (record.unit == "line" or record.unit == "formula") and record.unit or "passage"
    return "the " .. name .. (record.lines > 1 and " in the boxes" or " in the box"), name
end

--- What a prompt says in place of the passage, and in place of a headword it asks
--- for in bold (nil where what was picked is no word).
function Pictures.standIn(record)
    local few, one = Pictures.isFewWords(record), record.words == 1
    local stand_in = Pictures.STAND_IN
    if record.lines then
        stand_in = "[" .. inBox(record) .. " in the attached picture]"
    elseif few then
        stand_in = one and "[the word in the attached picture]" or "[the words in the attached picture]"
    end
    if not few then return stand_in, nil end
    return stand_in, one and "[that word, as it is printed]" or "[those words, as they are printed]"
end

--- And in place of the text around a word, where the picture shows its lines.
Pictures.LINES = "[the lines in the attached picture]"

--- What a model wrote for a picked word, as the word alone: models write the mark
--- that touches it too ("horn,"), which is no part of what is looked up, and words
--- from two lines on two. nil where it is no word: a sentence, or one it could not read
--- to its end ("hor[?]").
function Pictures.asWord(text)
    if type(text) ~= "string" or text:find("[?]", 1, true) then return nil end
    -- (required here: this file loads without KOReader)
    local word = require("koassistant.xray.xray_parser").trimEdgePunctuation((text:gsub("[*`]", ""):gsub("%s*\n%s*", " ")))
    if word == "" or #word > 120 then return nil end
    return word
end

--- The word a picture shows, as the answer writes it: a dictionary answer begins
--- with its headword in bold. nil where it does not, or not with all of the picked words,
--- and for a picture of more.
function Pictures.headword(record, answer)
    if not Pictures.isFewWords(record) or type(answer) ~= "string" then return nil end
    local word = Pictures.asWord(answer:match("^[%s#]*%*%*([^*\n]+)%*%*"))
    if not word or select(2, word:gsub("%S+", "")) < record.words then return nil end
    return word
end

--- Whether the note over a run's request asks for an answer that begins with the picked
--- words (passageNote's `first`): for a word or a few, so that the reader sees what was
--- read and a highlight there takes them from the answer. Not where the action's prompt
--- asks for them itself (a dictionary's), nor where they are the answer (Read as Text), nor
--- for words over the end of a line: asked for those, small models write a line of bold for
--- each, or the first alone (docs/vision_plan.md 19.3).
--- @param action table|nil  nil = a message the reader typed
function Pictures.wordsFirst(record, action)
    return action ~= nil and not action.passage_as_text and Pictures.isFewWords(record) and not record.broken
        and not (action.prompt or ""):find("**{highlighted_text}**", 1, true)
end

--- Such an answer without that line; as it is where it does not begin so, or where there
--- is nothing under it.
function Pictures.withoutWords(record, answer)
    return Pictures.headword(record, answer) and answer:match("^[%s#]*%*%*[^*\n]+%*%*[ \t%p]*\n%s*(%S.*)$") or answer
end

--- What a model wrote for picked words when it was asked to write them out (Read as Text),
--- as the words alone, for the highlight there: its Markdown is no part of them. nil where
--- it is nothing (a mark for what cannot be read is nothing), or for a word or a few what
--- `asWord` refuses.
function Pictures.asPassage(record, answer)
    if type(answer) ~= "string" then return nil end
    if Pictures.isFewWords(record) then return Pictures.asWord(answer) end
    local text = ("\n" .. answer):gsub("\n#+%s+", "\n"):gsub("%*%*(.-)%*%*", "%1"):gsub("%*([^%s*][^*\n]*)%*", "%1")
    return text:gsub("%[%?%]", ""):find("%S") and (text:gsub("^%s+", ""):gsub("%s+$", "")) or nil
end

local READ_IT = "Read it as it is drawn: its words, tables, figures and formulas. "
    .. "If something in it cannot be read, say so and do not guess."

--- The line that tells the model what the picture is, when it is the passage.
--- (No page number, and nothing about where in the message it stands: the
--- providers put it before the text or after it. The words for what was picked in its
--- lines are the ones that were measured: docs/vision_plan.md 16.5 for a run that writes
--- them out, 18.3 for every other, whose answer told the other lines and spoke of the box,
--- 19.3 for the last sentence.)
--- @param reading boolean|nil  the run writes the picked words out (Read as Text)
--- @param first boolean|nil  its answer begins with them (wordsFirst)
function Pictures.passageNote(record, reading, first)
    if first then
        return Pictures.passageNote(record, reading) .. (record.words == 1
            and " Begin your answer with the word exactly as it is printed, in bold, on a line of its own."
            or " Begin your answer with the words exactly as they are printed, in bold, on a line of their own.")
    end
    local note = "The reader picked " .. Pictures.what(record) .. " of the text they are reading. "
    if not record.lines then
        return note .. "It is attached as a picture, and that picture is the passage this request speaks of. " .. READ_IT
    end
    local box, name = inBox(record)
    local many = name == "words"
    local around = "with a box drawn around " .. (record.lines > 1 and "each line of " or "") .. (many and "them" or "it")
    if reading or name == "formula" then
        return note .. "The lines " .. (many and "they stand in" or name == "formula" and "it stands between" or "it stands in")
            .. " are attached as a picture, " .. around .. ", and "
            .. (name == "passage" and box:gsub("passage", "text") or box)
            .. (many and " are" or " is") .. " the passage this request speaks of. " .. READ_IT
    end
    return note .. "The attached picture shows the lines " .. (many and "they stand in, " or "it stands in, ") .. around
        .. ". Only what is in the " .. (record.lines > 1 and "boxes" or "box") .. " is the passage this request speaks of. "
        .. "The other lines are its surrounding context: use them only to inform your response, do not quote, translate or explain them. "
        .. "The reader sees the " .. name .. " marked on their own page, so speak of the " .. name
        .. (many and " themselves" or " itself") .. ", never of a box or a picture. "
        .. "If " .. (many and "they" or "it") .. " cannot be read, say so and do not guess."
end

--- The same for a picture attached beside a message or an action.
function Pictures.attachedNote(record)
    return "[Attached as a picture: " .. Pictures.what(record) .. " of the text the reader is reading]\n" .. READ_IT
end

--------------------------------------------------------------------------------
-- The shapes
--------------------------------------------------------------------------------

function Pictures.marker(record)
    return MARK .. record.id .. MARK_END
end

local function dataUrl(record)
    return "data:" .. record.mime .. ";base64," .. Pictures.marker(record)
end

-- One entry per request format. `text_first`: the order the provider's own
-- examples use (OpenRouter asks for the text first, Anthropic and Google for
-- the picture first).
local WIRES = {
    -- OpenAI's Chat Completions and everything compatible with it
    chat = {
        text_first = true,
        text = function(text) return { type = "text", text = text } end,
        picture = function(record)
            return { type = "image_url", image_url = { url = dataUrl(record) } }
        end,
    },
    -- The Responses format (OpenAI, OpenAI Subscription, xAI, Perplexity)
    responses = {
        text_first = true,
        text = function(text) return { type = "input_text", text = text } end,
        picture = function(record)
            return { type = "input_image", image_url = dataUrl(record) }
        end,
    },
    anthropic = {
        text = function(text) return { type = "text", text = text } end,
        picture = function(record)
            return { type = "image", source = {
                type = "base64", media_type = record.mime, data = Pictures.marker(record),
            } }
        end,
    },
    gemini = {
        text = function(text) return { text = text } end,
        picture = function(record)
            return { inline_data = { mime_type = record.mime, data = Pictures.marker(record) } }
        end,
    },
    -- Amazon Bedrock's Converse format
    bedrock = {
        text = function(text) return { text = text } end,
        picture = function(record)
            return { image = { format = FORMATS[record.mime], source = { bytes = Pictures.marker(record) } } }
        end,
    },
}

--- The content of one message as a request sends it. A message without pictures
--- gets its own content back, untouched.
--- @param msg table  the message
--- @param wire string  "chat", "responses", "anthropic", "gemini", "bedrock" or "ollama"
--- @param provider string|nil, model string|nil  who gets it (whether it reads pictures)
--- @return string|table content  the text, or the wire's list of parts
--- @return table|nil images  Ollama alone: the pictures, which go beside the text
function Pictures.content(msg, wire, provider, model)
    local records = msg.pictures
    if type(records) ~= "table" or #records == 0 then return msg.content end
    local shape = WIRES[wire]
    if not shape and wire ~= "ollama" then error("no picture format for " .. tostring(wire)) end

    local unread = require("koassistant.request.model_constraints").readsPictures(provider, model) == false
    local going, line = {}, nil
    for _idx, record in ipairs(records) do
        if not Pictures.has(record) then
            line = Pictures.GONE
        elseif unread then
            line = line or Pictures.UNREAD
        else
            going[#going + 1] = record
        end
    end
    local text = type(msg.content) == "string" and msg.content or ""
    if line then
        text = text:match("%S") and (text .. "\n\n" .. line) or line
    end
    if #going == 0 then return text end

    if wire == "ollama" then
        local images = {}
        for _idx, record in ipairs(going) do images[#images + 1] = Pictures.marker(record) end
        return text, images
    end
    local parts = {}
    for _idx, record in ipairs(going) do parts[#parts + 1] = shape.picture(record) end
    if text:match("%S") then
        table.insert(parts, shape.text_first and 1 or #parts + 1, shape.text(text))
    end
    return parts
end

--------------------------------------------------------------------------------
-- The last step: the data goes in
--------------------------------------------------------------------------------

--- Whether an encoded body still holds a marker.
function Pictures.hasMarker(body)
    return type(body) == "string" and body:find(MARK, 1, true) ~= nil
end

--- An encoded body with every marker replaced by its picture's data in base64.
--- The markers are plain letters, digits and dashes, so they are the same in the
--- body's JSON as they were in the table, and base64 needs no escaping there.
--- @param body string
--- @return string
function Pictures.fill(body)
    if not Pictures.hasMarker(body) then return body end
    local b64 = require("mime").b64
    return (body:gsub("koa%-picture%-(%d+x%d+%-%d+)%-here", function(id)
        local data = data_of[id]
        if not data then error("The picture is no longer available.", 0) end
        return (b64(data))
    end))
end

--- What goes on the wire for an encoded body: the body with its pictures in it
--- and headers that state its real length. Called in the forked process that
--- sends the request. A body without a marker comes back as it is.
--- @param headers table|nil
--- @param body string|nil
--- @return table|nil headers, string|nil body
function Pictures.outgoing(headers, body)
    if not Pictures.hasMarker(body) then return headers, body end
    local filled = Pictures.fill(body)
    local out = {}
    for name, value in pairs(headers or {}) do out[name] = value end
    out["Content-Length"] = tostring(#filled)
    return out, filled
end

--- Test seam: forget everything held.
function Pictures._reset()
    data_of, order, held, book_of = {}, {}, 0, {}
end

return Pictures
