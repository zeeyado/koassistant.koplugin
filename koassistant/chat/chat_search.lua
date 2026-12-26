--[[--
The search over saved chats: which of them hold the words the reader typed,
and for the row of each the words around the place where they stand.

What is searched is what a chat's window shows: its title, its tags, the
passage it is about, every question and every answer. What a message carried
along unseen (the book's text, the instructions) is not: a whole book can be
in there.

A chat is found when it holds every word, in any order; words in quotation
marks stand side by side. How words are compared (capitals, apostrophes,
Arabic spellings) is the X-Ray search's rule, XrayParser.searchMatcher.

The work a chat is about helps to find it and never finds it alone: with a
book called "The Harbour", "harbour bell" finds its chats that speak of a
bell, and "harbour" the chats that speak of one, not every chat about that
book. The book itself is found by its title (`books`).

Nothing here reads a store or opens a window: the caller hands over a walk
(ChatHistoryManager:eachChat), and runs `find` in a child process, since every
chat is read for it.

@module koassistant.chat.chat_search
]]

local MessageHistory = require("koassistant.request.message_history")
local XrayParser = require("koassistant.xray.xray_parser")

local ChatSearch = {}

-- What a row shows of a hit: two lines, the chat's book before the words
-- (its title cut after so many letters: ChatList.row)
local LINES, BOOK_LETTERS = 2, 30
-- The words run on past their paragraph by this much, to fill the second line
local RUN_ON_BYTES = 400

local QUOTES = { "\u{201C}", "\u{201D}", "\u{201E}", "\u{00AB}", "\u{00BB}" }

--- What is looked for: the typed words, those in quotation marks as one (a
--- mark without its partner counts for nothing).
--- @param typed string
--- @return table
function ChatSearch.words(typed)
    -- (an answer's bold and code marks are left out of the comparison: here too)
    local s = tostring(typed or ""):gsub("[*`]+", "")
    for _idx, mark in ipairs(QUOTES) do s = s:gsub(mark, '"') end
    local words = {}
    local pos = 1
    while pos <= #s do
        local open = s:find('"', pos, true)
        local close = open and s:find('"', open + 1, true)
        local before = close and s:sub(pos, open - 1) or s:sub(pos):gsub('"', " ")
        for word in before:gmatch("%S+") do words[#words + 1] = word end
        if not close then break end
        local phrase = s:sub(open + 1, close - 1):match("^%s*(.-)%s*$")
        if phrase ~= "" then words[#words + 1] = phrase end
        pos = close + 1
    end
    return words
end

-- The rule for one text: the X-Ray search's, over the words without the marks
-- that may stand inside them ("the **bell** rings")
local function matcherOf(words)
    local holds = XrayParser.searchMatcher(words)
    return function(text)
        return type(text) == "string" and holds((text:gsub("[*`]+", "")))
    end
end

-- A text as a row shows it: running on, without the marks of its Markdown
local function bare(text)
    return (text:gsub("!?%[([^%]\n]*)%]%([^)\n]*%)", "%1")       -- a link, a picture: its words
        :gsub("<[bB][rR]%s*/?>", " ")
        :gsub("\n[ \t|:%-]+%f[\n]", "")                           -- a rule, a table's second line
        :gsub("%f[^\n%z][ \t]*[#>|][#>| \t]*", "")               -- a heading's, a quote's, a table row's start
        :gsub("%f[^\n%z][ \t]*[-+*][ \t]+", "")                  -- a list's sign
        :gsub("[ \t]*|[ \t]*\n", "\n"):gsub("[ \t]*|[ \t]*", ", ") -- a table's cells
        :gsub("%f[%w_]__?([^_\n]+)__?%f[^%w_]", "%1")
        :gsub("[*`]+", "")
        :gsub("%s*\n%s*", " "))
end

-- The words around the first place in a text that passes: the sentence that has
-- them and what follows it; nil when no paragraph passes by itself
local function around(text, holds)
    local pos = 1
    while pos <= #text do
        local stop = text:find("\n", pos, true) or #text + 1
        if holds(text:sub(pos, stop - 1)) then
            local piece = require("koassistant.request.scope_resolver").utf8Head(text:sub(pos), stop - pos + RUN_ON_BYTES)
            return require("koassistant.xray.xray_card").matchLine({ description = bare(piece) }, nil, holds, LINES, BOOK_LETTERS)
        end
        pos = stop + 1
    end
end

--- A search, ready to ask chats.
--- @param typed string
--- @return function|nil function(chat): nil when the chat is none of them, else
---   the words around the place, for its row; nil when nothing was typed
function ChatSearch.matcher(typed)
    local words = ChatSearch.words(typed)
    if #words == 0 then return nil end
    local holds_all = matcherOf(words)
    -- The place a row shows: the words side by side as they were typed, else
    -- one that has them all, else the first that has any
    local tries = { holds_all }
    if #words > 1 then
        table.insert(tries, 1, matcherOf({ table.concat(words, " ") }))
        for _idx, word in ipairs(words) do tries[#tries + 1] = matcherOf({ word }) end
    end

    return function(chat)
        local texts, answer = {}, nil
        local work = { chat.book_title or "", chat.book_author or "" }
        local launch = chat.launch_context
        if type(launch) == "table" then
            work[#work + 1] = launch.title
            work[#work + 1] = launch.author
        end
        local passage = chat.original_highlighted_text
        if type(passage) == "string" then
            -- (a chat about a work as a whole keeps its name where another has its passage)
            local named = passage:find("^Title:") or passage:find("^Book:")
            local list = named and work or texts
            list[#list + 1] = passage
        end
        for _idx, message in ipairs(MessageHistory.shown(chat.messages)) do
            if type(message.content) == "string" then
                texts[#texts + 1] = message.content
                if message.role == "assistant" then answer = answer or message.content end
            end
        end
        local own = table.concat({ chat.title or "", table.concat(chat.tags or {}, "\n"), table.concat(texts, "\n") }, "\n")
        if not holds_all(own) then
            -- (a word the work's name lacks has to be there, and is the chat's own)
            local name = table.concat(work, "\n")
            if holds_all(name) or not holds_all(own .. "\n" .. name) then return nil end
        end
        for _idx, holds in ipairs(tries) do
            for _jdx, text in ipairs(texts) do
                local line = holds(text) and around(text, holds)
                if line and line ~= "" then return line end
            end
        end
        -- In the title or a tag alone: how the first answer begins
        return require("koassistant.xray.xray_card").listLine({ description = bare(answer or "") }, nil, LINES)
    end
end

--- What a row of the results needs of its chat: they come out of a child
--- process through a pipe, and the chat is read again when its row is tapped.
function ChatSearch.light(chat)
    return {
        id = chat.id, title = chat.title, timestamp = chat.timestamp, starred = chat.starred,
        launched_from = chat.launched_from, book_title = chat.book_title,
    }
end

--- The chats that hold the words, the newest first.
--- @param typed string
--- @param walk function(fn): calls fn(chat, document_path) for each chat
--- @return table { { chat = , document_path = , words = the line for the row }, ... }
function ChatSearch.find(typed, walk)
    local holds = ChatSearch.matcher(typed)
    local found = {}
    if not holds then return found end
    walk(function(chat, path)
        local words = holds(chat)
        if words then
            found[#found + 1] = { document_path = path, words = words, chat = ChatSearch.light(chat) }
        end
    end)
    table.sort(found, function(a, b) return (a.chat.timestamp or 0) > (b.chat.timestamp or 0) end)
    return found
end

--- The books with chats whose title or author holds the words.
--- @param typed string
--- @param documents table ChatHistoryManager:getAllDocumentsUnified's
--- @return table those of them that do, in their order
function ChatSearch.books(typed, documents)
    local words = ChatSearch.words(typed)
    local found = {}
    if #words == 0 then return found end
    local holds = matcherOf(words)
    for _idx, doc in ipairs(documents) do
        -- (the general and the library chats are no book)
        if not doc.path:find("^__") and holds((doc.title or "") .. "\n" .. (doc.author or "")) then
            found[#found + 1] = doc
        end
    end
    return found
end

return ChatSearch
