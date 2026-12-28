--[[--
Chats and runs about text selected INSIDE a window (B824, steps 2 and 3).

A selection made in a window (a footnote popup, KOReader's dictionary or
Wikipedia window, a chat window, a saved result, an X-Ray entry's page, a text
viewer) is not a passage of the book: a request about it says WHERE the words
were selected, and can take some of the window's own text along as context
(the sentence or the paragraph around the selection, or the whole footnote,
entry or answer). It is the X-Ray chat's mechanism made general: the same
special input window, the same action list, a chat saved with the window's
book (B829) and a mark that says what kind of window it came from.

What a window hands over (`opts.window` of ChatGPTViewer.buildTextSelectionPopup):

    { kind  = "footnote" | "dictionary" | "wikipedia" | "chat" | "saved_result" | "xray" | "viewer",
      text  = the text the selection stands in, or a function that returns it:
              the window's text as shown, or the whole of what it shows a part
              of (an X-Ray card shows an entry's first sentence: the entry),
      word  = the looked-up word (dictionary, wikipedia),
      title = the window's title (a saved result, a text viewer), the
              dictionary's name (a dictionary entry),
      entry = { name, category, elsewhere } (an X-Ray entry; elsewhere = it
              is carried from another book's X-Ray; several = what each book of
              a group says of it, on one page),
      kinds = the kinds of the reader's data that text was made from
              (what a request that takes it along is judged by),
      made  = what other books of the group gave to that text, where it is an
              X-Ray's (XrayParser.entryText's record; `sendable`),
      around = { before, after }: the words the widget showed right before
              and right after the selection (ChatGPTViewer.windowAt adds it;
              words the text holds more than once are found by it) }

The kind says what the CONTENT is wherever the one who shows it knows (a
dictionary entry, a Wikipedia article, an answer, a saved result, an X-Ray
entry in whatever window shows it), and the window's type only where nobody
does (a footnote popup, a text viewer). A KOReader window the plugin fills
itself says what it shows with `_koassistant_window` on the widget (the X-Ray
card in the footnote panel; a text viewer with the reader's highlights or an
X-Ray's words, B1060); main.lua's wrappers hand that on as it is. One whose
text comes from several books, or from a book that need not be this one, hands
over none: the words selected go alone.

The description that rides a run is `features._window_chat` on the run's OWN
configuration copy: the window's description plus `sel` (the selection) and
`mode` (how much of the window's text goes along: the reader's pick for this
chat, else their default).

What ONE ACTION's run takes of the window's text is what the same action
takes of the text around a selection in the book, with the window's text in
the page's place (B846; the maintainer, 2026-12-06: "the action should behave
the same as it does in the book"):

    an action that answers about the words   the note, with the window's text
        (Explain, Quick Explain, ELI5, ...)   as `mode` says, unless the action
                                              never takes the text around a
                                              selection (`actionMode`)
    an action with the dictionary's own      the words' sentence, or what
        context place in its prompt          Dictionary Settings say, cut from
        (Quick Define, Dictionary, ...)       the window's text (`dictionaryContext`)
    a translation, a local action            nothing

Either way the text is asked for where it is sent, as an optional kind
(`neededKinds`), and left out where it may not go (`requestPrefix` for the
note; the dispatch's gate on `contextAllowed` for the dictionary's context).

Pure but for `start`, `chip`, `pickContext` and `pickDefault`, which show
windows, and `dictMode`, which reads a book's settings.

@module koassistant.ui.window_chat
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local WindowChat = {}

--- How much of the window's text goes along. "auto" (the default) = the whole
--- text of a short window, else the paragraph around the selection.
WindowChat.DEFAULT_MODE = "auto"
WindowChat.MODES = { "auto", "whole", "paragraph", "sentence", "none" }

local KIND_SET = {
    footnote = true, dictionary = true, wikipedia = true, chat = true,
    saved_result = true, xray = true, viewer = true,
}

local function limit()
    return require("koassistant.request.scope_resolver").MAX_CONTEXT_CHARS
end

local function known(kind)
    return KIND_SET[kind] and kind or "viewer"
end

--- The window's text, whichever way it was handed over. Never an error.
function WindowChat.textOf(wc)
    local text = wc and wc.text
    if type(text) == "function" then
        local ok, got = pcall(text)
        text = ok and got or nil
    end
    return type(text) == "string" and text or ""
end

--- A text without what is never content: the soft hyphens KOReader has the
--- page engine put into the words of a footnote it shows (wherever a word may
--- be broken, by the book's hyphenation), a byte order mark.
function WindowChat.cleanText(text)
    if type(text) ~= "string" then return "" end
    if text:find("\u{00AD}", 1, true) then text = text:gsub("\u{00AD}", "") end
    if text:find("\u{FEFF}", 1, true) then text = text:gsub("\u{FEFF}", "") end
    return text
end

-- Tags that end a line of text (a paragraph, a list item, a heading)
local BLOCK_TAGS = {}
for tag in ("p div li ul ol dl dt dd h1 h2 h3 h4 h5 h6 blockquote section article aside header footer "
        .. "tr table pre hr figure figcaption body html br"):gmatch("%S+") do
    BLOCK_TAGS[tag] = true
end

local function codepoint(n)
    if n < 0x80 then
        return string.char(n)
    elseif n < 0x800 then
        return string.char(0xC0 + math.floor(n / 0x40), 0x80 + n % 0x40)
    elseif n < 0x10000 then
        return string.char(0xE0 + math.floor(n / 0x1000), 0x80 + math.floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
    elseif n < 0x110000 then
        return string.char(0xF0 + math.floor(n / 0x40000), 0x80 + math.floor(n / 0x1000) % 0x40,
            0x80 + math.floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
    end
    return nil
end

local NAMED_ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", shy = "\u{00AD}",
    hellip = "\u{2026}", mdash = "\u{2014}", ndash = "\u{2013}",
    lsquo = "\u{2018}", rsquo = "\u{2019}", ldquo = "\u{201C}", rdquo = "\u{201D}" }

-- (KOReader's own table of named entities where the app is there)
local function entities(s)
    if not s:find("&", 1, true) then return s end
    local ok, util = pcall(require, "util")
    if ok and type(util) == "table" and type(util.htmlEntitiesToUtf8) == "function" then
        local ok_u, out = pcall(util.htmlEntitiesToUtf8, s)
        if ok_u and type(out) == "string" then return out end
    end
    return (s:gsub("&(#?)(%w+);", function(hash, body)
        if hash == "#" then
            local hex = body:match("^[xX](%x+)$")
            local n = hex and tonumber(hex, 16) or tonumber(body)
            return n and codepoint(n) or nil
        end
        return NAMED_ENTITIES[body]
    end))
end

--- A window's HTML as the text a reader sees there: a line break where a
--- block ends (a paragraph, a list item, a heading) or a line is broken, the
--- source's own white space as one space (HTML's rule: a line break in the
--- source is no paragraph), entities as their characters. KOReader's own
--- helper keeps the source's line breaks and puts nothing between two blocks
--- that are not paragraphs, so a paragraph could not be told there.
function WindowChat.htmlText(html)
    if type(html) ~= "string" then return "" end
    local text = html:gsub("<!%-%-.-%-%->", "")
    text = text:gsub("<[sS][tT][yY][lL][eE][^>]*>.-</[sS][tT][yY][lL][eE]%s*>", "")
    text = text:gsub("<[sS][cC][rR][iI][pP][tT][^>]*>.-</[sS][cC][rR][iI][pP][tT]%s*>", "")
    text = text:gsub("<[!%?][^>]*>", "")
    text = text:gsub("%s+", " ")
    text = text:gsub("<%s*/?%s*(%a%w*)[^>]*>", function(tag)
        tag = tag:lower()
        if BLOCK_TAGS[tag] then return "\n" end
        if tag == "td" or tag == "th" then return " " end
        return ""
    end)
    text = entities(text):gsub("\u{00A0}", " ")
    text = text:gsub("[ \t]*\n[ \t\n]*", "\n"):gsub("[ \t]+", " ")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return WindowChat.cleanText(text)
end

-- What a character is to a comparison of two renderings of the same words:
-- a letter or a digit (compared), white space or something that cannot be
-- seen (soft hyphens, joiners, direction marks: left out), or a mark that is
-- drawn (punctuation: left out too, but part of what was selected)
local function classOf(s, i, size)
    local b = s:byte(i)
    if size == 1 then
        if b >= 0x80 then return "letter" end
        local ch = string.char(b)
        if ch:find("[%s%c]") then return "space" end
        if ch:find("%p") then return "mark" end
        return "letter"
    elseif size == 2 then
        -- U+00A0 no-break space, U+00AD soft hyphen
        local b2 = s:byte(i + 1)
        if b == 0xC2 and (b2 == 0xA0 or b2 == 0xAD) then return "space" end
        return "letter"
    elseif size == 3 then
        local b2, b3 = s:byte(i + 1), s:byte(i + 2)
        if b == 0xEF and b2 == 0xBB and b3 == 0xBF then return "space" end  -- U+FEFF
        if b == 0xE2 and (b2 == 0x80 or b2 == 0x81) and b3 then
            -- U+2000 to U+207F: spaces, joiners and direction marks (U+2000 to
            -- U+200F, U+2028 to U+202F, U+205F to U+206F) are not drawn;
            -- dashes, quotes, the ellipsis and the like are
            local cp = (b2 - 0x80) * 0x40 + (b3 - 0x80)  -- its place after U+2000
            if cp <= 0x0F or (cp >= 0x28 and cp <= 0x2F) or (cp >= 0x5F and cp <= 0x6F) then return "space" end
            return "mark"
        end
        -- U+2180 to U+27BF: arrows, mathematical operators, box drawing,
        -- geometric shapes, symbols and dingbats. A window's plain text is
        -- decorated with them where its drawn view has a style instead (a
        -- rule between two messages, a heading's corner mark, a quote's bar,
        -- a task's box, the labels' signs), so a selection that runs over a
        -- heading, a quote or a message's label has none of them: drawn
        -- marks, never letters (B859: such a selection was not found, and
        -- the context chip greyed its Paragraph and Sentence out)
        if b == 0xE2 and b2 and b2 >= 0x86 and b2 <= 0x9E then return "mark" end
    end
    return "letter"
end

local function charSize(b)
    return b < 0xC0 and 1 or b < 0xE0 and 2 or b < 0xF0 and 3 or 4
end

-- A text as the letters and digits it holds, with where each of their bytes
-- stands in the text. What two renderings of the same words differ in is left
-- out: white space (a line the widget wrapped, two blocks with nothing
-- between them), punctuation (KOReader's HTML widget ends a word after a
-- typographic quote or dash, so a selection has a space there where the text
-- has none; a word broken at a line's end has a hyphen) and what cannot be
-- seen (soft hyphens, joiners, direction marks).
local function skeleton(s)
    local out, map, n = {}, {}, 0
    local i, len = 1, #s
    while i <= len do
        local size = charSize(s:byte(i))
        if classOf(s, i, size) == "letter" then
            for k = i, math.min(i + size - 1, len) do
                n = n + 1
                out[n] = s:sub(k, k)
                map[n] = k
            end
        end
        i = i + size
    end
    return table.concat(out), map
end

-- How many drawn marks a selection starts with and ends with (a quote before
-- its first word, a full stop after its last): they are part of it
local function edgeMarks(sel)
    local classes = {}
    local i, len = 1, #sel
    while i <= len do
        local size = charSize(sel:byte(i))
        classes[#classes + 1] = classOf(sel, i, size)
        i = i + size
    end
    local head, tail = 0, 0
    for k = 1, #classes do
        if classes[k] == "letter" then break end
        if classes[k] == "mark" then head = head + 1 end
    end
    for k = #classes, 1, -1 do
        if classes[k] == "letter" then break end
        if classes[k] == "mark" then tail = tail + 1 end
    end
    return head, tail
end

-- A stretch of the text found by its letters, widened over the marks the
-- selection itself starts and ends with, where the text has marks there
local function widen(text, s, e, head, tail)
    while tail > 0 and e < #text do
        local size = charSize(text:byte(e + 1))
        if classOf(text, e + 1, size) ~= "mark" then break end
        e = e + size
        tail = tail - 1
    end
    while head > 0 and s > 1 do
        local i = s - 1
        while i > 1 and text:byte(i) >= 0x80 and text:byte(i) < 0xC0 do i = i - 1 end
        if classOf(text, i, charSize(text:byte(i))) ~= "mark" then break end
        s = i
        head = head - 1
    end
    return s, e
end

-- Whether what was found stands as whole words (selected text always does):
-- no ASCII letter or digit right before it or right after it
local function wholeWords(text, s, e)
    return not (s > 1 and text:sub(s - 1, s - 1):find("%w")) and not (e < #text and text:sub(e + 1, e + 1):find("%w"))
end

-- The first place `needle` stands in `hay` as whole words, else the first
-- place it stands at all. `ends(a, b)` gives a find's two ends as places in
-- the text the words are checked in.
local function findWords(hay, needle, text, ends)
    local first_s, first_e
    local init = 1
    while true do
        local a, b = hay:find(needle, init, true)
        if not a then break end
        local s, e = ends(a, b)
        if not first_s then first_s, first_e = s, e end
        if wholeWords(text, s, e) then return s, e end
        init = a + 1
    end
    return first_s, first_e
end

-- How many letters of a selection's start and of its end place it when its
-- whole run of letters is not in the text
local ANCHOR = 24

-- How many of a neighbour's letters must stand beside a place for it to be
-- told from the text's other places with the same words
local NEAR_MIN = 4

-- Among the places a selection's letters stand in a text, the one whose
-- neighbours are the ones the widget showed around the selection (`around` =
-- { before, after }, a few words each: SelectionExtend.around). nil where the
-- words stand once (the usual way finds them), where no neighbour is known
-- or where none of the places has them.
local function nearest(text, sel, around)
    if type(around) ~= "table" then return nil end
    local sel_letters = skeleton(sel)
    if sel_letters == "" then return nil end
    local before = type(around.before) == "string" and skeleton(around.before) or ""
    local after = type(around.after) == "string" and skeleton(around.after) or ""
    if before == "" and after == "" then return nil end
    local letters, map = skeleton(text)
    local best_s, best_e, best_score, best_whole, places = nil, nil, 0, false, 0
    local init = 1
    while true do
        local a, b = letters:find(sel_letters, init, true)
        if not a then break end
        places = places + 1
        -- how many letters right before this place and right after it are the neighbours'
        local i = 0
        while i < #before and a - 1 - i >= 1 and letters:byte(a - 1 - i) == before:byte(#before - i) do i = i + 1 end
        local j = 0
        while j < #after and b + 1 + j <= #letters and letters:byte(b + 1 + j) == after:byte(1 + j) do j = j + 1 end
        local score = i + j
        local s, e = map[a], map[b]
        local whole = wholeWords(text, s, e)
        if score > best_score or (score == best_score and score > 0 and whole and not best_whole) then
            best_s, best_e, best_score, best_whole = s, e, score, whole
        end
        init = a + 1
    end
    if places < 2 or not best_s then return nil end
    -- (a neighbour of fewer letters than this decides nothing, unless it is all there is)
    if best_score < math.min(NEAR_MIN, #before + #after) then return nil end
    return widen(text, best_s, best_e, edgeMarks(sel))
end

--- Where the selection stands in the window's text: what is before it and
--- what is after, and its two ends there. The text as shown and the words as
--- selected are two renderings: they differ in white space, in the marks
--- around words and in what cannot be seen (a real footnote's words hold
--- soft hyphens), so what is compared is the letters and digits alone, and a
--- selection whose letters differ somewhere inside (a note's number, a
--- picture's caption) is placed by its first and its last words. Words the
--- text holds more than once (a held word, mostly) are found at the place
--- the reader's finger was on, by what the widget showed around them
--- (`around`, B857); without it, at the first.
--- @param around table|nil { before, after } (SelectionExtend.around)
--- @return string|nil prev, string|nil next, number|nil first byte, number|nil last byte (nils when it is not found)
function WindowChat.locate(text, sel, around)
    if type(text) ~= "string" or type(sel) ~= "string" or sel == "" or text == "" then return nil, nil end
    local s, e = nearest(text, sel, around)
    if s then return text:sub(1, s - 1), text:sub(e + 1), s, e end
    s, e = findWords(text, sel, text, function(a, b) return a, b end)
    if not s then
        local sel_letters = skeleton(sel)
        if sel_letters ~= "" then
            local letters, map = skeleton(text)
            s, e = findWords(letters, sel_letters, text, function(a, b) return map[a], map[b] end)
            if not s and #sel_letters >= 2 * ANCHOR then
                local a = letters:find(sel_letters:sub(1, ANCHOR), 1, true)
                local _b0, b
                if a then _b0, b = letters:find(sel_letters:sub(-ANCHOR), a + ANCHOR, true) end
                -- (never a stretch far longer than what was selected)
                if a and b and (b - a + 1) <= 2 * #sel_letters then s, e = map[a], map[b] end
            end
            -- the marks the selection starts and ends with are part of it
            if s then s, e = widen(text, s, e, edgeMarks(sel)) end
        end
    end
    if not s then return nil, nil end
    return text:sub(1, s - 1), text:sub(e + 1), s, e
end

--- How long the window's text is, in characters (the row that sends a long
--- text whole says so)
function WindowChat.size(wc)
    return (select(2, WindowChat.textOf(wc):gsub("[^\128-\191]", "")))
end

--- How long a window's text may be, in characters, and still go along whole
--- by default ("auto"): a looked-up entry, an article's text as shown, an
--- answer, an X-Ray entry (B860; the maintainer, 2026-12-08: "should we just
--- always do the whole text or what should long threshold be? Would an action
--- really be slower?"). Measured that day: the first word of an answer comes
--- as fast with 30,000 characters along as with 2,000, so speed sets no
--- limit; cost does (it grows with every character, at every tap), and so do
--- a small local model's context and a provider's allowance per minute. A
--- longer text sends the paragraph by default and is whole one pick away
--- ("whole", never greyed out).
WindowChat.SHORT_CHARS = 8000

-- The measure for one window. A footnote is the BOOK's own text and goes out
-- as "the text around what you tap", a kind that is allowed by default and
-- promises a page at most unasked: it keeps the measure of the text around a
-- selection on a page. Text that is not the book's (a looked-up entry, an
-- article, an answer) and text that follows what it was built from (an X-Ray
-- entry, a saved result: asked for by those kinds) take the longer one.
local function shortLimit(wc)
    for _i, kind in ipairs(type(wc) == "table" and type(wc.kinds) == "table" and wc.kinds or {}) do
        if kind == "nearby_text" then return limit() end
    end
    return WindowChat.SHORT_CHARS
end

--- Whether the window's text is short: what "auto" sends whole. Counted in
--- characters, as the row that names a long text's length counts them (a
--- text in Arabic or Chinese letters is as long as it reads, not as its
--- bytes).
function WindowChat.isShort(wc)
    local n = WindowChat.size(wc)
    return n > 0 and n <= shortLimit(wc)
end

--- The mode a pick resolves to for this window. "auto" (the default) is the
--- whole text where that is short, else the paragraph. "whole" is the whole
--- text whatever its length: the reader picked it, and its row says how long
--- it is (the maintainer, 2026-12-05: "I thought we limited it to paragraph
--- for long text by default, not permanently disabling the whole text").
function WindowChat.effectiveMode(wc, mode)
    mode = mode or (wc and wc.mode) or WindowChat.DEFAULT_MODE
    if mode == "none" or mode == "sentence" or mode == "paragraph" or mode == "whole" then return mode end
    return WindowChat.size(wc) <= shortLimit(wc) and "whole" or "paragraph"
end

--- The selected words as the window's text writes them. The widget that
--- shows an HTML text hands a selection over as the words it drew, joined by
--- spaces: a word it ended after a typographic apostrophe or dash comes apart
--- (master' s), a word broken at a line's end keeps its hyphen (em- bankment),
--- and the text's own line breaks are gone. Where the same letters are found
--- in the window's text, that stretch of the text is the selection (what is
--- copied, translated, asked about); else the words as handed over.
function WindowChat.asWritten(window, sel)
    if type(sel) ~= "string" or sel == "" then return sel end
    local text = WindowChat.cleanText(WindowChat.textOf(window))
    if text == "" then return sel end
    local _prev, _nxt, s, e = WindowChat.locate(text, sel, type(window) == "table" and window.around or nil)
    if not s then return sel end
    local own = text:sub(s, e)
    -- (never a stretch placed by its two ends alone: its letters are the selection's)
    if own ~= sel and skeleton(own) ~= skeleton(sel) then return sel end
    return own
end

-- Marks that end a sentence. An ASCII one counts where white space (or the
-- text's end) follows it, a full stop only where it ends one
-- (ScopeResolver.stopEnds); the others need nothing after them, but for an
-- ellipsis, which ends none before a lowercase letter.
local SENTENCE_ENDS = { ".", "!", "?", "\u{2026}", "\u{3002}", "\u{FF01}", "\u{FF1F}", "\u{061F}", "\u{06D4}", "\u{0964}" }

-- Where the sentence ends of a text end: the first one's last byte and the
-- last one's (nil, 0 when it holds none)
local function sentenceEnds(s)
    local ScopeResolver = require("koassistant.request.scope_resolver")
    local first, last = nil, 0
    for _i, mark in ipairs(SENTENCE_ENDS) do
        local init = 1
        while true do
            local a, e = s:find(mark, init, true)
            if not a then break end
            local after = s:sub(e + 1, e + 1)
            local ends = #mark > 1 or after == "" or after:find("%s")
            if mark == "." then ends = ends and ScopeResolver.stopEnds(s, a) end
            if mark == "\u{2026}" then ends = not ScopeResolver.lowerNext(s, e + 1) end
            if ends then
                if e > last then last = e end
                if not first or e < first then first = e end
            end
            init = e + 1
        end
    end
    return first, last
end

-- The part of `before` that belongs to the selection's own sentence
local function sentenceStart(before)
    local _first, last = sentenceEnds(before)
    return (before:sub(last + 1):gsub("^%s+", ""))
end

-- A cut made at a count of bytes, moved to where a reader would make it:
-- the text before the selection starts with a whole sentence where one
-- starts inside it (else with a whole word), the text after it ends with one
local function snapStart(s)
    local first = sentenceEnds(s)
    if first and first < #s and s:sub(first + 1):find("%S") then
        return (s:sub(first + 1):gsub("^%s+", ""))
    end
    return (s:gsub("^%S*%s+", "", 1))
end
local function snapEnd(s)
    local _first, last = sentenceEnds(s)
    if last > 0 and s:sub(1, last):find("%S") then return s:sub(1, last) end
    return (s:gsub("%s+%S*$", "", 1))
end

-- Where the selection stands in a description's text, found once (the
-- description is made once and neither its text nor its selection changes)
local function placeOf(wc, text, sel)
    local at = rawget(wc, "_place")
    if not (at and at.text == text and at.sel == sel) then
        local prev, nxt, s, e = WindowChat.locate(text, sel, rawget(wc, "around"))
        at = { text = text, sel = sel, prev = prev, nxt = nxt, s = s, e = e }
        wc._place = at
    end
    return at.prev, at.nxt, at.s, at.e
end

--- Whether the selected words were found in the window's text: the sentence
--- and the paragraph around them need their place
function WindowChat.placed(wc)
    if type(wc) ~= "table" then return false end
    return (placeOf(wc, WindowChat.textOf(wc), wc.sel or "")) ~= nil
end

--- The text that goes along as context, the selection marked >>>like this<<<
--- in it: the whole text, the paragraph the selection stands in (from line
--- break to line break), or its sentence. The window's text is all there (it
--- is no cut of a book), so the cut is made here. "" when the mode is none,
--- when there is nothing but the selection, or when the selection cannot be
--- found for a mode that needs its place. The paragraph and the sentence are
--- never longer than the cap on text around a selection: a longer one is cut
--- on both sides of the selection, at a sentence's end where there is one,
--- the cuts marked; the whole text is the whole text. The marked words are
--- the text's own (the selection as the window's widget hands it over can
--- differ from them in its white space).
function WindowChat.contextText(wc, mode)
    if type(wc) ~= "table" then return "" end
    local eff = WindowChat.effectiveMode(wc, mode)
    if eff == "none" then return "" end
    local text, sel = WindowChat.textOf(wc), wc.sel or ""
    if text == "" then return "" end
    local prev, nxt, s, e = placeOf(wc, text, sel)
    local marked = prev and text:sub(s, e) or sel
    if eff == "whole" then
        if not prev then return text end
        if not (prev .. nxt):find("%S") then return "" end
        return prev .. ">>>" .. marked .. "<<<" .. nxt
    end
    if not prev then return "" end
    local ScopeResolver = require("koassistant.request.scope_resolver")
    local before, after = prev:match("[^\n]*$") or "", nxt:match("^[^\n]*") or ""
    if eff == "sentence" then
        before = sentenceStart(before)
        after = ScopeResolver.limitAfter(after, "sentence") or after
    end
    if not (before .. after):find("%S") then return "" end
    local budget = limit() - #marked
    if budget < 0 then budget = 0 end
    if #before + #after > budget then
        -- half of the room on each side; a side that needs less leaves the
        -- rest to the other (a selection near a long paragraph's start)
        local half = math.floor(budget / 2)
        local keep_before, keep_after = half, half
        if #before < half then
            keep_after = budget - #before
        elseif #after < half then
            keep_before = budget - #after
        end
        if #before > keep_before then before = "\u{2026}" .. snapStart(ScopeResolver.utf8Tail(before, keep_before)) end
        if #after > keep_after then after = snapEnd(ScopeResolver.utf8Head(after, keep_after)) .. "\u{2026}" end
    end
    return before .. ">>>" .. marked .. "<<<" .. after
end

--- The mode whose text really goes along: the mode in effect, or "none"
--- where that has nothing to send (the selected words were not found in a
--- long text, there is nothing but the selection). What the context chip
--- marks as picked.
function WindowChat.sentMode(wc, mode)
    if type(wc) ~= "table" then return "none" end
    if WindowChat.contextText(wc, mode) == "" then return "none" end
    return WindowChat.effectiveMode(wc, mode)
end

--- Where the words were selected, for the model (English, untranslated, as
--- the X-Ray chat's framing is). `no_book` = the window belongs to no book.
--- What is open is "this work" here, never "this book" (B973) nor "this text"
--- (which would be the selected one).
function WindowChat.where(wc, no_book)
    local kind = known(wc and wc.kind)
    local of_book = no_book and "" or " of this work"
    local about_book = no_book and "" or " about this work"
    if kind == "footnote" then
        return "a footnote or note popup" .. of_book
    elseif kind == "dictionary" then
        -- KOReader's lookup window shows whatever its source holds: a
        -- dictionary, and just as well a commentary or a translation that a
        -- plugin or the reader installed as one (the maintainer, 2026-12-05:
        -- "I dont think dictionary content is smart to use for things like
        -- tafseer"). So the window is named in general terms and the
        -- source's own title says what the entry is.
        local from = (wc.title and wc.title ~= "") and string.format(' in "%s"', wc.title) or ""
        if wc.word and wc.word ~= "" then
            return string.format('a lookup popup: the entry for "%s"%s', wc.word, from)
        end
        return "a lookup popup: an entry" .. from
    elseif kind == "wikipedia" then
        if wc.word and wc.word ~= "" then
            return string.format('the Wikipedia article "%s"', wc.word)
        end
        return "a Wikipedia article"
    elseif kind == "chat" then
        return "a chat with an AI assistant" .. about_book
    elseif kind == "saved_result" then
        if wc.title and wc.title ~= "" then
            return string.format('a saved AI-generated result ("%s")%s', wc.title, about_book)
        end
        return "a saved AI-generated result" .. about_book
    elseif kind == "xray" then
        local entry = wc.entry
        if type(entry) == "table" and entry.name and entry.several then
            return entry.status and string.format('a page with the "%s" sections of the X-Rays of several works', entry.name)
                or string.format('a page with what the X-Rays of several works say about "%s" (%s)',
                    entry.name, entry.category or "entry")
        elseif type(entry) == "table" and entry.name and entry.status then
            return string.format('the "%s" section of the X-Ray%s', entry.name, of_book)
        elseif type(entry) == "table" and entry.name then
            return string.format('the X-Ray entry for "%s" (%s)%s', entry.name, entry.category or "entry",
                entry.elsewhere and ", carried from another book's X-Ray" or of_book)
        end
        return "an entry of the X-Ray" .. of_book
    end
    if wc and wc.title and wc.title ~= "" then
        return string.format('a text window ("%s")', wc.title)
    end
    return "a text window"
end

--- What a model is told an X-Ray is, wherever a note names one: the name
--- alone was read as another product's feature and answered about (the
--- maintainer's report of 2026-12-05, an answer that began to explain "Kindle's
--- X-Ray feature").
WindowChat.XRAY_IS = "An X-Ray here is a reader's guide to a work, written by an AI from the work's own text: "
    .. "an entry is analysis, not text from the work itself."

--- How every such note ends (the X-Ray chat's own framing too): what a model
--- is told about where words come from is there to be used, not answered
--- about.
WindowChat.NOTE_RULE = "This note is background only: answer what the reader asks about the text below, "
    .. "and do not mention this note or where the text comes from unless the reader asks."

-- What the text of such a window is, said once more where it matters
local function nature(kind)
    if kind == "xray" then
        return " " .. WindowChat.XRAY_IS
    elseif kind == "saved_result" then
        return " It is AI-generated analysis, not text from the work itself."
    elseif kind == "chat" then
        return " It may be the assistant's own earlier answer, not text from the work itself."
    elseif kind == "dictionary" then
        return " It is reference material the reader looked up (a dictionary, a commentary, a translation"
            .. " or the like, as its title says), not the page being read."
    end
    return ""
end

--- The note a request carries before the selected text: where the words were
--- selected and, with `context`, the window's text they stand in.
--- @param wc table
--- @param context string|nil WindowChat.contextText's ("" or nil = the note alone)
--- @param no_book boolean|nil
--- @return string
function WindowChat.prefix(wc, context, no_book)
    local kind = known(wc and wc.kind)
    -- (`whole`: the chat is about everything the window shows, B842: nothing
    -- was selected)
    local lead = (wc and wc.whole) and "(Note: The text below is everything shown in "
        or "(Note: The reader selected the text below in "
    local note = lead .. WindowChat.where(wc, no_book) .. "."
        .. nature(kind) .. " " .. WindowChat.NOTE_RULE .. ")"
    if type(context) == "string" and context ~= "" then
        note = note .. "\n\nThe text it stands in, for context"
            .. (context:find(">>>", 1, true) and " (the selection is marked >>>like this<<<)" or "")
            .. ":\n" .. context
    end
    return note
end

--- The mark a chat started from a window carries on its record
--- (`launched_from`). An X-Ray entry's stays "xray_chat": the X-Ray browser's
--- X-Ray chats row counts it.
function WindowChat.launchedFrom(wc)
    if type(wc) ~= "table" or wc.kind == "xray" then return "xray_chat" end
    return "window:" .. known(wc.kind)
end

--- The window kind a chat's mark names, nil for any other chat
function WindowChat.kindOf(launched_from)
    if type(launched_from) ~= "string" then return nil end
    local kind = launched_from:match("^window:(.+)$")
    return kind and KIND_SET[kind] and kind or nil
end

--- A short name of the window kind, for the reader (a chat list's label, the
--- input window's title, the context chip's rows)
function WindowChat.kindLabel(kind)
    if kind == "footnote" then return _("Footnote")
    -- (KOReader's lookup window, whatever its source holds: a dictionary, a
    -- commentary, a translation; never named by one of them)
    elseif kind == "dictionary" then return _("Lookup")
    elseif kind == "wikipedia" then return _("Wikipedia")
    elseif kind == "chat" then return _("Chat")
    elseif kind == "saved_result" then return _("Saved result")
    elseif kind == "xray" then return _("X-Ray")
    end
    return _("Text window")
end

--- The label a chat list puts before the title of a chat started from a
--- window ("Footnote · …") or about an X-Ray entry ("X-Ray · …"); nil for any
--- other chat
function WindowChat.listLabel(launched_from)
    if launched_from == "xray_chat" then return WindowChat.kindLabel("xray") end
    local kind = WindowChat.kindOf(launched_from)
    return kind and WindowChat.kindLabel(kind) or nil
end

--- The input window's title
function WindowChat.dialogTitle(wc)
    local kind = known(wc and wc.kind)
    if kind == "xray" then return _("KOAssistant: X-Ray Chat") end
    return T(_("KOAssistant: %1"), WindowChat.kindLabel(kind))
end

--- Where a chat was started, when that is not over its own book's page (the
--- maintainer, 2026-12-04: "a local, debug tag sort of thing, about which
--- document was open when these things happen ... same if you are in file
--- browser"): the book that was open ({ title, author, file }), or
--- { place = "file_browser" } when none was; nil for a chat started over its
--- own book. It goes on the chat's record as `launch_context`, the field a
--- general chat always had for the book it was started beside; a metadata
--- export prints a title where there is one, and no screen reads it yet.
--- @param document_path string|nil the chat's own book (nil = it has none)
function WindowChat.launchContext(document_path)
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and type(ReaderUI) == "table" and ReaderUI.instance or nil
    local file = reader and reader.document and reader.document.file or nil
    if not file then
        if not document_path then return nil end
        return { place = "file_browser" }
    end
    if file == document_path then return nil end
    local props = reader.doc_props
    local author = props and props.authors
    if type(author) == "string" and author:find("\n") then author = author:gsub("\n", ", ") end
    return { title = props and (props.display_title or props.title) or nil, author = author, file = file }
end

--- The row that sends the whole text along, named by what the window shows
function WindowChat.wholeLabel(kind)
    if kind == "footnote" then return _("Whole footnote")
    elseif kind == "dictionary" or kind == "xray" then return _("Whole entry")
    elseif kind == "wikipedia" then return _("Whole article text shown")
    end
    return _("Whole text")
end

--- The same row for this window: a long text says how long it is, since it
--- all goes along
function WindowChat.wholeRow(wc)
    local label = WindowChat.wholeLabel(known(wc and wc.kind))
    if WindowChat.isShort(wc) then return label end
    local n = tostring(WindowChat.size(wc))
    -- (digits in threes)
    local grouped = n:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return T(_("%1 (%2 characters)"), label, grouped)
end

--- A mode's name, for the settings row and the chip's rows
function WindowChat.modeLabel(mode, kind)
    if mode == "none" then return _("Nothing")
    elseif mode == "sentence" then return _("Sentence")
    elseif mode == "paragraph" then return _("Paragraph")
    elseif mode == "whole" then return WindowChat.wholeLabel(kind)
    end
    return _("Whole text when short, else the paragraph")
end

--- The reader's default for a new chat or run (the setting Surrounding Context
--- under Text Selection in Windows)
function WindowChat.defaultMode(features)
    local mode = features and features.window_selection_context
    for _i, m in ipairs(WindowChat.MODES) do
        if m == mode then return mode end
    end
    return WindowChat.DEFAULT_MODE
end

--- The kinds of the reader's data the window's text was made from, as a
--- plain list (what a request that takes that text along is judged by)
function WindowChat.kinds(wc)
    local out = {}
    for _i, kind in ipairs(type(wc) == "table" and type(wc.kinds) == "table" and wc.kinds or {}) do
        if type(kind) == "string" then out[#out + 1] = kind end
    end
    return out
end

local STATE_RANK = { allow = 1, ask = 2, never = 3 }

--- Whether the window's text is nothing new to this provider: a chat's own
--- text (its questions, what it was given, its answers) going back to the
--- provider that answered it. The rule of a reply in an open chat
--- (DataAccess.beforeReply): the same provider is never asked, it already has
--- that text; another one is. An X-Ray entry and a saved result keep
--- following what they were built from whoever built them, as their own
--- chats do.
function WindowChat.knownTo(wc, provider)
    return type(wc) == "table" and wc.kind == "chat" and type(wc.provider) == "string"
        and wc.provider ~= "" and wc.provider == provider
end

--- Where the window's text stands for this provider: "allow" (it goes),
--- "ask" (it goes once the reader says yes, asked where it is sent) or
--- "never" (it stays out), the strictest of the kinds it was made from (the
--- book's values, the provider's column, an answer given in this chat). A
--- window whose text was made from none of the reader's data (a reference
--- entry, a Wikipedia article) is always "allow".
--- @return string state, string|nil the kind that decides it
function WindowChat.contextState(wc, features, provider, path, ui)
    local kinds = WindowChat.kinds(wc)
    if #kinds == 0 then return "allow" end
    if WindowChat.knownTo(wc, provider) then return "allow" end
    local Gates = require("koassistant.request.privacy_gates")
    local ctx = Gates.context(features or {}, provider, { path = path, ui = ui })
    local worst, at = "allow", nil
    for _i, kind in ipairs(kinds) do
        local state = Gates.resolve(kind, ctx)
        if (STATE_RANK[state] or STATE_RANK.ask) > STATE_RANK[worst] then worst, at = state, kind end
    end
    return worst, at
end

--- Whether the window's text may go to this provider now, with no question
--- left to ask
--- @return boolean allowed, string|nil the kind that is not, string|nil its state
function WindowChat.contextAllowed(wc, features, provider, path, ui)
    local state, kind = WindowChat.contextState(wc, features, provider, path, ui)
    if state == "allow" then return true end
    return false, kind, state
end

--- The question's line for each kind the window's text was made from
function WindowChat.amounts(wc)
    local kind = known(wc and wc.kind)
    local line = T(_("the text of this window (%1)"), WindowChat.kindLabel(kind))
    local amounts = {}
    for _i, k in ipairs(WindowChat.kinds(wc)) do amounts[k] = line end
    if kind == "xray" then
        -- (the X-Ray chat's own words for the same text)
        amounts.book_text = _("this X-Ray entry, built from the book's text")
        amounts.annotations = _("this X-Ray entry, built with your notes")
        amounts.highlights = _("this X-Ray entry, built with your highlights")
        amounts.notebook = _("this X-Ray entry, built with your notebook")
    elseif kind == "footnote" then
        amounts.nearby_text = _("the text of this footnote")
    end
    return amounts
end

--- Whether an action's run takes the note at all: a translation and a
--- dictionary action are about the words alone (they have a place of their
--- own for context, and a note before the text is one more thing to
--- translate). What such an action takes of the window's text goes after its
--- request (sectionContext) or where a lookup's sentence goes
--- (dictionaryContext).
function WindowChat.takesNote(action)
    if type(action) ~= "table" then return false end
    if action.id == "translate" or action.translate_view then return false end
    if action.dictionary_action or action.local_handler then return false end
    return true
end

--- How much of the window's text ONE action's run takes along (B846): what
--- the action takes of the text around a selection in the book, the window's
--- text in the page's place. `mode` = what goes with a typed message from
--- this configuration (the reader's pick for the chat, else their default).
---   nothing: a local action, one set never to take the text around a
---     selection (the dictionary family, whose prompts have a place of their
---     own for context), a translation unless its own context switch is on,
---     one with a scope picker or a context place of its own
---   always, whatever `mode` says: an action set to always take it, and a
---     translation with its own switch on (the sentence at least)
---   else: `mode`
--- WHERE that text travels is another matter: in the note for an action that
--- takes one (requestPrefix), in the labelled section after the request for
--- one that takes none (sectionContext, B877: a note before the text would be
--- one more thing to translate).
--- @param action table|nil nil = a typed message
function WindowChat.actionMode(action, features, mode)
    mode = mode or WindowChat.DEFAULT_MODE
    if not action then return mode end
    local Actions = require("koassistant.prompts.actions")
    local always = Actions.effectiveSurroundingContextMode(action, features, nil)
    if always then
        if mode ~= "none" then return mode end
        return always == "paragraph" and "paragraph" or "sentence"
    end
    if mode == "none" then return "none" end
    if Actions.effectiveSurroundingContextMode(action, features, "sentence") then return mode end
    return "none"
end

--- The dictionary's context setting for a run about this book's window (per
--- book, else for all books, else the sentence), as the dispatch resolves it
--- for a word of the book. Recorded on the description when it is made, so
--- the question and the request go by the same value.
function WindowChat.dictMode(features, path, ui)
    local ds
    if type(path) == "string" and path ~= "" then
        local ok, got = pcall(function()
            return require("koassistant.storage.doc_settings").resolve(path, ui)
        end)
        ds = ok and got or nil
    end
    local ok, mode = pcall(function()
        return require("koassistant.books.book_settings").resolveDictionaryContext(ds, features)
    end)
    return ok and mode or "sentence"
end

-- The text around a place in a chat's window, to the ends of the message it
-- stands in. The lines between two messages are the window's own, no words of
-- the chat (B1161): who wrote the next one, and the rule before it
-- (MessageHistory:createResultText; a rule stays dashes where Markdown is not
-- taken out of the text).
local BETWEEN_MESSAGES = { "\u{25B6} User:", "\u{25C9} KOAssistant:", "\u{2500}\u{2500}\u{2500}", "%-%-%-" }
local function ownMessage(prev, nxt)
    for _i, line in ipairs(BETWEEN_MESSAGES) do
        prev = ("\n" .. prev):match("^.*\n" .. line .. "[^\n]*\n%s*(.*)$") or prev
        nxt = nxt:match("^(.-)%s*\n" .. line) or nxt
    end
    return prev, nxt
end

--- The dictionary's context for words selected in a window (B846): what a
--- lookup of a word of the book is given (the sentence around it, the
--- paragraph or a count of characters, by Dictionary Settings), cut from the
--- window's text by the book's own function, the words marked >>>like this<<<.
--- "" when the mode is none, when the words are not found in the text or
--- when there is nothing around them.
--- @param mode string|nil "sentence" | "paragraph" | "characters" | "none"
--- @param chars number|nil the characters mode's count each side
function WindowChat.dictionaryContext(wc, mode, chars)
    if type(wc) ~= "table" or wc.whole then return "" end
    if mode == nil or mode == "none" then return "" end
    local text, sel = WindowChat.textOf(wc), wc.sel or ""
    if text == "" then return "" end
    local prev, nxt, s, e = placeOf(wc, text, sel)
    if not prev then return "" end
    if wc.kind == "chat" then prev, nxt = ownMessage(prev, nxt) end
    if not (prev .. nxt):find("%S") then return "" end
    local ScopeResolver = require("koassistant.request.scope_resolver")
    return ScopeResolver.trimContext(prev, nxt, text:sub(s, e), mode, { char_count = chars }) or ""
end

-- The dictionary context mode a run from this configuration goes by: the
-- dictionary window's own toggle for a re-run, else what was resolved for
-- the window's book when the description was made
local function runDictMode(features, wc)
    if features and features._dictionary_context_explicit and features.dictionary_context_mode then
        return features.dictionary_context_mode
    end
    return wc.dict_mode or (features and features.dictionary_context_mode) or "sentence"
end

--- What a request from this configuration would send of the reader's data
--- beyond the selected words: the kinds the window's text was made from,
--- where the run takes some of that text (a typed message and an action that
--- answers about the words by the mode, one that gets a word's sentence by the
--- dictionary's own setting). Optional, as the text around a selection on a
--- page is: the request goes on without it. It is asked for where it is sent
--- (the input window's Send, an action's run), as the text around a selection
--- in the book is; nothing is asked to open the chat or to pick how much goes
--- along.
--- @param features table the run's own (reads _window_chat)
--- @param action table|nil the action about to run (nil = a typed message)
--- @param provider string|nil where the request goes (a chat's own text is
---   nothing new to the provider that answered it: nothing to ask)
--- @return table|nil kinds ({ kind, required = false } entries), table|nil amounts
function WindowChat.neededKinds(features, action, provider)
    local wc = features and features._window_chat
    if type(wc) ~= "table" then return nil end
    if WindowChat.knownTo(wc, provider) then return nil end
    local sends = WindowChat.contextText(wc, WindowChat.actionMode(action, features, wc.mode)) ~= ""
    if not sends and require("koassistant.prompts.actions").takesWordContext(action) then
        sends = WindowChat.dictionaryContext(wc, runDictMode(features, wc),
            features.dictionary_context_chars) ~= ""
    end
    if not sends then return nil end
    local kinds = {}
    for _i, kind in ipairs(WindowChat.kinds(wc)) do kinds[#kinds + 1] = { kind = kind, required = false } end
    if #kinds == 0 then return nil end
    return kinds, WindowChat.amounts(wc)
end

--- The description as it may go to this provider: what other books of the
--- group gave to the X-Ray text a window shows stays out of the request where
--- such a book is on Never (B1027; `made` is that text's own record). Words
--- selected in such a part go as the reader's own pick, with nothing of the
--- part around them. The description itself where nothing is left out.
--- @param path string|nil the window's book
function WindowChat.sendable(wc, features, provider, path, ui)
    if type(wc) ~= "table" or type(wc.made) ~= "table" then return wc end
    local text = require("koassistant.request.privacy_gates").sendable(wc.made.text, wc.made, features or {}, provider,
        { path = path, ui = ui })
    if text == wc.made.text then return wc end
    local copy = {}
    for k, v in pairs(wc) do copy[k] = v end
    copy.text, copy.made, copy._place = WindowChat.cleanText(text), nil, nil
    return copy
end

--- What a request from this configuration carries before its selected text:
--- the note, with the window's text where the run takes it (`actionMode`)
--- AND it may go to this provider. Nothing for a configuration that is no
--- window's.
--- @param features table the run's own features (reads _window_chat)
--- @param provider string|nil where the request goes
--- @param path string|nil the window's book (nil = none)
--- @param ui table|nil
--- @param action table|nil the action that runs (nil = a typed message)
--- @return string|nil prefix
--- @return table kinds the kinds that went along with the window's text ({} when none did)
function WindowChat.requestPrefix(features, provider, path, ui, action)
    local wc = features and features._window_chat
    if type(wc) ~= "table" then return nil, {} end
    wc = WindowChat.sendable(wc, features, provider, path, ui)
    -- (an action that takes no note has the window's text after its request,
    -- sectionContext: never twice)
    local context = ""
    if not action or WindowChat.takesNote(action) then
        context = WindowChat.contextText(wc, WindowChat.actionMode(action, features, wc.mode))
    end
    local sent = {}
    if context ~= "" then
        if WindowChat.contextAllowed(wc, features, provider, path, ui) then
            sent = WindowChat.kinds(wc)
        else
            context = ""
        end
    end
    return WindowChat.prefix(wc, context, path == nil), sent
end

--- The window's text where it travels AFTER the request, in the labelled
--- section the book's text around a selection has (B877): for an action that
--- takes that text and no note. A translation with its own context switch on
--- is the built-in case; a reader's own action shown as a translation, or a
--- dictionary action set to take the text around a selection, is the other. As much as
--- `actionMode` says, the selected words marked. Whether it may go to the
--- provider is the dispatch's to judge, by what the window's text was made
--- from (contextAllowed), as it judges the note's text.
--- @param wc table the run's description (features._window_chat)
--- @param action table the action that runs
--- @param features table the run's own
--- @param no_book boolean|nil the window belongs to no book
--- @return string text ("" = nothing goes this way)
--- @return string|nil label the line above it
function WindowChat.sectionContext(wc, action, features, no_book)
    if type(wc) ~= "table" or type(action) ~= "table" then return "", nil end
    if WindowChat.takesNote(action) then return "", nil end
    local text = WindowChat.contextText(wc, WindowChat.actionMode(action, features, wc.mode))
    if text == "" then return "", nil end
    -- (the book's own label for this section, Templates.SURROUNDING_CONTEXT_LABEL,
    -- with the window in the document's place)
    local label = "Surrounding context from " .. WindowChat.where(wc, no_book)
        .. (text:find(">>>", 1, true) and " (the highlighted passage is marked with >>> <<<)" or "")
        .. ". Use it only to inform your response; respond about the highlighted passage:"
    return text, label
end

--- The description a run's configuration carries: the window's own plus the
--- selection and the mode. A copy: the window's table is the window's.
function WindowChat.describe(window, sel, mode)
    local wc = {}
    for k, v in pairs(type(window) == "table" and window or {}) do wc[k] = v end
    wc.kind = known(wc.kind)
    -- the text itself, read now: the description outlives the window
    -- (without the soft hyphens a real footnote's words hold)
    wc.text = WindowChat.cleanText(WindowChat.textOf(window))
    wc._place = nil
    wc.sel = sel
    wc.mode = mode or WindowChat.DEFAULT_MODE
    return wc
end

--- A run of ONE action on words that stand in a window: a row of the
--- selection menu, the dictionary bypass on a word held there, a button of
--- KOReader's dictionary window on a word looked up from there (B846, B857).
--- The run's own configuration is told what window the words stand in
--- (`_window_chat`: the description, the reader's setting for windows, the
--- dictionary's setting for the window's book), and an action that answers
--- about the words gets the note that says so; what of the window's text goes
--- along is settled at the dispatch, after its question (requestPrefix, the
--- dictionary's place for context). The owner is applied first: a window of no
--- book is said to be of none.
--- @param cfg table the run's own configuration
--- @param window table|nil what the window handed over (nil = nothing known: nothing done)
--- @param text string the words
--- @param action table the action that runs
--- @param book_path string|nil the window's book
--- @return table|nil the description
function WindowChat.attachToRun(cfg, window, text, action, book_path, ui)
    if type(window) ~= "table" or type(cfg) ~= "table" or type(cfg.features) ~= "table" then return nil end
    local features = cfg.features
    local wc = WindowChat.describe(window, text, WindowChat.defaultMode(features))
    wc.dict_mode = WindowChat.dictMode(features, book_path, ui)
    features._window_chat = wc
    if WindowChat.takesNote(action) then
        features._xray_context_prefix = WindowChat.prefix(wc, nil, features._xray_entry_book == false)
    end
    return wc
end

--- Whether the window has text around the words for an action that gets a
--- word's sentence: what its answer's own context switch turns on and off (a
--- window that holds the words and nothing else has none)
function WindowChat.hasDictionaryContext(wc, chars)
    if type(wc) ~= "table" then return false end
    local mode = (wc.dict_mode and wc.dict_mode ~= "none") and wc.dict_mode or "sentence"
    return WindowChat.dictionaryContext(wc, mode, chars) ~= ""
end

--- The context chip of the input window, for a chat about text selected in a
--- window: how much of the window's text goes along. A tap opens the choices
--- for this chat, a hold the reader's standing choice for every window (the
--- chips' own pattern: tap = this chat, hold = the default).
--- @param cfg table the chat's own configuration
--- @param o table { plugin, ui, path, emoji, refresh }
--- @return table { text, callback, hold_callback } | nil
function WindowChat.chip(cfg, o)
    local wc = cfg and cfg.features and cfg.features._window_chat
    if type(wc) ~= "table" or WindowChat.textOf(wc) == "" then return nil end
    -- a chat about the whole of a window has nothing more of it to take along
    if wc.whole then return nil end
    -- on = something goes along unless the reader said Never (text on Ask
    -- is asked for at Send, as the text around a selection on a page is)
    local on = WindowChat.contextText(wc) ~= ""
        and WindowChat.contextState(wc, cfg.features, cfg.provider, o.path, o.ui) ~= "never"
    local label
    if on then
        label = o.emoji and "\u{1F3AF} 1" or T(_("Ctx (%1)"), 1)
    else
        label = o.emoji and ("\u{1F3AF} " .. _("OFF")) or _("Ctx off")
    end
    return {
        text = label,
        opens_menu = true,
        callback = function() WindowChat.pickContext(cfg, o) end,
        hold_callback = function() WindowChat.pickDefault(cfg, o) end,
    }
end

--- The chip's choices: the whole text, the paragraph, the sentence, nothing.
--- A pick asks nothing: text the reader has not allowed yet is asked for
--- where it is sent (the Send, an action's run), and the Send goes on without
--- it on a no. Text the reader set to Never stays out: a pick of it says so,
--- with the door to that setting. The row marked is what really goes along.
function WindowChat.pickContext(cfg, o)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local features = cfg.features
    local wc = features._window_chat
    local current = WindowChat.sentMode(wc)
    if WindowChat.contextState(wc, features, cfg.provider, o.path, o.ui) == "never" then current = "none" end
    local dialog
    local function done()
        if o.refresh then o.refresh() end
    end
    local function set(mode)
        UIManager:close(dialog)
        -- (picked for this chat: a change of the default no longer moves it)
        if mode == "none" then
            wc.mode, wc.picked = "none", true
            done()
            return
        end
        local function apply()
            wc.mode, wc.picked = mode, true
            done()
        end
        if WindowChat.contextState(wc, features, cfg.provider, o.path, o.ui) ~= "never" then
            apply()
            return
        end
        -- Never, for this book, for all books or said in this chat: the
        -- refusal names where it is set (an answer given in this chat is
        -- asked again)
        local kinds = {}
        for _i, k in ipairs(WindowChat.kinds(wc)) do kinds[#kinds + 1] = { kind = k, required = true } end
        require("koassistant.ui.data_access").withAccess(o.plugin, nil, {
            features = features, provider = cfg.provider, path = o.path, ui = o.ui,
            kinds = kinds, action_name = _("Chat/Action"), amounts = WindowChat.amounts(wc),
            on_cancel = done, on_refused = done,
        }, apply)
    end
    local rows = {}
    local function row(mode, text, enabled)
        rows[#rows + 1] = { {
            text = ((mode == current) and "\u{25CF} " or "\u{25CB} ") .. text,
            enabled = enabled ~= false,
            callback = function() set(mode) end,
        } }
    end
    row("whole", WindowChat.wholeRow(wc))
    -- (the paragraph and the sentence need the selection's place in the text)
    local placed = WindowChat.placed(wc)
    row("paragraph", _("Paragraph"), placed)
    row("sentence", _("Sentence"), placed)
    row("none", _("Nothing"))
    rows[#rows + 1] = { { text = _("Close"), callback = function() UIManager:close(dialog) end } }
    dialog = ButtonDialog:new{
        title = _("Surrounding Context from this window (for this chat)"),
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- A long press on the chip: the window every button of the toolbar has (hold_window.lua),
--- with what goes along from a window by default (the setting Surrounding Context under Text
--- Selection in Windows), for a chat started on words selected in one and for an action run
--- on them. A pick is the setting; a chat the reader has made no pick for takes it at once.
function WindowChat.pickDefault(cfg, o)
    local features, plugin = cfg.features, o.plugin
    local wc = features._window_chat
    local function set(mode)
        features.window_selection_context = mode
        if plugin and plugin.settings then
            local stored = plugin.settings:readSetting("features") or {}
            stored.window_selection_context = mode
            plugin.settings:saveSetting("features", stored)
            plugin.settings:flush()
            if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        end
        if type(wc) == "table" and not wc.picked then wc.mode = mode end
    end
    require("koassistant.ui.hold_window").show{
        plugin = plugin, name = _("Surrounding Context"),
        about = _("How much of a window's text goes along with the words you select in it.")
            .. "\n" .. _("A tap on the button picks it for this chat."),
        rows = function(win)
            local current, choices = WindowChat.defaultMode(features), {}
            for i, mode in ipairs(WindowChat.MODES) do
                choices[i] = {
                    text = ((mode == current) and "\u{25CF} " or "\u{25CB} ") .. WindowChat.modeLabel(mode),
                    callback = function()
                        set(mode)
                        win.redraw()
                    end,
                }
            end
            -- (the first one's name fills a row)
            return { { choices[1] }, { choices[2], choices[3] }, { choices[4], choices[5] } }
        end,
        place = function(win)
            return require("koassistant.ui.action_hold").place(plugin, win,
                { surface = "toolbar", id = "scope", on_change = o.refresh })
        end,
        settings = "window_selection", back = o.refresh,
        on_close = function(changed)
            if changed and o.refresh then o.refresh() end
        end,
    }
end

--- "Chat/Action": the input window on the selection, as the X-Ray
--- chat's opens on an entry. The chat is the window's book's (B829), its
--- action list the X-Ray Chat list, its request says where the words were
--- selected, and the window's text goes along as the reader's default says.
--- Nothing is asked to open it: text that needs the reader's yes is asked
--- for at the Send (or at an action's run), as everywhere.
--- @param text string the selected words
--- @param o table { ui, plugin, configuration, document_path, window }
function WindowChat.start(text, o)
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local Dialogs = require("koassistant.ui.dialogs")
    local cfg = ChatGPTViewer.selectionRunConfig(o.plugin, o.configuration)
    local features = cfg.features
    local owner = ChatGPTViewer.selectionOwner(o.document_path)
    ChatGPTViewer.applySelectionOwner(cfg, owner)
    -- a selection of a window: never a passage of the open book
    features._non_document_selection = true
    features.selection_data = nil
    features.is_book_context = nil
    features.is_library_context = nil
    features.is_general_context = nil
    features.book_metadata = nil
    local wc = WindowChat.describe(o.window, text, WindowChat.defaultMode(features))
    wc.dict_mode = WindowChat.dictMode(features, owner.book, o.ui)
    features._window_chat = wc
    -- the pseudo-context the X-Ray chat made: its own action list, no saved
    -- results row, no book scope
    features._xray_chat_context = true
    features._hide_artifacts = true
    features._xray_chat_highlights = nil
    features._xray_chat_made = nil
    -- The dialog's own book: the window's, named as a chat about a book that
    -- need not be open names it; the open reader only where the window's book
    -- IS the open one
    local ui = o.ui
    local open_file = ui and ui.document and ui.document.file or nil
    if owner.book and owner.book ~= open_file then
        if not (features.book_metadata and features.book_metadata.file == owner.book) then
            local title, authors
            local ok = pcall(function()
                title, authors = require("koassistant.books.book_groups").displayProps(owner.book, ui)
            end)
            features.book_metadata = { file = owner.book, title = ok and title or nil, author = ok and authors or nil }
        end
        ui = nil
    elseif owner.store then
        -- a general or a library chat's window: no book at all
        ui = nil
    end
    if not ui or not ui.document then
        features._exclude_action_flags = { "use_book_text", "use_annotations" }
    end
    local path = owner.book or nil
    features._xray_context_prefix = WindowChat.requestPrefix(features, cfg.provider, path, o.ui)
    Dialogs.showChatGPTDialog(ui, text, cfg, nil, o.plugin)
end

return WindowChat
