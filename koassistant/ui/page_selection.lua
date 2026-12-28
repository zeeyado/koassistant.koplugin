--[[--
Selecting by hand on a page of a PDF or a DjVu keeps to the text: what is printed beside it, in the
margins, is not taken along.

KOReader has a page as its printed lines, in the order of the file. A finger means the word whose
middle is nearest to it, and a selection is all that stands between two words in that order. A
journal's address up the side of the page is a line among the others there, mostly the last one: a
finger that rests a little beside the end of a line means a word of that address, and the selection
runs to the end of the page. And whatever goes past such a line, or past the numbers of the lines in a
copy for review, has it in its text and among its marks.

So KOReader is handed the lines of the text alone. Which they are says page_heads.lua, one rule for this
and for what a request takes (FixedPage.notOfText). A finger on a line in the margin still selects
there. A highlight that runs over a page's end (KOReader's Select) goes without the rows under the one
text and over the next as well, and has a space between the two.

Wrapped once, on KOReader's own classes:

- `KoptInterface:getTextBoxes`, a page's words for all that has to do with selecting: the long press
  and the drag, the marks of a saved highlight each time it is drawn, which of two places comes first,
  the arrows that move an end, the words around a word. KOReader's search takes them elsewhere, and
  finds what stands in the margins as before.
- `KoptInterface:getWordFromBoxes` and `getTextFromBoxes`, for a finger on a line in the margin.
- `ReaderHighlight:getExtendedHighlightPage`, one page of a highlight over several.

A page that has nothing beside its text keeps KOReader's own list, the very same table. So does one
whose words KOReader reads from the page's picture, and a text that KOReader lays out itself.

@module koassistant.ui.page_selection
]]

local FixedPage = require("koassistant.request.fixed_page")

local PageSelection = {}

-- Is KOReader putting a highlight over several pages together right now?
local over_pages = false

-- KOReader's list of a page's lines → those of the text alone, or false: that is all of them. For as
-- long as KOReader keeps its own (a DjVu's is made anew each time it is asked for)
local of_text = {
    [false] = setmetatable({}, { __mode = "k" }),
    [true] = setmetatable({}, { __mode = "k" }),
}

-- @return table|false the lines of the text; what was left out is its field `beside`
local function textAlone(document, page, lines)
    local out = FixedPage.notOfText(document, page, lines, over_pages)
    if not out then return false end
    -- (no word may point back to KOReader's list: it would never be let go of)
    local text = { beside = {}, size = lines.size, right_to_left = lines.right_to_left }
    for i, line in ipairs(lines) do
        -- (KOReader takes the last line's last word without asking whether there is one)
        if line[1] then table.insert(out[i] and text.beside or text, line) end
    end
    return text[1] and text or false
end

-- What is handed out for a page
local function linesOf(document, page, lines)
    if type(lines) ~= "table" or document.is_reflowable
            or not (lines[1] and lines[1][1] and lines[1][1].word) then
        return lines
    end
    local known = of_text[over_pages]
    if known[lines] == nil then known[lines] = textAlone(document, page, lines) end
    return known[lines] or lines
end

-- The line of a list that a place is on, or `off` it by that share of its thickness
local function lineAt(list, pos, off)
    for _i, line in ipairs(list) do
        local more = off * math.min(line.x1 - line.x0, line.y1 - line.y0)
        if pos.x >= line.x0 - more and pos.x <= line.x1 + more
                and pos.y >= line.y0 - more and pos.y <= line.y1 + more then
            return line
        end
    end
end

-- The line in the margin a finger is on. It is a thin one: half its thickness off is on it too, where no
-- line of the text is
local function besideAt(lines, pos)
    if type(lines) ~= "table" or not lines.beside or type(pos) ~= "table" or not (pos.x and pos.y) then return nil end
    return lineAt(lines.beside, pos, 0) or not lineAt(lines, pos, 0) and lineAt(lines.beside, pos, 0.5) or nil
end

-- The lines in the margin from the one a finger is on to the one another is on, as the file has them; nil
-- where one of the two is not on such a line
local function besideFromTo(lines, pos0, pos1)
    local one, other = besideAt(lines, pos0), besideAt(lines, pos1)
    if not (one and other) then return nil end
    local out, ends = { right_to_left = lines.right_to_left }, one == other and 1 or 2
    for _i, line in ipairs(lines.beside) do
        local is_end = line == one or line == other
        if is_end or out[1] then out[#out + 1] = line end
        if is_end then ends = ends - 1 end
        if ends == 0 then break end
    end
    return out
end

--- The text of a page that a highlight goes on after: a word cut in two loses its hyphen, as KOReader
--- has it at a line's end, and anything else is followed by a space, but for a script written without.
--- @param text string
--- @return string
function PageSelection.goesOn(text)
    local cut = text:match("^(.*)%-$") or text:match("^(.*)\194\173$")
    if cut then return cut end
    if text == "" or text:find("%s$") or FixedPage.endsUnspaced(text) then return text end
    return text .. " "
end

-- The plugin of the open book
local live
local installed = false

--- Whether what is printed in the margins is left out (Settings → Text Selection), asked at every page.
function PageSelection.isOn()
    local features = live and live.settings and live.settings:readSetting("features")
    return type(features) ~= "table" or features.skip_margin_text ~= false
end

--- After RightToLeft.install, which puts a page's words right before they come here.
--- @param plugin table the plugin's instance in the open book
function PageSelection.install(plugin)
    if not (plugin.ui and plugin.ui.paging) then return end
    live = plugin
    if installed then return end
    installed = true
    local ok, Kopt = pcall(require, "document/koptinterface")
    local boxes_of = ok and type(Kopt) == "table" and Kopt.getTextBoxes
    local word_from, text_from = boxes_of and Kopt.getWordFromBoxes, boxes_of and Kopt.getTextFromBoxes
    if not (word_from and text_from) then return end
    Kopt.getTextBoxes = function(kopt, document, page, ...)
        local lines = boxes_of(kopt, document, page, ...)
        if not PageSelection.isOn() then return lines end
        local told, made = pcall(linesOf, document, page, lines)
        if told then return made end
        require("koassistant.core.logger").warn("KOAssistant: what stands beside a page's text not told:", made)
        return lines
    end
    Kopt.getWordFromBoxes = function(kopt, lines, pos, ...)
        local line = besideAt(lines, pos)
        return word_from(kopt, line and { line } or lines, pos, ...)
    end
    Kopt.getTextFromBoxes = function(kopt, lines, pos0, pos1, ...)
        -- (whatever the order of the two: KOReader does not keep it)
        return text_from(kopt, besideFromTo(lines, pos0, pos1) or lines, pos0, pos1, ...)
    end
    local there, Highlight = pcall(require, "apps/reader/modules/readerhighlight")
    local page_of = there and type(Highlight) == "table" and Highlight.getExtendedHighlightPage
    if not page_of then return end
    Highlight.getExtendedHighlightPage = function(reader, pos0, pos1, page, ...)
        if not PageSelection.isOn() then return page_of(reader, pos0, pos1, page, ...) end
        over_pages = true
        local made, item = pcall(page_of, reader, pos0, pos1, page, ...)
        over_pages = false
        if not made then return page_of(reader, pos0, pos1, page, ...) end
        if type(item.text) == "string" and page < pos1.page then item.text = PageSelection.goesOn(item.text) end
        return item
    end
end

--- Its book is closed.
function PageSelection.forget()
    live = nil
end

return PageSelection
