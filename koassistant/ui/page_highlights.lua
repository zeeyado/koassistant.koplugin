--[[--
KOReader's own selections and highlights on a page whose words are in its picture alone
(a scan), and the highlight a part of a page picked as a picture becomes (B1068, B1101).

KOReader keeps where a highlight begins and ends, and at every drawing it looks for the
words there again. A page without text it takes apart by itself, with words that are
often beside the ones on it. Two functions of its document code are wrapped, once:

  - where it looks for such a page's words it is given ours (page_words.lua), while
    Select from Page on Long-Press is on for the open book: what "Open KOReader's menu"
    selects is what was marked;
  - a highlight on such a page is drawn where it was made (the rectangles KOReader keeps
    with it), whoever finds its words by then. On a page with text that holds for a pick
    alone (`picked` in its ends, PageCapture's passage): KOReader's words there may be
    wrong, and a figure has none.

@module koassistant.ui.page_highlights
]]

local PageHighlights = {}

-- The plugin of the open book
local live
local installed = false

local function openUI(doc)
    local ui = live and live.ui
    return ui and ui.document == doc and ui or nil
end

-- The words of a page of the open book as KOReader takes them, or nil: they are its own
-- to find
local function wordsFor(doc, page)
    local ui = openUI(doc)
    local PageHold = require("koassistant.ui.page_hold")
    if not ui or PageHold.mode(live) == "off" then return nil end
    -- (kept where KOReader keeps the ones it finds)
    local DocCache = require("document/doccache")
    local key = "koassistant_words|" .. doc.file .. "|" .. page
    local kept = DocCache:check(key)
    if kept then return kept.words end
    local view = PageHold.seen(page)
    local opened = not view and require("koassistant.ui.page_capture").open(ui, page) or nil
    view = view or opened
    local words = view and view.finds and view:textBoxes()
    if opened then opened:free() end
    if not (words and words[1]) then return nil end
    local count = 0
    for _idx, line in ipairs(words) do count = count + #line end
    DocCache:insert(key, require("cacheitem"):new{ words = words, size = 192 * count })
    return words
end

-- Where a saved highlight is drawn: the one whose two ends KOReader asks about.
-- @return boolean known  it is ours to say
-- @return table|nil boxes  (nil: nowhere)
local function placeOf(doc, page, pos0, pos1)
    local ui = openUI(doc)
    for _idx, item in ipairs(ui and ui.annotation and ui.annotation.annotations or {}) do
        local part = item.ext and item.ext[page] or item
        if part.pos0 == pos0 and part.pos1 == pos1 and part.pboxes then
            local picked = type(pos0) == "table" and pos0.picked
            if doc.configurable.text_wrap == 1 then
                -- KOReader shows the page's words laid out anew: a figure is none of them
                return picked == "part", nil
            end
            if picked or not require("koassistant.request.fixed_page").hasWords(doc, page) then
                return true, part.pboxes
            end
            return false
        end
    end
    return false
end

--- For the open book, whose pages are a file's (a book whose text flows has its words).
function PageHighlights.install(plugin)
    if not (plugin.ui and plugin.ui.paging) then return end
    live = plugin
    if installed then return end
    local ok, Kopt = pcall(require, "document/koptinterface")
    if not ok or type(Kopt.getNativeTextBoxesFromScratch) ~= "function"
            or type(Kopt.getPageBoxesFromPositions) ~= "function" then
        return
    end
    installed = true
    local words, boxes = Kopt.getNativeTextBoxesFromScratch, Kopt.getPageBoxesFromPositions
    Kopt.getNativeTextBoxesFromScratch = function(kopt, doc, page, ...)
        return wordsFor(doc, page) or words(kopt, doc, page, ...)
    end
    Kopt.getPageBoxesFromPositions = function(kopt, doc, page, pos0, pos1, ...)
        local known, kept = placeOf(doc, page, pos0, pos1)
        if known then return kept end
        return boxes(kopt, doc, page, pos0, pos1, ...)
    end
end

--- Its book is closed.
function PageHighlights.forget()
    live = nil
end

return PageHighlights
