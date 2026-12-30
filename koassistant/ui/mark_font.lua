--[[
The two fonts KOAssistant lends KOReader while it runs: the emojis of our menus, buttons
and panels (`lendEmoji`), and the crossed-out marks beside an action's name (B920). The
one place that makes KOReader able to draw them.

KOReader ships no emoji font. Ours is lent, never installed: no file goes into a font
folder, no setting of KOReader's is written, nothing waits for a restart, and there is no
device where our emojis cannot be shown. A reader who checked an emoji font of their own
in KOReader keeps that one.

A mark after an action's name says what a tap will use; the same mark crossed
out says the action needs it and cannot have it here (ActionService decides
which, getActionDisplayText). No emoji has a crossed-out form and KOReader's
text widgets draw one glyph over another only when a single font holds both,
so each crossed mark is a glyph of a small font of our own
(fonts/KOAssistantMarks-Regular.ttf, built by scripts/build_marks_font.py from
the emoji font the plugin ships), at a private code point.

KOReader looks a glyph up in the text's font and then in Font.fallbacks, a
plain list its text widgets read as they need it. A widget on the screen remembers its
glyphs by the font's NUMBER in that list, and a face remembers the fallbacks it has met
by number too, the list's end included (`false`). So `lend`:

  * takes that end back, or a face that has looked through the whole list would never
    see what came in after it;
  * where a font comes in between (`lendEmoji`), leaves every face that has looked past
    that place the numbers it has, gives it ours as the next one, and has KOReader make
    a new face for whatever is drawn from then on. Otherwise a text on the screen would
    read its glyphs from the wrong font.

KOReader's text engine takes a main font and 15 more (MAX_FONT_NUM in its
xtext.cpp). With more than that before ours the crossed marks stay away
(`crossed` answers nil) and the label is what it was without them: never an
empty box.
]]

local MarkFont = {}

MarkFont.FILE = "fonts/KOAssistantMarks-Regular.ttf"   -- under the plugin's root
MarkFont.EMOJI = "fonts/NotoEmoji-Regular.ttf"
MarkFont.MAX_FALLBACKS = 15

--- The crossed copy of each mark, by the mark's name in ActionService.MARKS
--- (scripts/build_marks_font.py holds the same table and draws them).
MarkFont.CROSSED = {
    book_text = "\u{10E001}",
    book_search = "\u{10E002}",
    highlights = "\u{10E003}",
    notes = "\u{10E004}",
    notebook = "\u{10E005}",
    library = "\u{10E006}",
    habits = "\u{10E007}",
    web = "\u{10E008}",
    quick = "\u{10E009}",
}

-- Seams the tests replace: KOReader's font module, and the name it opens our
-- font file by
function MarkFont._fontModule()
    local ok, Font = pcall(require, "ui/font")
    return ok and type(Font) == "table" and Font or nil
end

-- More steps up than any folder is deep (above the top folder is the top folder)
local TO_THE_TOP = ("../"):rep(40)

--- A font file of the plugin's (the marks', or `file` under the plugin's root)
--- under the name KOReader opens it by; nil when it is not there.
--- KOReader puts its own fonts folder before a name it is given, and its
--- releases do so before a full path too (up to 2026.07 at least; nightlies of
--- November 2026 take a path as it is): a plain path drew the marks on a nightly
--- and nowhere else. So the name leads out of that folder, up to the top and
--- down to the file, which every version opens.
function MarkFont._path(file)
    local ok, Paths = pcall(require, "koassistant.core.paths")
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok or not ok_lfs or type(Paths.ROOT) ~= "string" then return nil end
    local path = Paths.ROOT .. (file or MarkFont.FILE)
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    if path:sub(1, 1) ~= "/" then
        local here = lfs.currentdir()
        if type(here) ~= "string" then return nil end
        path = here .. "/" .. path
    end
    return TO_THE_TOP .. path:sub(2)
end

--- How many fonts a bold text can go through before one put at the list's end:
--- each fallback, and its bold file where it has one (KOReader tries that
--- first). Pure.
function MarkFont.fontsBefore(Font)
    local n = 0
    for _idx, name in ipairs(Font.fallbacks) do
        n = n + 1
        if type(Font.hasBoldVariant) == "function" and Font:hasBoldVariant(name) then n = n + 1 end
    end
    return n
end

-- Where a font stands in KOReader's list; nil when it is not in it
local function placeOf(Font, name)
    for i, listed in ipairs(Font.fallbacks) do
        if listed == name then return i end
    end
    return nil
end

-- Put a font of ours into the list at `place`. False where KOReader cannot open it.
local function lend(Font, path, place)
    local ok, face = pcall(Font.getFace, Font, path, 20)
    if not ok or not face then return false end
    local in_use = {}
    for hash, known in pairs(type(Font.faces) == "table" and Font.faces or {}) do
        if type(known) == "table" and type(known.fallbacks) == "table" then in_use[hash] = known end
    end
    local between = place <= #Font.fallbacks
    for hash, known in pairs(in_use) do
        local met = known.fallbacks
        if met[#met] == false then met[#met] = nil end
        local last = between and met[#met]
        local at = last and placeOf(Font, Font:getRegularVariantName(last.realname))
        if at and at >= place then
            local ours = Font:getFace(path, known.orig_size)
            ours.getFallbackFont(0)   -- (what KOReader needs of a face to draw it bold)
            met[#met + 1] = ours
            Font.faces[hash] = nil
        end
    end
    table.insert(Font.fallbacks, place, path)
    return true
end

local marks    -- whether KOReader draws the crossed marks (nil = not asked for yet in this run of KOReader)
local emojis   -- how the emoji font was lent in this run: "icons", "end" (lendEmoji)

--- Put the marks' font at the end of KOReader's fallback fonts, once.
--- @return boolean whether KOReader can draw the crossed marks
function MarkFont.ensure()
    if marks ~= nil then return marks end
    marks = false
    local Font = MarkFont._fontModule()
    local path = Font and type(Font.fallbacks) == "table" and MarkFont._path()
    if not path then return false end
    if placeOf(Font, path) then
        marks = true
    elseif MarkFont.fontsBefore(Font) + 1 > MarkFont.MAX_FALLBACKS then
        require("koassistant.core.logger").dbg("KOAssistant: no room for the crossed marks' font after",
            #Font.fallbacks, "fallback fonts")
    else
        marks = lend(Font, path, #Font.fallbacks + 1)
    end
    return marks
end

-- Whether KOReader has an emoji font by itself: one the reader checked under Additional UI
-- fallback fonts, or one that KOAssistant installed before v0.27. One whose file is gone
-- is none.
local function hasEmojis(Font, ours)
    for _idx, name in ipairs(Font.fallbacks) do
        if name ~= ours and name:match("[^/]*$"):find("Emoji", 1, true) then
            local ok, face = pcall(Font.getFace, Font, name, 20)
            if ok and face then return true end
        end
    end
    return false
end

--- Lend KOReader the emoji font (main.lua: at the start and after every change of a
--- setting). With our icons on it stands where KOReader puts a reader's own additional
--- fonts, before its symbol fonts, so that all icons come from this one font. With them off
--- it stands at the end: KOReader's own symbols stay as they are, and an emoji in an
--- answer or in a chat's name can be read all the same.
--- @param icons boolean whether any of our icons are on
function MarkFont.lendEmoji(icons)
    if emojis == "icons" or emojis and not icons then return end
    local Font = MarkFont._fontModule()
    local path = Font and type(Font.fallbacks) == "table" and MarkFont._path(MarkFont.EMOJI)
    if not path then return end
    local first = Font.additional_fallback_insert_indice or 3
    local at = placeOf(Font, path)
    if at and at <= first or hasEmojis(Font, path) then
        emojis = "icons"
    elseif icons then
        if lend(Font, path, math.min(first, #Font.fallbacks + 1)) then emojis = "icons" end
    elseif at or lend(Font, path, #Font.fallbacks + 1) then
        emojis = "end"
    end
end

--- A mark crossed out.
--- @param name string the mark's name in ActionService.MARKS
--- @return string|nil nil where it cannot be drawn: the caller shows no mark
function MarkFont.crossed(name)
    local glyph = MarkFont.CROSSED[name]
    if glyph and MarkFont.ensure() then return glyph end
    return nil
end

--- For the tests: as after a restart.
function MarkFont.reset()
    marks, emojis = nil, nil
end

return MarkFont
