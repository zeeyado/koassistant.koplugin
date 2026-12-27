--[[--
Which chapter a long text is in, said between its paragraphs.

A text names its chapter once, where the chapter begins. A smaller model that is asked in which chapter
something happens has lost it some pages on (measured on a novel of 34 chapters: a wrong chapter for one
event in 13 of an EPUB, for one in nine of a PDF, for none and one in 150 with the marks), and a text
that begins in the middle of a chapter, an update from the reader's place, does not say it at all. A
printed book says it over its pages; here a line in square brackets says it again now and then,
"[Chapter X, continued]", in the words of the document's table of contents.

For a request whose answer names chapters (an X-Ray's), never for a text that is quoted, translated or
searched. Pure.

@module koassistant.request.chapter_marks
]]

local ScopeResolver = require("koassistant.request.scope_resolver")

local ChapterMarks = {}

-- How far apart two of them stand, in bytes: about two printed pages. With less than REST to the end of
-- the chapter none is worth its line
local EVERY, REST = 4000, 1000
-- A text with no line break for this long (a chapter set as one paragraph) is broken at a sentence's end
local NO_BREAK = 3 * EVERY
-- A title is cut at this many bytes
local LONGEST = 100
-- A document with more headings than this (a dictionary) names them often enough by itself, and each
-- costs the engine a question
local MOST = 3000
-- What tells a mark from a heading
local CONTINUED = ", continued"

-- Is a heading another one, or under it?
local function isUnder(heading, other)
    while heading and heading ~= other do heading = heading.over end
    return heading ~= nil
end

--- The headings of a document as the marks name them, a heading under another one with that one's
--- title: "Part One, Chapter 3". One that is listed where it does not stand in the text (KOReader
--- then moves its page and keeps the true one, `orig_page`) names none of it. Several can point to one
--- place, where a file has no anchor for each: a part and its first chapter are that chapter, chapters
--- beside each other are what is over them all, for nothing says where the second one begins.
--- @param entries table KOReader's contents: { title, depth, page, xpointer, orig_page }
--- @return table|nil { { title, own = the entry's own title as it is, page, xpointer }, ... }, nil for none
function ChapterMarks.titles(entries)
    if not entries or #entries > MOST then return nil end
    local out, above = {}, {}
    for _i, entry in ipairs(entries) do
        local depth = tonumber(entry.depth) or 1
        local name = tostring(entry.title or ""):gsub("[%s%[%]]+", " "):match("^%s*(.-)%s*$")
        name = ScopeResolver.utf8Head(name, LONGEST)
        for deeper in pairs(above) do
            if deeper > depth then above[deeper] = nil end
        end
        local heading = { name = name, title = name, over = above[depth - 1] }
        above[depth] = heading
        local over = heading.over and heading.over.name or ""
        if name ~= "" and over ~= "" and over ~= name then heading.title = over .. ", " .. name end
        local last = out[#out]
        if not entry.orig_page and last and entry.xpointer and entry.xpointer == last.xpointer then
            local is = heading
            if last.several or not isUnder(heading, last.is) then
                is, last.several = last.is, true
                while is and not isUnder(heading, is) do is = is.over end
            end
            last.is, last.title = is, is and is.title or ""
        elseif not entry.orig_page then
            out[#out + 1] = { title = heading.title, own = entry.title, page = entry.page, xpointer = entry.xpointer, is = heading }
        end
    end
    -- (a PDF whose headings all point to one page tells nothing)
    if out[2] and not out[1].xpointer and out[1].page == out[#out].page then return nil end
    return out[1] and out or nil
end

-- Where the next mark goes, EVERY bytes after the last one or further on: the beginning of a line
local function nextPlace(text, last)
    local line = text:match("\n()", last + EVERY)
    if line and line - last <= NO_BREAK then return line end
    local stop = ScopeResolver.sentenceEndPos(text:sub(last + EVERY, last + NO_BREAK), 1, true)
    return stop and last + EVERY + stop or line
end

-- One chapter's text with its marks, each in a line of its own
local function withMarks(text, chapter)
    local title = chapter.title
    if not title or title == "" then return text end
    local mark = "[" .. title .. CONTINUED .. "]\n"
    local out, from = { chapter.inside and mark or "" }, 1
    local at = nextPlace(text, math.max(0, (chapter.sure or 0) - chapter.at - EVERY))
    while at and #text - at >= REST do
        local before = text:sub(from, at - 1)
        out[#out + 1] = before
        if before:sub(-1) ~= "\n" then out[#out + 1] = "\n" end
        out[#out + 1] = mark
        from, at = at, nextPlace(text, at)
    end
    out[#out + 1] = text:sub(from)
    return table.concat(out)
end

--- A text with the marks in it.
--- @param text string
--- @param chapters table where each chapter begins in it, in the text's order: { at = its first byte,
---   title = "" or nil for none, inside = true where the text has it from the middle on, sure = the byte
---   it has begun by, where only the page of its heading is known }
--- @return string
function ChapterMarks.apply(text, chapters)
    if not chapters[1] or not text:find("%S") then return text end
    local out = { text:sub(1, chapters[1].at - 1) }
    for i, chapter in ipairs(chapters) do
        local after = chapters[i + 1]
        out[#out + 1] = withMarks(text:sub(chapter.at, after and after.at - 1 or #text), chapter)
    end
    return table.concat(out)
end

--- A model's answer without the marks' own word: one that calls a chapter "Chapter 2, continued" means
--- the chapter (a small model does, now and then, where an entry lists what it goes with). Only where
--- the name ends: at a value's end, or inside brackets. A document whose own headings say "continued"
--- keeps them all ("The Journey, continued" is a chapter of its own there).
--- @param answer string what came back, JSON as it is
--- @param entries table|nil the contents of the document the text is from (ContextExtractor.contents)
--- @return string
function ChapterMarks.without(answer, entries)
    if not answer:find(CONTINUED, 1, true) then return answer end
    for _i, entry in ipairs(entries or {}) do
        if tostring(entry.title or ""):lower():find("continued", 1, true) then return answer end
    end
    return (answer:gsub(CONTINUED .. "%.?(\\?[\"%)%]])", "%1"))
end

return ChapterMarks
