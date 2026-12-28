--[[--
Compact entity card (A10 point-4, ref #78 / #63): ONE landing surface for
exact entity hits — the ambient-mark tap and both selection intercepts all
open this instead of jumping straight into the full browser entry.

Two tiers (maintainer design 2026-08-14; the upcoming rules of B269 and #120):
- The CARD is the identification tier: name, category (+ role when the
  artifact has one — "Protagonist / Supporting"), the description's first
  sentence. For an entity known only from the NEXT checkpoint built past
  the reading position (pickAheadRung) it is staged: the tapped name as
  written, then one line, then the confirm — "know who characters are when
  they first appear" — the deliberate, bounded peek. Where that checkpoint
  reaches far past the reader (an X-Ray of the whole book, read from its
  start) the one line is left out (B1006, `hit.far`).
- Tapping the card is the position tier: it resolves against the INSTALLED
  artifact via the existing exact-match lookup path (browser detail, natural
  back stack). An entity that exists ONLY ahead reveals its full entry
  behind a confirm, whatever the spoiler setting (it exists only while the
  install waits); the confirm box also offers Matching… (B590).

Names on a card lead on (B1047): the entries its text names, and those its
entry is connected with (a small line under the text), are links with the
dotted line of a marked name; a tap on one shows that entry's card in this
one's place, with a way back. They lead to entries of the X-Ray the card's
entry is from (`hit.within`), so to nothing that X-Ray does not show anyway.
An upcoming entry has none.

A name that several entries have (B1049): the card shows them all, one under
the other, each in short, the one the page likelier means first
(koassistant/xray/xray_who.lua). A tap on one opens that one, a tap elsewhere
on the card the lookup's own question. One thing listed in two categories is
one entry's card, with a line that leads to the other listing.

Two presentation styles (round 15, `features.xray_card_style`):
- "footnote" (default): KOReader's FootnoteWidget — the bottom panel readers
  know from footnote popups, rendered with the book's margins/font size.
  Tap the panel (or swipe west / Press) = full entry; tap outside = dismiss.
- "popup": the plugin's MinimalPopup — a small floating window anchored next
  to the tapped word when selection geometry is available (EPUB; centered
  fallback). Tap inside = full entry (its native expand idiom); outside =
  dismiss.

The module is UI + pure resolution only; routing and the landing preference
(`features.xray_card_landing`) live in main.lua's AskGPT:openXrayCard, which
passes { style, ui, sboxes, on_full } through `opts`.
]]

local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local XrayPage = require("koassistant.xray.xray_page")
local NameLinks = require("koassistant.xray.name_links")
local esc = NameLinks.escape

local XrayCard = {}

-- How much of the book past the reader's page the next checkpoint may cover
-- for its first sentence to be shown on a tap (B1006): the look ahead is for
-- the chapters to come, and what is written with the end in view can tell it
local LOOK_AHEAD = 1 / 3

--- Where a text's first sentence ends (XrayParser.sentenceEnd: the rule the
--- stored entries' opening sentences are found with too).
XrayCard.sentenceEnd = require("koassistant.xray.xray_parser").sentenceEnd

-- A text of more than `cap` bytes cut at its last whole word within them,
-- the cut marked
local function capped(first, cap)
    if #first > cap then
        first = first:sub(1, cap)
        -- Never split a multibyte character (a CJK sentence has no spaces
        -- for the word-boundary trim to find)
        while #first > 0 and first:byte(-1) >= 0x80 and first:byte(-1) < 0xC0 do
            first = first:sub(1, -2)
        end
        if #first > 0 and first:byte(-1) >= 0xC0 then first = first:sub(1, -2) end
        if first:find("%s") then first = first:gsub("%s+%S*$", "") end
        first = first .. "…"
    end
    return first
end

--- First sentence of a description, capped — the identification line.
--- Pure (unit-testable). Sentence end = period/question/exclamation (ASCII +
--- Arabic ؟ / ۔) followed by whitespace; falls back to a word-boundary cap.
--- @param desc string|nil
--- @param whole number|nil a sentence that ends within this many bytes is
---   never cut (nil = the cap holds for every one)
--- @return string ("" when nothing usable)
function XrayCard.firstSentence(desc, whole)
    if type(desc) ~= "string" then return "" end
    local s = desc:match("^%s*(.-)%s*$") or ""
    if s == "" then return "" end
    -- A non-breaking space after the terminator is not %s in Lua (ASCII
    -- only), so "captain.\194\160He" never found its end and the whole
    -- description rendered (device 2026-09-07: some cards full, some cut)
    s = (s:gsub("\194\160", " "))
    local cut = XrayCard.sentenceEnd(s .. "\n") -- (the last one ends where the text does)
    if whole and cut and cut <= whole then return s:sub(1, cut) end
    return capped(cut and s:sub(1, cut) or s, 220)
end

--- The item's description-ish text, whatever field the category uses.
local function itemText(item)
    if type(item) ~= "table" then return "" end
    for _idx, f in ipairs({ "description", "definition", "significance", "summary" }) do
        if type(item[f]) == "string" and item[f] ~= "" then return item[f] end
    end
    return ""
end
XrayCard.itemText = itemText

-- The card's one sentence of an entry. It is whole up to 400 bytes: the one
-- that says who a main character is runs past the cap (B1188)
local function whoSentence(item)
    return XrayCard.firstSentence(itemText(item), 400)
end

-- A to Z as a to z and nothing else, whatever the system's locale makes of
-- the other bytes
local function asciiLower(s)
    return (s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end))
end

-- What a row of `lines` lines shows of a text that starts at `s`: the text
-- as it runs on, cut where a row of that many lines has long ended on any
-- screen (the row cuts it at its own end). It does not stop at the first
-- sentence: one of two words ("… is now dead.") left the row saying nothing
-- of who the entry is (B977). One line holds no line break, and more than
-- one no empty line (an entry's later news are paragraphs of their own).
local RUN_ON_BYTES = 300
local function shownText(s, lines)
    if type(s) ~= "string" then return "" end
    s = ((s:match("^%s*(.-)%s*$") or ""):gsub("\194\160", " "))
    if type(lines) ~= "number" or lines <= 1 then
        return capped((s:gsub("%s+", " ")), 220)
    end
    return capped((s:gsub("%s*\n%s*", "\n")), 220 + RUN_ON_BYTES * (lines - 1))
end

-- A sentence that opens with the entry's own name and a space, from after
-- the name, the cut marked; any other sentence as it is
local function afterOwnName(line, name)
    if line == "" or type(name) ~= "string" or name == "" then return line end
    local n = #name
    if line:sub(n + 1, n + 1) == " " and asciiLower(line:sub(1, n)) == asciiLower(name) then
        local rest = line:sub(n + 2):match("^%s*(.-)$")
        if rest ~= "" then return "… " .. rest end
    end
    return line
end

--- The line under a name in the X-Ray browser's lists: the start of the
--- entry's text, as it runs on past its first sentence, cut where no row
--- shows more (a row of one line, or of two in the lists' Two lines look).
--- A text that opens with the entry's own name and a space starts after it,
--- the cut marked ("… has come inland to mind the orchard. She is new."):
--- the name stands right above the line, so read together they are the
--- text as written. Only the name as the entry spells it (the capitals of
--- A to Z aside: "The Warden inspects..." under "the Warden"), and only
--- before a space, so nothing is guessed about grammar and the rule holds
--- in any language. Pure.
--- @param item table The entry (or a carried entry)
--- @param name string|nil The name the row shows
--- @param lines number|nil The lines the row shows (default 1)
--- @return string ("" when the entry has no text)
function XrayCard.listLine(item, name, lines)
    return afterOwnName(shownText(itemText(item), lines), name)
end

-- How an entry's text begins, in a few words: what tells two entries of one
-- name apart where a whole line has no room. About forty letters: a text in
-- another script than Latin has two or three bytes to a letter.
local function beginning(item, name)
    local line = XrayCard.listLine(item, name)
    local first = (line:gsub("^… ", "")):byte(1) or 0
    return (capped(line, first < 0x80 and 40 or 72):gsub("%.$", ""))
end

--- The rows of a choice between entries that hold one name: "<name>  ·  <what>",
--- `what` being what the choice says of each (its category, the book it comes
--- from). Rows that would read the same (two people of one main name) say how
--- the entry's text begins in its place. Pure.
--- @param rows table { { name, what, item }, ... }
--- @return table the texts, in the rows' order
function XrayCard.choiceTexts(rows)
    local out, times = {}, {}
    for i, r in ipairs(rows) do
        out[i] = r.name .. "  \u{00B7}  " .. r.what
        times[out[i]] = (times[out[i]] or 0) + 1
    end
    for i, r in ipairs(rows) do
        local words = times[out[i]] > 1 and beginning(r.item, r.name) or ""
        if words ~= "" then out[i] = r.name .. "  \u{00B7}  " .. words end
    end
    return out
end

--- The question which of the entries that have one name is meant: a small
--- window in the middle of the screen, a row each (choiceTexts). A tap beside
--- it answers nothing. Every door that has to ask opens this one.
--- @param title string
--- @param rows table { { name, what, item, open = function() }, ... } in the
---   order they are shown in
--- @param last table|nil { text, callback = function()|nil }: a row under
---   them, which closes the window first as they do
--- @return table the window
function XrayCard.askWhich(title, rows, last)
    local window
    local buttons = {}
    for i, text in ipairs(XrayCard.choiceTexts(rows)) do
        buttons[i] = { { text = text, align = "left", callback = function()
            UIManager:close(window)
            rows[i].open()
        end } }
    end
    if last then
        buttons[#buttons + 1] = { { text = last.text, callback = function()
            UIManager:close(window)
            if last.callback then last.callback() end
        end } }
    end
    window = require("ui/widget/buttondialog"):new{ title = title, buttons = buttons }
    UIManager:show(window)
    return window
end

--- That question about a name several entries of one X-Ray have, for a caller
--- that has the hit of them (`choices`) and its own way to an entry's page.
--- @param hit table
--- @param open function(hit): the one the reader picked
--- @return table the window
function XrayCard.askWhichOf(hit, open)
    local rows = {}
    for i, h in ipairs(hit.choices) do
        rows[i] = { name = h.name, item = h.item,
            what = h.source == "carried" and T(_("Carried from %1"), h.source_title or _("earlier books"))
                or tostring(h.category_label or h.category_key),
            open = function() open(h) end }
    end
    return XrayCard.askWhich(T(_("\"%1\" matches %2 entries"), hit.query, #rows), rows)
end

-- A match that ends within this many bytes of its sentence's start shows in
-- a row that starts at the sentence's start (a row of a 6 inch screen holds
-- about sixty letters of the line)
local MATCH_IN_VIEW = 48
-- Each further line of a row holds at least this many bytes more
local MATCH_PER_LINE = 60
-- How much of the sentence stands before a match the line starts close to
local MATCH_LEAD = 30
-- A stretch without spaces longer than this is cut letter by letter (a
-- sentence in a script that writes no spaces)
local LONG_WORD = 60

-- Where the words of `s` start and end (byte positions)
local function wordSpans(s)
    local starts, ends = {}, {}
    local pos = 1
    while true do
        local a, b = s:find("%S+", pos)
        if not a then break end
        if b - a + 1 > LONG_WORD then
            local i = a
            while i <= b do
                local c = s:byte(i)
                local len = c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 1
                starts[#starts + 1], ends[#ends + 1] = i, math.min(i + len - 1, b)
                i = i + len
            end
        else
            starts[#starts + 1], ends[#ends + 1] = a, b
        end
        pos = b + 1
    end
    return starts, ends
end

-- The first index in lo..hi for which ok(i) holds, ok being false then true
local function firstTrue(lo, hi, ok)
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if ok(mid) then hi = mid else lo = mid + 1 end
    end
    return lo
end

--- The line under a name in a list of search results, for an entry found by
--- its text: the sentence that holds the match, so the row shows why it is
--- listed. A match far into a long sentence starts the line a few words
--- before it, the cut marked ("… kept the ledgers of the orchard until …").
--- The first sentence with the match near its start is the line every list
--- shows (listLine). Pure.
--- @param item table The entry (or a carried entry)
--- @param name string|nil The name the row shows
--- @param holds function|nil The search's own rule for a text
---   (XrayParser.searchMatcher(query)); without it, listLine
--- @param lines number|nil The lines the row shows (default 1): in more than
---   one the text runs on past the sentence, and a match that far in is
---   still in view from the sentence's start
--- @param before number|nil How many letters the row shows ahead of the line
---   (the book a saved chat is about): the match comes that much closer
--- @return string ("" when the entry has no text)
function XrayCard.matchLine(item, name, holds, lines, before)
    local text = itemText(item)
    if type(holds) ~= "function" or text == "" then return XrayCard.listLine(item, name, lines) end
    local more = type(lines) == "number" and lines > 1
    local in_view = MATCH_IN_VIEW + (more and MATCH_PER_LINE * (lines - 1) or 0) - (before or 0)
    local s = ((text:match("^%s*(.-)%s*$") or ""):gsub("\194\160", " "))
    local pos, first = 1, true
    while pos <= #s do
        local rest = s:sub(pos)
        local cut = XrayCard.sentenceEnd(rest)
        local sentence = cut and rest:sub(1, cut) or rest
        if holds(sentence) then
            local starts, ends = wordSpans(sentence)
            local n = #starts
            -- The word the match ends in, then the word it starts in
            local k = n > 0 and firstTrue(1, n, function(i) return holds(sentence:sub(1, ends[i])) end) or 0
            if k > 0 and ends[k] > in_view then
                local j = k + 1 - firstTrue(1, k, function(i)
                    return holds(sentence:sub(starts[k + 1 - i], ends[k]))
                end)
                local from = j
                while from > 1 and starts[j] - starts[from - 1] <= MATCH_LEAD do from = from - 1 end
                if from > 1 then
                    return "… " .. shownText(rest:sub(starts[from]), lines)
                end
            end
            -- The text runs on from the sentence, as far as the row shows
            local shown = shownText(rest, lines)
            if first then return afterOwnName(shown, name) end
            return shown
        end
        if not cut then break end
        pos = pos + cut
        pos = s:find("%S", pos) or (#s + 1)
        first = false
    end
    return XrayCard.listLine(item, name, lines)
end

--- The card's body at "Full entry": the entry as its own page words it
--- (XrayParser.formatItemDetail: the description, details, evidence,
--- significance, what other books add), without the name line the card's head
--- already carries and without its other names and its connections (the card
--- has a line of its own for each). It was the description alone, so the
--- Significance of a place, an idea or an argument never reached a card that
--- was set to show the full entry. Pure.
local function fullBody(hit)
    local item = type(hit) == "table" and hit.item
    if type(item) ~= "table" then return "" end
    local plain = itemText(item)
    local ok, body = pcall(require("koassistant.xray.xray_parser").formatItemDetail,
        item, hit.category_key, { omit_connections = true, omit_names = true })
    if ok and type(body) == "string" then
        body = body:gsub("^[^\n]*", "", 1):gsub("^%s+", ""):gsub("%s+$", "")
        -- a category the formatter does not know prints no description: the
        -- plain text is the better card then
        if body ~= "" and (plain == "" or body:find(plain:sub(1, 40), 1, true)) then
            return body
        end
    end
    return plain
end
XrayCard._fullBody = fullBody

-- What a tap on the card leads to, said under its text. A card that shows
-- the first sentence leads to the full entry; one that is set to show the
-- whole entry already has (B868; the maintainer, 2026-12-08: "tap to reveal
-- full shouldn't be there when it is literally the full one"): its tap opens
-- the entry's page, where its buttons are.
local function tapHint(opts)
    if opts and opts.card_length == "full" then return _("Tap for the entry's page") end
    return _("Tap for the full entry")
end

--- What a card shows of an entry at or behind the reader: its first sentence,
--- or the whole entry when the card is set to it.
local function bodyFor(hit, opts)
    if opts.card_length == "full" then return fullBody(hit) end
    return whoSentence(hit.item)
end

-- A role of up to this many bytes stands beside the category ("Protagonist",
-- as a story's are); a longer one ("Son of ..., father of ..., the first to
-- ...", as a nonfiction work's can be) has a line of its own.
local ROLE_BESIDE = 48
-- What a card shows of such a role, on two or three small lines: no role in
-- fifty stored X-Rays came near it (the longest was 170 bytes).
local ROLE_BYTES = 240

-- The entry's role in one line, "" when it has none
local function roleOf(hit)
    local role = type(hit.item) == "table" and hit.item.role
    if type(role) ~= "string" then return "" end
    return (role:gsub("%s+", " "):gsub("^%s+", ""):gsub("[%s%.]+$", ""))
end

--- "Category (Role)" — the classification half of the identity line. A role
--- that is too long to stand there has its own line (roleLine).
--- @return string
--- @return string|nil the role in it
local function kindLabel(hit, no_role)
    local label = type(hit.category_label) == "string" and hit.category_label or ""
    local role = no_role and "" or roleOf(hit)
    if role == "" or #role > ROLE_BESIDE then return label end
    return label ~= "" and (label .. " (" .. role .. ")") or role, role
end

--- Who somebody is, when that takes more words than fit beside the category:
--- a small line of its own, as under the name on the entry's page (B1046). It
--- was left out, and the card of a person whose description starts elsewhere
--- never said who they are. Whole on a card that shows the whole entry.
local function roleLine(hit, opts)
    local role = roleOf(hit)
    if #role <= ROLE_BESIDE then return nil end
    return opts.card_length == "full" and hit.source ~= "ahead" and role or capped(role, ROLE_BYTES)
end

--- Whether the card shows a line that the reader can have always, with the
--- full entry alone, or never.
local function wanted(when, opts)
    return when == "always" or when == "full" and opts.card_length == "full"
end

-- How much of an entry's connections, or of its other names, a card names, in
-- letters: whole names, as many as two small lines hold
local CONNECTIONS_LETTERS = 140
-- and how much of what ties the two, in bytes
local TIE_BYTES = 80

local function letters(s)
    return select(2, s:gsub("[^\128-\191]", ""))
end

--- The entries a card's entry is connected with, as its page lists them: its
--- own ties first, each with what ties the two, then the entries that name it
--- (by their name alone: that tie is in the other entry's words and would read
--- the wrong way round here).
--- @return table|nil the rows, { name, tie, item, category_key, category_label }
---   each, `shown` = how many of them the card names
local function connectionsFor(hit)
    local data = hit.within and hit.source ~= "ahead" and hit.within.data
    if not data then return nil end
    local XrayParser = require("koassistant.xray.xray_parser")
    local rows, room = {}, CONNECTIONS_LETTERS
    for _idx, r in ipairs(XrayParser.connectionsOf(data, hit.item, hit.category_key)) do
        local tie = type(r.relationship) == "string" and r.relationship ~= "" and capped(r.relationship, TIE_BYTES) or nil
        rows[#rows + 1] = { name = r.name, tie = tie, item = r.item, category_key = r.category_key,
            category_label = XrayParser.categoryLabel(data, r.category_key) }
        room = room - letters(r.name) - (tie and letters(tie) + 3 or 0) - 2
        if room >= 0 or #rows == 1 then rows.shown = #rows end
    end
    return rows.shown and rows or nil
end

--- An entry's other names in a small line: all of them on a card that shows
--- the whole entry, as many as two lines hold on one that shows a sentence.
--- None on an upcoming entry's: another name can say more than its reader knows.
local function namesFor(hit, opts)
    if hit.source == "ahead" or not wanted(opts.other_names or "full", opts) then return nil end
    return require("koassistant.xray.xray_parser").namesLine(hit.item,
        opts.card_length ~= "full" and CONNECTIONS_LETTERS or nil)
end

--- The ahead-entity warning line, or nil. ONE line on every surface (both
--- card styles + the full-detail viewer): leading ⚠ + EARLY placement
--- (2026-08-16 filing 2f, maintainer-marked important) + spoiler-first
--- wording (round 7, maintainer: "capture the spoiler alert better" — the
--- old "(from the checkpoint built to N%)" read as neutral provenance).
--- U+26A0 renders in both card paths (MuPDF HTML and TextBoxWidget — the
--- truncation notices proved it); code-prepended so the msgid stays clean.
local function aheadLine(hit)
    if hit.source == "ahead" and hit.ahead_progress then
        return "\u{26A0} " .. T(_("From the next checkpoint (to %1%), may contain spoilers"),
            math.floor(hit.ahead_progress * 100 + 0.5))
    end
end

--- Carried/predecessor provenance line (S1 D3 + S2, ref #90), no warning
--- glyph — an earlier volume in the reading order is already-read content by
--- the group's own definition. S3 parity (maintainer 2026-09-02): the
--- category slot reads the same on both cards, so THIS line carries the
--- difference in plain words — an entry on this book's carried list (or a
--- carried entry seen in the earlier book) says "Carried from <title>", an
--- entry read straight out of the earlier book's X-Ray says "From <title>'s
--- X-Ray". Q6 (2026-09-01): when the next checkpoint ALSO knows the name,
--- say so in one clause — the reader can then choose to update/install for
--- this book's own take; the carried entry stays the one shown.
local function carriedLine(hit)
    if (hit.source == "carried" or hit.source == "predecessor")
        and type(hit.source_title) == "string" and hit.source_title ~= "" then
        local line
        if hit.source == "carried" or hit.pred_stub then
            line = T(_("Carried from %1"), hit.source_title)
        elseif hit.direction == "later" then
            -- S4: a later volume's entry, reachable only while this book is
            -- not under spoiler protection — name the direction
            line = T(_("From %1's X-Ray (later in the series)"), hit.source_title)
        else
            line = T(_("From %1's X-Ray"), hit.source_title)
        end
        if hit.also_ahead then
            line = line .. " \u{00B7} " .. T(_("Also in the next checkpoint (to %1%)"),
                math.floor(hit.also_ahead * 100 + 0.5))
        end
        return line
    end
end

--- B329 (maintainer 2026-09-27): a hit from a section X-Ray names the
--- section, so it never reads as the book's own X-Ray.
local function sectionLine(hit)
    if hit.source == "section" and type(hit.section_label) == "string" and hit.section_label ~= "" then
        return T(_("From the section X-Ray: %1"), hit.section_label)
    end
end

--- G2 (group hub plan, 2026-09-06): the other group books holding this
--- entry (hit.also_in, the chain walk on a hit) in one clause. Later books
--- are named as such; under protection none ride, not even their existence.
local function alsoLine(hit)
    local list = hit.also_in
    if type(list) ~= "table" or #list == 0 then return nil end
    if #list == 1 then
        local b = list[1]
        return b.direction == "later"
            and T(_("Also in %1's X-Ray (later in the series)"), b.title)
            or T(_("Also in %1's X-Ray"), b.title)
    end
    local names = {}
    for _idx, b in ipairs(list) do
        names[#names + 1] = b.direction == "later"
            and T(_("%1 (later in the series)"), b.title) or b.title
    end
    return T(_("Also in the X-Rays of: %1"), table.concat(names, ", "))
end

-- How many entries the card of a name that several have shows, where there is
-- room for them, and how much it says of each: about two small lines
local SHOWN = 3
local PART_LETTERS = 140

-- Who one of several is, in one short text: the role where that is a whole
-- line, or else the entry's first sentence
local function partText(hit)
    local role = roleOf(hit)
    local s = #role > ROLE_BESIDE and role or whoSentence(hit.item)
    local cut = 0
    for _n = 1, PART_LETTERS do
        cut = select(2, s:find("^[^\128-\191][\128-\191]*", cut + 1)) or #s
    end
    return capped(s, cut)
end

--- The line over them, which says what a tap does.
--- @param by_part boolean|nil a tap on one of them opens that one
local function severalLine(c, by_part)
    return T(by_part and _("\"%1\" can be one of these. Tap the one you mean.")
        or _("\"%1\" can be one of these. Tap to choose."), c.name)
end

-- The other listings of the thing a card shows, when the X-Ray has it in more
-- than one category
local function otherListings(hit)
    if not hit.one_thing then return nil end
    local out = {}
    for i = 2, #hit.choices do out[#out + 1] = hit.choices[i] end
    return out
end

--- B269 STAGED card content, one place for both styles.
--- Ahead (upcoming) hits show the TAPPED handle as the name line (the
--- entry's primary name may itself be the reveal — an alias folded onto the
--- identity) and reveal in stages inside the card: stage "name" = category
--- only (no role — roles are model-written and can spoil), the next-checkpoint
--- warning and a tap hint; stage "sentence" = role + first sentence; the
--- next tap is the full entry (router-owned, behind its confirm). Installed
--- hits start at the sentence stage (opts.card_length "full" = whole
--- description, opt-in). Every ahead hit stages the same way, a nickname
--- included: the sentence names the entry, so for a nickname it says whose
--- it is, and the full entry stays behind its confirm (the rule that skipped
--- the sentence stage for a tapped handle unlike the entry's name, 2026-08-25,
--- was dropped 2026-10-26: one rule the reader can predict, #120). A hit from
--- far ahead (`hit.far`) has no sentence stage, whatever `ahead_card` says:
--- its card is the name, and the next tap the entry's question (B1006).
--- A name several entries have (hit.choices): `parts` = what the card says of
--- each it shows ({ hit, name, kind, beside, line, body }), in short whatever
--- the card is set to, `more` = how many it leaves out, `line` = where they
--- come from when that is one place for all.
--- @param fit table|nil what it leaves out for want of room (`fitted`):
---   `shown` = of several entries no more than so many, `connections` =
---   "names" (without what ties the two) or "none"
--- @return table { name, kind, beside = the role in it, role, names = the line
---   of its other names, line, also_under = the other listings of this thing,
---   body, connections, hint, next_stage = what a tap leads to when the card
---   is the name alone: "sentence" (this card, one step on) or "entry" (the
---   full entry, behind its question), parts, more }
local function cardContent(hit, opts, fit)
    opts, fit = opts or {}, fit or {}
    if hit.choices and not hit.one_thing then
        local parts = {}
        local from = sectionLine(hit.choices[1]) or carriedLine(hit.choices[1])
        for i, h in ipairs(hit.choices) do
            local kind, beside = kindLabel(h)
            parts[i] = { hit = h, name = h.name, kind = kind, beside = beside, body = partText(h),
                line = sectionLine(h) or carriedLine(h) }
            if parts[i].line ~= from then from = nil end
        end
        local more = #parts - math.min(#parts, fit.shown or SHOWN)
        for _n = 1, more do table.remove(parts) end
        for _idx, e in ipairs(parts) do if from then e.line = nil end end
        return { name = hit.query, kind = "", body = "", line = from, parts = parts, more = more }
    end
    if hit.source == "ahead" then
        local name = (type(hit.query) == "string" and hit.query ~= "") and hit.query or hit.name or ""
        local stage = opts.stage or (opts.ahead_card == "entry" and "sentence" or "name")
        if hit.far or stage == "name" then
            return { name = name, kind = kindLabel(hit, true), line = aheadLine(hit), warn = true, body = "",
                hint = hit.far and _("Tap for the full entry") or _("Tap to show a one-line description"),
                next_stage = hit.far and "entry" or "sentence" }
        end
        return { name = name, kind = kindLabel(hit), role = roleLine(hit, opts), line = aheadLine(hit), warn = true,
            body = whoSentence(hit.item), hint = _("Tap for the full entry") }
    end
    -- An entry the reader has met; `line` = where it comes from
    local function known(line)
        local kind, beside = kindLabel(hit)
        local connections = connectionsFor(hit)
        if connections and fit.connections == "names" then connections.bare = true end
        if connections and (fit.connections == "none" or not wanted(opts.connections or "always", opts)) then
            connections.shown = 0
        end
        return { name = hit.name or "", kind = kind, beside = beside, role = roleLine(hit, opts), line = line,
            names = namesFor(hit, opts), also_under = otherListings(hit), body = bodyFor(hit, opts),
            connections = connections, hint = tapHint(opts) }
    end
    if hit.source == "carried" then
        -- Carried stub (S1): known identity from an earlier book — the
        -- provenance line rides the ahead-warning slot, without the glyph.
        -- S3 parity: the same "Name · Category (role)" head as every other
        -- card (stubs store the role since S3); the line says "Carried from"
        return known(carriedLine(hit))
    end
    if hit.source == "predecessor" then
        -- Earlier book's entry (S2): identity + provenance; the tap-through
        -- opens the read-only predecessor view (buttons live there)
        return known(carriedLine(hit))
    end
    local line, also = sectionLine(hit), alsoLine(hit)
    if line and also then
        line = line .. " \u{00B7} " .. also
    else
        line = line or also
    end
    return known(line)
end
XrayCard._cardContent = cardContent  -- test seam

-- A line of a card's own text as HTML, the names in it as links
local function words(text, links)
    return links and links:html(text) or esc(text)
end

--- The small lines between a card's name and its text, in their order: who
--- somebody is (`role`, in the text's own black: it is part of what the card
--- says), its other names, where the entry comes from, and where else the
--- X-Ray lists it, which leads there (grey). An upcoming entry's warning stands before the role: it
--- is what says that the role may tell too much.
--- @param links table|nil linksOf's
--- @return table { { text, html, role = true|nil }, ... }
local function smallLines(c, links)
    local out = {}
    local function add(text, role)
        if text then out[#out + 1] = { text = text, html = role and words(text, links) or esc(text), role = role } end
    end
    if c.warn then add(c.line) end
    add(c.role, true)
    add(c.names)
    if not c.warn then add(c.line) end
    if c.also_under then
        local plain, linked = {}, {}
        for i, o in ipairs(c.also_under) do
            plain[i] = o.category_label
            linked[i] = links and links:link(o.category_label, o.row) or esc(o.category_label)
        end
        out[#out + 1] = { text = T(_("Also under %1"), table.concat(plain, ", ")),
            html = T(esc(_("Also under %1")), table.concat(linked, ", ")) }
    end
    return out
end

--- The names in a text about a hit's entry that lead to other entries of the
--- X-Ray it reaches, or to the names on its carried list
--- (XrayParser.nameFinder's finder).
--- @param connections table|nil connectionsFor's
local function finderFor(hit, text, connections)
    local linked = {}
    for _idx, row in ipairs(connections or {}) do linked[row.item] = true end
    return require("koassistant.xray.xray_parser").nameFinder(hit.within.data, text,
        { own = hit.item, linked = linked, carried = true, shared = true })
end

--- The names on a card that lead to another card, for the two styles' pages:
--- those in the entry's role and text, the connections' and the way back's
--- (which are links whatever the text says). Nil where a tap on a name does
--- nothing, and for an entry that leads nowhere (an upcoming one). On the card
--- of several entries only their own names: each stands for its whole part.
--- @param back table|nil opts.back
local function linksOf(hit, c, back)
    if c.parts then return NameLinks.followed() and NameLinks.new() or nil end
    local leads = hit.within and hit.source ~= "ahead"
    if not (leads or back) or not NameLinks.followed() then return nil end
    return NameLinks.new(leads and finderFor(hit,
        table.concat({ c.beside or c.role or "", c.body }, "\n"), c.connections) or nil)
end
XrayCard._linksOf = linksOf  -- test seam

-- An entry's name as HTML: on the card of several, what a tap on its part is
-- told by
local function nameHtml(c, links)
    return c.hit and links and links:link(c.name, { part = c.hit }) or esc(c.name)
end

-- "and 2 more…" as HTML, for the entries a card of several leaves out
local function moreHtml(c, links)
    if (c.more or 0) == 0 then return nil end
    local text = T(_("and %1 more…"), c.more)
    return links and links:link(text, { choose = true }) or esc(text)
end

-- "Category (Role)" as HTML, the names in the role as links
local function kindHtml(c, links)
    local s, e = nil, nil
    if links and c.beside then s, e = c.kind:find(c.beside, 1, true) end
    if not s then return esc(c.kind) end
    return esc(c.kind:sub(1, s - 1)) .. words(c.beside, links) .. esc(c.kind:sub(e + 1))
end

--- The line under a card's text that names who the entry is connected with.
--- @param c table cardContent's
--- @param html boolean|nil true = HTML, each name a link where `links` are
--- @return string|nil
local function connectionsLine(c, html, links)
    local rows = c.connections
    if not rows or rows.shown == 0 then return nil end
    local function plain(s) return html and esc(s) or s end
    local out = {}
    for i = 1, rows.shown do
        local row = rows[i]
        out[i] = (html and links and links:link(row.name, row) or plain(row.name))
            .. (row.tie and not rows.bare and (" (" .. plain(row.tie) .. ")") or "")
    end
    local list = table.concat(out, ", ")
    if #rows > rows.shown then list = T(plain(_("%1 and %2 more")), list, #rows - rows.shown) end
    return plain(_("Connections:")) .. " " .. list
end

-- The way back to the card before, a small grey line over the card's name (at
-- its foot it would be out of sight on a card that scrolls), which has all of
-- the card over that name to itself; nil without one
local function backHtml(back, links)
    return back and links and links:head("\u{2190} " .. back.hit.name, { back = back }) or nil
end

--- The inside-tap action for a card: advance a staged card in place
--- (close + re-show with the next stage — FootnoteWidget builds its HTML
--- once, and the panel auto-sizes to the grown content, so this reads as
--- an in-place expand) or hand off to the router's full entry.
local function tapAction(hit, opts, content)
    if content.next_stage == "sentence" then
        local next_opts = {}
        for k, v in pairs(opts or {}) do next_opts[k] = v end
        next_opts.stage = content.next_stage
        XrayCard.show(hit, next_opts)
    elseif opts and opts.on_full then
        -- (the entry the card showed, not the question which listing of it)
        opts.on_full(hit.one_thing and hit.choices[1] or hit)
    end
end

--- A name tapped on a card: that entry's card in this one's place (closed by
--- now), or the card before it (`name.back`). On the card of several entries,
--- the one whose part was tapped (`name.part`) in full, or the question which
--- (`name.choose`).
local function followName(hit, opts, name)
    if name.part or name.choose then return opts.on_full(name.part or hit) end
    local next_opts = {}
    for k, v in pairs(opts) do next_opts[k] = v end
    if name.back then
        next_opts.back = name.back.back
        return XrayCard.show(name.back.hit, next_opts)
    end
    next_opts.back = { hit = hit, back = opts.back }
    return XrayCard.show(hit.within.other(name), next_opts)
end

-- What a card's names lead to: the X-Ray its entry is from, parsed, and how
-- another entry of it becomes a hit of its own. That one is asked for by its
-- main name (a full entry is looked up by the words tapped, and those can be
-- a first name alone); a name several have (`sharing`) as it is written, which
-- is what its card and the question after it say
local function within(data, make)
    return { data = data, other = function(r)
        return make(r, r.sharing and r.name or r.stub and r.stub.name
            or require("koassistant.xray.xray_parser").getItemName(r.item, r.category_key))
    end }
end

-- One entry as the cards take it
local function makeHit(r, query, source, ahead_progress)
    return {
        name = require("koassistant.xray.xray_parser").getItemName(r.item, r.category_key),
        item = r.item,
        category_key = r.category_key,
        category_label = r.category_label,
        source = source,
        ahead_progress = ahead_progress,
        query = query,
    }
end

-- One name of an X-Ray's carried list (a row of XrayParser.searchLedger, or
-- nameFinder's) as the cards take it
local function makeCarriedHit(data, r, query, source)
    return {
        name = r.stub.name,
        item = r.stub,
        category_key = r.category_key,
        category_label = require("koassistant.xray.xray_parser").categoryLabel(data, r.category_key),
        source = source,
        source_title = r.source_title,
        query = query,
    }
end

--- The hit of a name several entries of one X-Ray have: that of the first of
--- them, with everybody in `choices`: a hit each, by its main name, the first
--- one's own among them, with the `row` it was made of. `one_thing`: they are
--- one thing's listings in several categories, not several.
--- @param rows table who has it, two at least, in the order they are shown in
--- @param query string the name
--- @param make function(row, asked, short) → hit: `asked` = the name it is
---   asked for by, `short` = no card of its own is drawn of it
--- @return table hit
local function several(rows, query, make)
    local one_thing = require("koassistant.xray.xray_who").oneThing(rows)
    local hit = make(rows[1], query, not one_thing)
    hit.one_thing, hit.choices = one_thing or nil, {}
    for i, r in ipairs(rows) do
        local own_name = r.stub and r.stub.name
            or require("koassistant.xray.xray_parser").getItemName(r.item, r.category_key)
        hit.choices[i] = make(r, own_name, true)
        hit.choices[i].row = r
    end
    return hit
end

--- What a name leads to in one X-Ray: the hit of the entry that has it. Where
--- several do, that of the first of them, the one the page likelier means
--- (XrayWho), with everybody in `choices` (several).
--- @param results table the entries that have the name (XrayParser.searchAll)
--- @param stubs table those on the carried list (XrayParser.searchLedger)
--- @param at table { ui, file = the book the name stands in, data = the X-Ray,
---   parsed, query = the name }
--- @param make function(row, asked, short) → hit (several's)
--- @return table|nil hit
local function whoHas(results, stubs, at, make)
    local rows = {}
    for _idx, r in ipairs(results) do rows[#rows + 1] = r end
    for _idx, s in ipairs(stubs) do rows[#rows + 1] = s end
    if #rows < 2 then return rows[1] and make(rows[1], at.query) or nil end
    return several(require("koassistant.xray.xray_who").sorted(at.ui, at.file, at.data, rows), at.query, make)
end

-- G2 (group hub plan, 2026-09-06): what the other group books say about
-- a hit this book already has — the same chain walk the lookups run on
-- a miss. Under protection nothing about later books rides, not even
-- that one exists.
local function withAlsoIn(hit, file)
    local names = { hit.name }
    for _idx, a in ipairs(type(hit.item) == "table"
            and require("koassistant.xray.xray_parser").otherNames(hit.item) or {}) do
        names[#names + 1] = a
    end
    local ok_also, also = pcall(require("koassistant.artifacts.action_cache").alsoInGroup,
        file, names, hit.category_key)
    if ok_also and type(also) == "table" and #also > 0 then hit.also_in = also end
    return hit
end

-- what an X-Ray was built from (its stamps): what a request that takes an
-- entry's text along is judged by
local function builtFrom(entry)
    local ok, kinds = pcall(function()
        return require("koassistant.request.privacy_gates").stampedList(entry)
    end)
    return ok and type(kinds) == "table" and kinds or { "book_text" }
end

--- The hit of an entry already at hand (a name tapped on another entry's
--- page), or of a name on that X-Ray's carried list: what resolve makes of a
--- name it has to look up first. A name several have (a row with `sharing`,
--- XrayParser.nameFinder's) gives the hit of them all (several), in the row's
--- order: a text of ours says who is likelier meant, not the reader's place.
--- @param r table { item, category_key, category_label }, or a carried one's
---   { stub, stub_idx, category_key, source_title }
--- @param opts table { query = the words tapped, entry = the X-Ray it is in
---   (its stamps), file = its book, when the card may say which other books
---   of the group have the entry, section_label = the section, when that
---   X-Ray is a section's (section_key = where it is kept), data = that
---   X-Ray, parsed: the names on the card lead to its other entries (a
---   carried one needs it) }
--- @return table hit
function XrayCard.hitOf(r, opts)
    if r.sharing then
        return several(r.sharing, opts.query, function(o, asked, short)
            local one = {}
            for k, v in pairs(opts) do one[k] = v end
            one.query = asked
            if short then one.file = nil end
            return XrayCard.hitOf(o, one)
        end)
    end
    local hit
    if r.stub then
        hit = makeCarriedHit(opts.data, r, opts.query, "carried")
        hit.stub_idx = r.stub_idx
    else
        hit = makeHit(r, opts.query, opts.section_label and "section" or "live")
        hit.section_label, hit.section_key = opts.section_label, opts.section_key
        hit.built_from = builtFrom(opts.entry)
    end
    if opts.data then
        hit.within = within(opts.data, function(o, name)
            return XrayCard.hitOf(o, { query = name, entry = opts.entry, file = opts.file,
                section_label = opts.section_label, section_key = opts.section_key, data = opts.data })
        end)
    end
    return opts.file and not r.stub and withAlsoIn(hit, opts.file) or hit
end

--- The hit of an entry another book of the group has: one of its X-Ray, or
--- one on that book's own carried list.
--- @param g table { file, title, data, direction }: a book of
---   ActionCache.groupXrays, or parsedXrayFor's with the direction
--- @param r table a row of XrayParser.searchAll or nameFinder, or one of
---   searchLedger
--- @param query string|nil the words it was found by
--- @return table hit
function XrayCard.memberHit(g, r, query)
    if r.sharing then
        return several(r.sharing, query, function(o, asked) return XrayCard.memberHit(g, o, asked) end)
    end
    local hit
    if r.stub then
        hit = makeCarriedHit(g.data, r, query, "predecessor")
        hit.pred_stub = true
        hit.source_title = r.source_title or g.title
    else
        hit = makeHit(r, query, "predecessor")
        hit.source_title = g.title
    end
    hit.match_field = r.match_field
    hit.pred_file, hit.pred_title, hit.direction = g.file, g.title, g.direction
    hit.within = within(g.data, function(o, name) return XrayCard.memberHit(g, o, name) end)
    return hit
end

--- What the lookup is told to open for the entry a card shows: that one, in
--- the X-Ray it is from, never a search for its name. Two entries of one name
--- are told apart by their number, or by where they stand in their list (an
--- X-Ray from before the numbers has none).
--- @param hit table one of this book's own: live, a section's or carried
--- @return table target
function XrayCard.targetOf(hit)
    if hit.source == "carried" then return { carried = true, name = hit.name, stub_idx = hit.stub_idx } end
    local target = { section = hit.section_key, category_key = hit.category_key, name = hit.name,
        item_id = require("koassistant.xray.xray_entry").idOf(hit.item) }
    for i, item in ipairs(hit.within and hit.within.data[hit.category_key] or {}) do
        if item == hit.item then target.item_idx = i end
    end
    return target
end

--- Resolve an exact entity hit across the live main X-Ray, every section
--- X-Ray, and ONE built checkpoint ahead of the live one (in that order —
--- position truth first, the identification peek last). B269: the peek
--- reads the rung covering the reader's current stretch (the lowest built
--- rung past both live coverage and opts.position), never the newest.
--- @param file string book path
--- @param query string the tapped/selected text
--- @param opts table|nil { include_ahead = false → no peek, position = 0..1,
---   ui = the reader's: what the open book's last pages say about who a name
---   of several entries means }
--- @return table|nil hit { name, item, category_key, category_label,
---   source = "live"|"section"|"carried"|"predecessor"|"ahead",
---   ahead_progress, query; carried hits add source_title + stub_idx;
---   predecessor hits add source_title (the ORIGINAL book for a transitive
---   ledger hit) + pred_file + pred_title (+ pred_stub); section hits add
---   section_label (B329) + section_key; carried and
---   predecessor hits may add also_ahead (Q6 hint, 0..1); live and section
---   hits may add also_in (G2: the other group books holding the entry, as
---   far as the chain reaches — ActionCache.alsoInGroup's rows); a hit whose
---   name other entries of the same X-Ray have too has everybody who does in
---   `choices` (whoHas; B012, B1049). An upcoming hit never says so: who else
---   will be called that is ahead of the reader as well; it has `far` when its
---   checkpoint reaches more than LOOK_AHEAD past opts.position. Every
---   hit has `within`: { data = the X-Ray the names in its text lead into,
---   other(row) → the hit of another entry of it }; an upcoming one's is this
---   book's X-Ray as it is, for its full entry alone (its card leads nowhere) }
function XrayCard.resolve(file, query, opts)
    if not file or type(query) ~= "string" or query == "" then return nil end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local XrayParser = require("koassistant.xray.xray_parser")
    -- the reader's names and the automatic capitals (B533 S3)
    local user_aliases = ActionCache.matchOverlay(file)

    local function findIn(result)
        if type(result) ~= "string" or not XrayParser.isJSON(result) then return {} end
        local data = XrayParser.parse(result)
        if type(data) ~= "table" or data.error then return {} end
        XrayParser.mergeUserAliases(data, user_aliases)
        return XrayParser.searchAll(data, query, { exact = true }) or {}, data
    end
    -- The hit in one X-Ray, or nil
    local function whoIn(data, results, stubs, make)
        return whoHas(results, stubs, { ui = opts and opts.ui, file = file, data = data, query = query }, make)
    end

    local live = ActionCache.getXrayCache(file)
    local live_p = 0
    local live_data
    if live and live.result then
        live_p = live.full_document and 1.0 or tonumber(live.progress_decimal) or 0
        if live.source_mode ~= "ai_knowledge" and XrayParser.isJSON(live.result) then
            local data = XrayParser.parse(live.result)
            if type(data) == "table" and not data.error then
                XrayParser.mergeUserAliases(data, user_aliases)
                live_data = data
            end
        end
    end
    local function ofLive(r, asked, short)
        return XrayCard.hitOf(r, { query = asked, entry = live, file = not short and file or nil, data = live_data })
    end
    if live_data then
        local results = XrayParser.searchAll(live_data, query, { exact = true }) or {}
        if #results > 0 then
            return whoIn(live_data, results, XrayParser.searchLedger(live_data, query, { exact = true }), ofLive)
        end
    end
    for _idx, sec in ipairs(ActionCache.getSectionXrays(file)) do
        if sec.data and sec.data.result then
            local results, data = findIn(sec.data.result)
            if #results > 0 then
                return whoIn(data, results, {}, function(r, asked, short)
                    return XrayCard.hitOf(r, { query = asked, entry = sec.data, file = not short and file or nil,
                        section_label = sec.label, section_key = sec.key, data = data })
                end)
            end
        end
    end
    -- One probe for the ahead rung, shared by the final peek tier and the
    -- Q6 hint on carried/predecessor hits ("Also in the next checkpoint").
    -- Respects the Upcoming Entities toggle and needs a position (B269).
    local function aheadProbe()
        if opts and opts.include_ahead == false then return nil end
        local rung = require("koassistant.xray.xray_auto").pickAheadRung(
            ActionCache.getXrayLadder(file), live_p, opts and opts.position)
        if not rung then return nil end
        local r = findIn(rung.result)[1]
        if not r then return nil end
        return r, rung.full_document and 1.0 or tonumber(rung.progress_decimal) or 0
    end
    -- Carried tier (S1 D1, ref #90): the live artifact's own dormant ledger.
    -- An earlier book's knowledge outranks the ahead peek, and the Upcoming
    -- Entities toggle does not gate it (Q8) — already-read content is
    -- spoiler-safe by construction.
    if live_data then
        local hit = whoIn(live_data, {}, XrayParser.searchLedger(live_data, query, { exact = true }), ofLive)
        if hit then
            local _ar, ap = aheadProbe()
            hit.also_ahead = ap
            return hit
        end
    end
    -- Group tier (S2 D1/D5 + S4, ref #90): every X-Rayed book the group
    -- lets this book read — earlier books nearest first, then (only while
    -- this book is not under spoiler protection) later books; an unordered
    -- knowledge-sharing group reads every member. Each book answers from
    -- its entries AND its own carried list (a transitive hit reports the
    -- ORIGINAL title). Earlier books rank under everything local and above
    -- the peek; later books rank BELOW the peek — this book's own next
    -- checkpoint sits closer to what the reader is reading than another
    -- book's take.
    local group_list = ActionCache.groupXrays(file)
    local function groupHit(g)
        return whoIn(g.data, XrayParser.searchAll(g.data, query, { exact = true }) or {},
            XrayParser.searchLedger(g.data, query, { exact = true }),
            function(r, asked) return XrayCard.memberHit(g, r, asked) end)
    end
    for _idx, g in ipairs(group_list) do
        if g.direction ~= "later" then
            local hit = groupHit(g)
            if hit then
                local _ar, ap = aheadProbe()
                hit.also_ahead = ap
                return hit
            end
        end
    end
    -- The identification peek (P5: stood down when the Upcoming Entities
    -- setting is off; B269: the one rung covering the reader's stretch)
    local r, rp = aheadProbe()
    if r then
        local hit = makeHit(r, query, "ahead", rp)
        -- (a peek has a position: pickAheadRung gives none without)
        hit.far = rp - opts.position > LOOK_AHEAD or nil
        -- (its text is the next checkpoint's: the names in it lead to whom
        -- this book's X-Ray has now)
        hit.within = live_data and within(live_data, function(o, name)
            return XrayCard.hitOf(o, { query = name, entry = live, file = file, data = live_data })
        end) or nil
        return hit
    end
    for _idx, g in ipairs(group_list) do
        if g.direction == "later" then
            local hit = groupHit(g)
            if hit then return hit end
        end
    end
    return nil
end

--- What a card is, for a chat or a run about words selected in it
--- (koassistant/ui/window_chat.lua): an X-Ray entry, whatever window shows it.
--- The card of an entry of this book's own X-Ray (the live one, a section's)
--- hands over the WHOLE entry as the text the selection stands in, with what
--- that X-Ray was built from: the card may show the first sentence alone, and
--- its last line is the plugin's own hint. A carried entry, an earlier book's
--- and an upcoming one hand over no text: another book's data is judged by
--- that book's own values, and an upcoming entry's full text stays behind its
--- confirm. The name is the one the card shows (an upcoming entry's own name
--- may be the reveal), the tapped name for a card of several entries, which
--- hands over the text of each.
--- @return table the window's description
local function windowFor(hit, c)
    local window = { kind = "xray", entry = {
        name = c.name, category = hit.category_label,
        elsewhere = (hit.source == "carried" or hit.source == "predecessor") or nil,
    } }
    local XrayParser = require("koassistant.xray.xray_parser")
    local texts = {}
    for _idx, h in ipairs(c.parts and hit.choices or { hit }) do
        if h.source == "live" or h.source == "section" then
            local ok, made = pcall(XrayParser.entryText, h.item, h.category_key,
                function(text) return (text:gsub("%s+$", "")) end)
            if ok and made.text:find("%S") then
                texts[#texts + 1] = made
                window.kinds = h.built_from or { "book_text" }
            end
        end
    end
    if #texts > 0 then
        window.made = XrayParser.joinTexts(texts)
        window.text = window.made.text
    end
    return window
end
XrayCard._windowFor = windowFor  -- test seam

-- The popup's small grey lines (where an entry comes from, an upcoming
-- entry's warning, a staged card's hint), as the footnote panel's are. On a
-- span inside a plain paragraph: the chat window's direction pass gives a
-- paragraph its direction only where it carries no attribute of its own.
local MUTED = '<span style="font-size:80%; color:#555555">'
-- A role's own line (the panel's is .koa-role)
local ROLE = '<span style="font-size:85%">'

--- The popup card as text: what the Plain Text view shows, the name in bold.
--- Ahead hits: the NAME line leads with the triangle too (device round
--- 2026-08-17: the warning line alone sat below where the eye lands). The
--- staged name-only card says what the tap does (the popup's own way to more is
--- the tap itself), and so does the line over several entries: a tap opens the
--- question here, since a text has no parts to tap.
local function popupText(c)
    local out = {}
    local function entry(e)
        local head = "**" .. e.name .. "**"
        if e.warn then head = "\u{26A0} " .. head end
        if e.kind ~= "" then head = head .. " · " .. e.kind end
        if e.hit then
            out[#out + 1] = head .. (e.line and "\n" .. e.line or "") .. "\n" .. e.body
            return
        end
        out[#out + 1] = head
        -- The small lines ABOVE the description (2f early placement for the
        -- ahead warning; the carried "From <title>" provenance rides the same
        -- slot)
        for _idx, line in ipairs(smallLines(e)) do out[#out + 1] = line.text end
        if e.body ~= "" then out[#out + 1] = e.body end
        out[#out + 1] = connectionsLine(e)
    end
    if c.parts then out[1], out[2] = severalLine(c), c.line end
    for _idx, e in ipairs(c.parts or { c }) do entry(e) end
    if (c.more or 0) > 0 then out[#out + 1] = T(_("and %1 more…"), c.more) end
    if c.next_stage then out[#out + 1] = c.hint end
    return table.concat(out, "\n\n")
end
XrayCard._popupText = popupText  -- test seam

--- The name line's direction, for both styles: that of the entry's text under
--- it. By its own words an Arabic name over an English entry stood on the far
--- side, the bracket of its role torn off (B1017). Said outright where the
--- line holds a right-to-left letter: the popup's direction pass judges a
--- paragraph that says nothing by its words.
local function nameLineAttrs(c, features)
    local Bidi = require("koassistant.ui.bidi")
    local attrs = Bidi.blockAttributes(c.body ~= "" and c.body or c.name,
        { text_align = features and features.text_align })
    if attrs == "" and Bidi.hasRTL(c.name .. c.kind) then return ' dir="ltr"' end
    return attrs
end

--- The same lines as paragraphs, for the Markdown view of the window behind
--- the popup (ChatGPTViewer:answerWidget's `html`). An entry's words are data:
--- read as Markdown, an underscore inside a term set half a line in italics
--- and a line that opens with a number became a list. Every line of the text
--- is a paragraph of its own (HTML reads a line break as a space).
--- @param links table|nil linksOf's: the names that lead on
--- @param back table|nil opts.back: the card before this one
local function popupPage(c, features, links, back)
    local out = {}
    local function small(look, html)
        if html then out[#out + 1] = "<p>" .. look .. html .. "</span></p>" end
    end
    -- A line that stands close to the one beside it: a paragraph with its own
    -- margins (MuPDF draws a paragraph's margin after its first line break),
    -- and so with its own direction, since the direction pass reads the plain
    -- ones alone
    local function close(margins, attrs, html)
        local styled, n = attrs:gsub('style="', 'style="' .. margins .. "; ", 1)
        out[#out + 1] = "<p" .. (n > 0 and styled or attrs .. ' style="' .. margins .. '"') .. ">" .. html .. "</p>"
    end
    small(MUTED, backHtml(back, links))
    if c.parts then
        small(MUTED, esc(severalLine(c, links ~= nil)))
        small(MUTED, c.line and esc(c.line) or nil)
    end
    for _idx, e in ipairs(c.parts or { c }) do
        local attrs = nameLineAttrs(e, features)
        local head = (e.warn and "\u{26A0} " or "") .. "<strong>" .. nameHtml(e, links) .. "</strong>"
            .. (e.kind ~= "" and (" · " .. kindHtml(e, links)) or "")
        if e.hit then
            local Bidi = require("koassistant.ui.bidi")
            local lines = { main = Bidi.mainDirection(e.body), text_align = features and features.text_align }
            close("margin-bottom:0", attrs, head)
            if e.line then close("margin:0", Bidi.blockAttributes(e.line, lines), MUTED .. esc(e.line) .. "</span>") end
            close("margin-top:0", Bidi.blockAttributes(e.body, lines), ROLE .. esc(e.body) .. "</span>")
        else
            out[#out + 1] = "<p" .. attrs .. ">" .. head .. "</p>"
            for _idx2, line in ipairs(smallLines(e, links)) do small(line.role and ROLE or MUTED, line.html) end
            out[#out + 1] = XrayPage.paragraphs(e.body, nil, links)
            small(ROLE, connectionsLine(e, true, links))
        end
    end
    small(MUTED, moreHtml(c, links))
    small(MUTED, c.next_stage and esc(c.hint) or nil)
    return table.concat(out)
end
XrayCard._popupPage = popupPage  -- test seam

--- A card as its room takes it, for both styles. What does not fit stands on a
--- second page nobody looks for, so a card that is too tall leaves out: of
--- several entries the last, which goes among those it counts; of one entry's
--- connections what ties the two, and then all of them (its page has them).
--- One whose own text is longer than the room scrolls, and loses nothing; so
--- does one that is set to show the whole entry.
--- @param opts table show's
--- @param build function(fit) → { c = its content (cardContent's, with `fit`),
---   over = whether it is too tall, free = function() }: the card laid out and
---   not shown; nil when that failed
--- @return table|nil the one to show
local function fitted(opts, build)
    local card = build()
    while card and card.over and card.c.parts and #card.c.parts > 1 do
        card.free()
        card = build({ shown = #card.c.parts - 1 })
    end
    local ties = card and card.over and card.c.connections
    if not ties or ties.shown == 0 or opts.card_length == "full" then return card end
    local none = build({ connections = "none" })
    if not none or none.over then
        if none then none.free() end
        return card
    end
    card.free()
    local names = build({ connections = "names" })
    if names and not names.over then
        none.free()
        return names
    end
    if names then names.free() end
    return none
end

-- The menu behind the popup's corner sign (MinimalPopup:openMenu, which adds
-- the popup's font size and the door to the X-Ray's settings): how much of an
-- entry the card shows, for this book or for all, with the picker its other
-- doors open. No row where the card is the same either way: several entries,
-- each in short, and the name alone of one that is far ahead.
local function cardMenu(hit, opts, c)
    return { title = c.name, settings = function(again)
        if c.parts or hit.far or not opts.plugin then return {} end
        local BookSettings = require("koassistant.books.book_settings")
        local ahead = hit.source == "ahead"
        return { { {
            text = (ahead and T(_("Upcoming Entity Cards: %1"), BookSettings.xrayAheadCardLabel(opts.ahead_card))
                or T(_("Card Shows: %1"), BookSettings.xrayCardLengthLabel(opts.card_length))) .. " ▾",
            callback = function()
                BookSettings.showXrayMarkingPicker({ plugin = opts.plugin, ui = opts.ui,
                    document_path = opts.document_path, kind = ahead and "ahead_card" or "card_length",
                    on_pick = again })
            end,
        } } }
    end }
end

--- Floating-popup style: the plugin's MinimalPopup, anchored at the tapped
--- word when opts carries its rectangles (centered fallback). Tap
--- inside = full entry (the popup's native expand idiom); outside = dismiss.
--- The card is shown the way the popup shows an answer or a kept note: a chat
--- window built for it and never shown draws the text as the reader's windows
--- do (the Markdown view or Plain Text, their font and size, each block's
--- direction, each script's face), and a word or a passage held in it is that
--- window's (a word is looked up, a passage gets the selection menu), told
--- what the card is as the footnote panel's card tells it (windowFor).
local function popupCard(hit, opts, fit)
    local MinimalPopup = require("koassistant.ui.minimal_popup")
    local c = cardContent(hit, opts, fit)
    local text = popupText(c)
    local links = linksOf(hit, c, opts.back)
    -- The card's bold name is the card's own Markdown, whatever the reader's
    -- Plain Text view does with an answer's
    local features = {}
    for k, v in pairs(opts.features or {}) do features[k] = v end
    features.strip_markdown_in_text_mode = nil
    local fields = { describe_window = function() return windowFor(hit, c) end }
    -- (the Plain Text view: a card of right-to-left text is laid out so)
    if require("koassistant.ui.chatgptviewer").hasDominantRTL(text) then
        fields.para_direction_rtl, fields.auto_para_direction = true, false
    end
    local viewer, release = MinimalPopup.windowBehind({
        text = text,
        features = features,
        -- the card's own book: a word looked up in a chat about another book
        -- than the open one gets that book's card
        document_path = opts.document_path or (opts.ui and opts.ui.document and opts.ui.document.file),
        plugin = opts.plugin,
        ui = opts.ui,
        fields = fields,
    })
    local shown, popup
    shown, popup = MinimalPopup.showForResponse({
        text = text,
        html = popupPage(c, features, links, opts.back),
        dress = links and function(box)
            links:dress(box, function(name)
                UIManager:close(popup)
                release()
                followName(hit, opts, name)
            end, { close = true, parts = c.parts ~= nil })
        end or nil,
        viewer = viewer,
        selection_data = opts.sboxes and { sboxes = opts.sboxes, page = opts.page } or nil,
        word_boxes = opts.word_boxes,
        ui = opts.ui,
        on_expand = function()
            release()
            tapAction(hit, opts, c)
        end,
        on_close = release,
        -- (closed by other code)
        on_gone = release,
        unshown = true,
        kind = "xray",
        -- (always the box: the panel at the screen's foot is the other style)
        own_shape = true,
        menu = function() return cardMenu(hit, opts, c) end,
        -- the card once more after a change in its menu: its name looked up
        -- again where that is what opened it (the book's X-Ray may show
        -- another version by then), else this entry's
        again = function()
            release()
            if opts.again and not (opts.back or opts.stage) then return opts.again() end
            return XrayCard.open(hit, opts)
        end,
    })
    if not shown then return release() end
    return { c = c, over = popup:hasOverflow(), widget = popup, free = function()
        popup:release()
        release()
    end }
end

local function showPopupCard(hit, opts)
    local card = fitted(opts, function(fit) return popupCard(hit, opts, fit) end)
    if not card then return false end
    UIManager:show(card.widget)
    return true, card.widget
end

--- KOReader's FootnoteWidget builds its page without a resource folder, and
--- MuPDF since 1.28 loads a font that a page's own style sheet names from
--- that folder alone (B694): the panel showed Arabic, Hebrew and Devanagari
--- names in MuPDF's fallback face whatever the reader's Arabic font was. For
--- the time the panel is constructed (one synchronous call, nothing else is
--- built in between), the page widget it creates is handed the folder.
--- @return boolean ok, any what `build` returned (or its error)
local function withFontFolder(dir, build)
    local ok_req, ScrollHtmlWidget = false, nil
    if dir then ok_req, ScrollHtmlWidget = pcall(require, "ui/widget/scrollhtmlwidget") end
    if not ok_req or type(ScrollHtmlWidget) ~= "table" or type(ScrollHtmlWidget.new) ~= "function" then
        return pcall(build)
    end
    local own, inherited = rawget(ScrollHtmlWidget, "new"), ScrollHtmlWidget.new
    ScrollHtmlWidget.new = function(class, o)
        if type(o) == "table" and o.html_resource_directory == nil then
            o.html_resource_directory = dir
        end
        return inherited(class, o)
    end
    local ok, result = pcall(build)
    ScrollHtmlWidget.new = own   -- nil when the class had none of its own: the inherited one again
    return ok, result
end
XrayCard._withFontFolder = withFontFolder  -- test seam

--- The panel's page and its style sheet: the card's lines, every run of a
--- script the panel's font lacks in its own face (the faces every KOAssistant
--- window uses, script_fonts.lua), and the folder MuPDF reads those faces
--- from. Pure but for the font files it looks up.
--- Aligned as the reader's other windows are (the gear's Alignment row; as
--- shipped every line begins on its own script's side): KOReader justifies
--- its footnote popup unless its switch for the book's own footnotes is off
--- (B1017). The panel appends our rules after its own, so the last one counts.
--- @param links table|nil linksOf's: the names that lead on
--- @param back table|nil opts.back: the card before this one
--- @return string html, string css, string|nil font_dir
local function footnotePage(c, features, links, back)
    local Bidi = require("koassistant.ui.bidi")
    local text_align = features and features.text_align
    local html, lines = "", nil
    local function block(class, text, inner)
        html = html .. '<div class="' .. class .. '"' .. Bidi.blockAttributes(text, lines) .. ">" .. (inner or esc(text)) .. "</div>"
    end
    local function entry(e)
        lines = { main = Bidi.mainDirection(e.body), text_align = text_align }
        -- Ahead hits: the NAME line leads with the triangle too (device round
        -- 2026-08-17); the warning line below stays
        html = html .. "<div" .. (e.hit and ' class="koa-part"' or "") .. nameLineAttrs(e, features) .. ">"
            .. (e.warn and "\u{26A0} " or "") .. "<b>" .. nameHtml(e, links) .. "</b>"
            .. (e.kind ~= "" and (" · " .. kindHtml(e, links)) or "") .. "</div>"
        if e.hit then
            if e.line then block("koa-over", e.line) end
            return block("koa-who", e.body)
        end
        for _idx, line in ipairs(smallLines(e, links)) do
            block(line.role and "koa-role" or "koa-meta", line.text, line.html)
        end
        -- One block per paragraph of the body (a full entry has several: the
        -- description, the significance, the other names). As one block with line
        -- breaks MuPDF moved the block's last lines to the panel's next page
        -- together, and left the room under the first lines blank.
        for para in (e.body .. "\n\n"):gmatch("(.-)\n\n+") do
            if para:find("%S") then
                local inner = {}
                for line in (para .. "\n"):gmatch("(.-)\n") do inner[#inner + 1] = words(line, links) end
                block("koa-line", para, table.concat(inner, "<br/>"))
            end
        end
        local ties = connectionsLine(e)
        if ties then block("koa-role", ties, connectionsLine(e, true, links)) end
    end
    if c.parts then
        local line = severalLine(c, links ~= nil)
        -- (reached from a name on another card: the way back first, as there)
        local way_back = backHtml(back, links)
        if way_back then block("koa-back", line, way_back) end
        block("koa-over", line)
        if c.line then block("koa-over", c.line) end
        for _idx, e in ipairs(c.parts) do entry(e) end
        lines = nil
        if c.more > 0 then block("koa-meta", line, moreHtml(c, links)) end
    else
        -- (the hint's text gives the line its direction: the interface's)
        local way_back = backHtml(back, links)
        if way_back then block("koa-back", c.hint, way_back) end
        entry(c)
        -- Affordance: stock footnote panels do nothing on an inside tap, ours
        -- advances the card / opens the full entry — say so, muted
        block("koa-meta", c.hint)
    end
    html = Bidi.holdBrackets(html)
    local css = Bidi.pageRule(text_align)
        .. " .koa-line { margin-top: 0.4em; } .koa-role { margin-top: 0.3em; font-size: 85%; }"
        .. " .koa-meta { margin-top: 0.5em; font-size: 80%; color: #555555; }"
        .. " .koa-back { margin-bottom: 0.4em; font-size: 80%; }"
        .. " .koa-over { font-size: 80%; color: #555555; } .koa-part { margin-top: 0.5em; } .koa-who { font-size: 85%; }"
    local font_dir
    local ok_sf, ScriptFonts = pcall(require, "koassistant.ui.script_fonts")
    if ok_sf and type(ScriptFonts) == "table" then
        local ok_mark, marked = pcall(ScriptFonts.markRuns, html)
        if ok_mark and type(marked) == "string" and marked ~= html then
            local ok_css, rules, dir = pcall(ScriptFonts.css, features or {}, marked)
            if ok_css and type(rules) == "string" and rules ~= "" then
                html, css, font_dir = marked, css .. rules, dir
            end
        end
    end
    return html, css, font_dir
end
XrayCard._footnotePage = footnotePage  -- test seam

--- Footnote-panel style: KOReader's FootnoteWidget (the bottom panel from
--- footnote popups), sized/margined like the book. Tap the panel, swipe
--- west, or Press = full entry; tap outside / swipe south / Back = dismiss.
local function footnoteCard(FootnoteWidget, hit, opts, fit)
    local c = cardContent(hit, opts, fit)
    local links = linksOf(hit, c, opts.back)
    local html, css, font_dir = footnotePage(c, opts.features, links, opts.back)

    local ui = opts.ui
    local doc = ui and ui.document
    local params = {
        html = html,
        css = css,
        dialog = ui and ui.dialog,
        follow_callback = nil, -- set below (needs the popup upvalue)
        -- what this panel shows, for the selection menu's chat and runs
        -- (main.lua's wrapper of the footnote popup hands it on, B824)
        _koassistant_window = windowFor(hit, c),
    }
    -- The doc_* fields tune the panel to the book (ReaderLink does the same).
    -- Rolling (crengine) docs only: a PDF's configurable.font_size is a
    -- reflow SCALE FACTOR (~1.0), not a point size — paging docs keep the
    -- widget's own defaults instead
    if ui and ui.rolling and doc then
        if ui.font and ui.font.font_face then
            params.doc_font_name = ui.font.font_face
        end
        if doc.configurable and tonumber(doc.configurable.font_size) then
            local Screen = require("device").screen
            params.doc_font_size = Screen:scaleBySize(doc.configurable.font_size)
        end
        if doc.getPageMargins then
            local ok_m, margins = pcall(doc.getPageMargins, doc)
            if ok_m and type(margins) == "table" then
                params.doc_margins = margins
            end
        end
    end
    -- KOReader's switch for the book's font in these panels asks for one by its name and fails without. A
    -- PDF has none to name, nor has a closed book: there it is the one new books begin with (B1140)
    if not params.doc_font_name and G_reader_settings:isTrue("footnote_popup_use_book_font") then
        params.doc_font_name = G_reader_settings:readSetting("cre_font") or require("document/credocument").default_font
    end
    local popup
    params.follow_callback = function() -- swipe west / Press key
        if popup then UIManager:close(popup) end
        tapAction(hit, opts, c)
    end
    local ok_new
    ok_new, popup = withFontFolder(font_dir, function() return FootnoteWidget:new(params) end)
    if not ok_new or type(popup) ~= "table" then
        logger.warn("KOAssistant: footnote card construction failed, falling back to popup style", popup)
        return nil
    end
    local page = popup.htmlwidget and popup.htmlwidget.htmlbox_widget
    -- What a scroll and a selection in the card have drawn again is the card.
    -- KOReader has the reader's window drawn, and the card with it as what
    -- stands over that: over a full window of ours (an entry's page) nothing
    -- was, and a card with no reader under it (a closed book's) had no window
    -- to name at all
    if page then popup.htmlwidget.dialog, page.dialog = popup, popup end
    -- A tap inside is the card's, never ScrollHtmlWidget's tap-to-scroll zones
    -- (a card longer than the panel is scrolled by a swipe)
    if popup.htmlwidget and popup.htmlwidget.setTapScrollEnabled then
        popup.htmlwidget:setTapScrollEnabled(false)
    end
    if links and links:any() and page then
        links:dress(page, function(name)
            UIManager:close(popup)
            followName(hit, opts, name)
        end, { close = true, parts = c.parts ~= nil })
    end
    popup.onTapClose = function(fw, _arg, ges)
        if ges.pos:notIntersectWith(fw.container.dimen) then
            UIManager:close(fw)
            return true
        end
        if page and page.tapBesideText and page:tapBesideText(ges.pos) then return true end
        UIManager:close(fw)
        tapAction(hit, opts, c)
        return true
    end
    return { c = c, over = page ~= nil and (page.page_count or 1) > 1, widget = popup,
        free = function() popup:free() end }
end

--- The panel, or the floating popup where it cannot be built (an older
--- KOReader).
local function showFootnoteCard(hit, opts)
    local ok, FootnoteWidget = pcall(require, "ui/widget/footnotewidget")
    local card = ok and FootnoteWidget
        and fitted(opts, function(fit) return footnoteCard(FootnoteWidget, hit, opts, fit) end)
    if not card then return showPopupCard(hit, opts) end
    UIManager:show(card.widget)
end

--- Show the card. opts = { style ("footnote"|"popup"), ui, sboxes (KOReader's
--- rectangles of the selected name; in a PDF they are of its `page`),
--- word_boxes (the name's place on the screen, in the book or in a window of
--- ours: the popup style stands beside it), features
--- (the reader's settings: the Arabic font of the footnote panel, the view of
--- the popup's text), plugin and document_path (the popup style: the plugin
--- and the card's own book, for a word or a passage held in the card),
--- on_full(hit), card_length ("sentence"|"full"), connections and other_names
--- ("always"|"full" = with the full entry alone|"never": whether those lines
--- stand on it), ahead_card ("entry"|"name"),
--- stage (internal: the staged card's current stage), back (internal: { hit,
--- back } = the card whose name led to this one) } — on_full opens the full
--- entry (router-owned), of whichever entry's card the reader has come to.
--- again() (optional) opens the card from the tapped name once more.
--- @return boolean|nil, table|nil the popup style: whether it is shown, and it
function XrayCard.show(hit, opts)
    opts = opts or {}
    if opts.style == "popup" then
        return showPopupCard(hit, opts)
    end
    return showFootnoteCard(hit, opts)
end

--- What a tap on a name opens, as the reader set it for this book or for all
--- (Exact hits open): the card in its style, or at once what a tap on the card
--- opens (`on_full`).
--- @param hit table
--- @param opts table show's; the reader's settings are filled in here (style,
---   features, card_length, connections, other_names, ahead_card), from
---   `plugin` or else `features`, and from the book the name was tapped in
---   (`document_path`)
function XrayCard.open(hit, opts)
    local file, plugin = opts.document_path, opts.plugin
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or opts.features or {}
    local marking = require("koassistant.books.book_settings").resolveXrayMarking(
        file and require("koassistant.storage.doc_settings").resolve(file, opts.ui) or nil, features)
    if marking.card == "full" then return opts.on_full(hit) end
    opts.style, opts.features = marking.card, features
    opts.card_length, opts.ahead_card = marking.card_length, marking.ahead_card
    opts.connections, opts.other_names = marking.card_connections, marking.card_names
    return XrayCard.show(hit, opts)
end

--- The full entry the browser cannot hold: an upcoming one (it is in the next
--- checkpoint, past the reader's place), or one of another book's X-Ray. The
--- same page as an entry's own (XrayPage), with where it comes from under its
--- name. The names in it lead to entries of that other book, an upcoming
--- entry's to those this book's X-Ray has.
--- @param hit table
--- @param opts table { ui, plugin, configuration, document_path = the book the
---   reader looked from, buttons = its rows, or nil; on_open =
---   function(window); on_full = function(hit): the full entry of a name
---   tapped in the text (without it no name is a link) }
--- @return table the window
function XrayCard.showFullDetail(hit, opts)
    local ok, _text, pieces = pcall(require("koassistant.xray.xray_parser").itemDetail, hit.item, hit.category_key)
    if not ok or #pieces == 0 then
        local text = itemText(hit.item)
        pieces = { { kind = "name", text = hit.name or "" },
            { kind = "text", text = text ~= "" and text or _("(no description)") } }
    end
    local blocks, books = XrayPage.splitBooks(pieces, nil, _("In other books:"))
    -- (an upcoming entry's warning, or the book it comes from: the cards'
    -- own lines)
    local ahead = aheadLine(hit)
    local where = ahead or carriedLine(hit)
    if where then
        table.insert(blocks, blocks[1].kind == "name" and 2 or 1, { kind = "quiet", text = where })
    end
    for _idx, block in ipairs(books) do blocks[#blocks + 1] = block end
    local window
    local buttons = {}
    for _idx, row in ipairs(opts.buttons or {}) do buttons[#buttons + 1] = row end
    buttons[#buttons + 1] = {
        { text = "⇱", id = "top", callback = function() window:scrollToEdge(false) end },
        { text = "⇲", id = "bottom", callback = function() window:scrollToEdge(true) end },
        { text = _("Close"), id = "close", callback = function() window:onClose() end },
    }
    return XrayPage.show{
        title = (ahead and "\u{26A0} " or "") .. (hit.category_label or hit.name or ""),
        blocks = blocks,
        buttons = buttons,
        file = opts.document_path, ui = opts.ui, plugin = opts.plugin, configuration = opts.configuration,
        names = hit.within and opts.on_full and function(text)
            return finderFor(hit, text, connectionsFor(hit))
        end or nil,
        on_name = function(name, box)
            XrayCard.open(hit.within.other(name), { word_boxes = { box }, on_full = opts.on_full,
                ui = opts.ui, plugin = opts.plugin, document_path = opts.document_path })
        end,
        -- (no text of it goes with a chat about words selected here, as from
        -- its card)
        describe = function() return windowFor(hit, { name = hit.name }) end,
        on_open = function(shown)
            window = shown
            if opts.on_open then opts.on_open(shown) end
        end,
    }
end

return XrayCard
