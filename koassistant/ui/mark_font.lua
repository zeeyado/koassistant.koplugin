--[[
The crossed-out marks beside an action's name (B920): the glyphs, and the one
place that makes KOReader able to draw them.

A mark after an action's name says what a tap will use; the same mark crossed
out says the action needs it and cannot have it here (ActionService decides
which, getActionDisplayText). No emoji has a crossed-out form and KOReader's
text widgets draw one glyph over another only when a single font holds both,
so each crossed mark is a glyph of a small font of our own
(fonts/KOAssistantMarks-Regular.ttf, built by scripts/build_marks_font.py from
the emoji font the plugin ships), at a private code point.

KOReader looks a glyph up in the text's font and then in Font.fallbacks, a
plain list its text widgets read as they need it. `ensure` puts our font at the
END of that list, in memory, the first time a crossed mark is wanted:

  * at the end, never in between: a widget on the screen remembers its glyphs
    by the font's NUMBER in that list, and a face remembers the fallbacks it
    has met by number too. An entry put in between would have texts already
    drawn read their glyphs from the wrong font;
  * a face that has once looked through the whole list remembers that nothing
    follows (`false`): that answer is taken back, or it would never see ours;
  * nothing of KOReader's is written: no file in its folders, no setting. With
    the marks off nothing is registered, and a restart starts afresh.

KOReader's text engine takes a main font and 15 more (MAX_FONT_NUM in its
xtext.cpp). With more than that before ours the crossed marks stay away
(`crossed` answers nil) and the label is what it was without them: never an
empty box.
]]

local MarkFont = {}

MarkFont.FILE = "fonts/KOAssistantMarks-Regular.ttf"   -- under the plugin's root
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

local ready   -- nil = not tried yet in this run of KOReader

--- Put the marks' font at the end of KOReader's fallback fonts, once.
--- @return boolean whether KOReader can draw the crossed marks
function MarkFont.ensure()
    if ready ~= nil then return ready end
    ready = false
    local Font = MarkFont._fontModule()
    if not Font or type(Font.fallbacks) ~= "table" then return ready end
    local path = MarkFont._path()
    if not path then return ready end
    for _idx, name in ipairs(Font.fallbacks) do
        if name == path then ready = true end
    end
    if ready then return ready end
    if MarkFont.fontsBefore(Font) + 1 > MarkFont.MAX_FALLBACKS then
        require("koassistant.core.logger").dbg("KOAssistant: no room for the crossed marks' font after",
            #Font.fallbacks, "fallback fonts")
        return ready
    end
    -- (a font KOReader cannot open is no use at the end of its list)
    local ok, face = pcall(Font.getFace, Font, path, 20)
    if not ok or not face then return ready end
    Font.fallbacks[#Font.fallbacks + 1] = path
    for _hash, known in pairs(type(Font.faces) == "table" and Font.faces or {}) do
        local met = type(known) == "table" and known.fallbacks or nil
        if type(met) == "table" and met[#met] == false then met[#met] = nil end
    end
    ready = true
    return ready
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
    ready = nil
end

return MarkFont
