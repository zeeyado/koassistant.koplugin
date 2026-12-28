--[[--
The page on the reader's screen as a picture (B085): which page that is, what a
touch on it finds, and the picture of a part of it as a model gets it.

Nothing here is a screenshot. A page of a PDF or DjVu is drawn from the file, at
a size of its own whatever the screen's size and KOReader's zoom, crop or reflow
are; a page of an EPUB is drawn by crengine once more. So a picture never holds
KOReader's status bar, the reader's highlights, X-Ray's marks or a window, and
night mode does not turn it over.

Two kinds of page:

  - fixed (PDF, DjVu, comic): the page of the file. A touch finds the word under
    it, with its line and its paragraph (page_words.lua), and a chart, a table or
    a drawing (page_ink.lua). A picture file opened as a book is one too; a touch
    finds nothing on it.
  - flowing (EPUB and its kind): the page as the screen shows it. A touch finds
    a picture of the book, which is then taken from the file as it is, or the
    word, the line and the paragraph.

What is picked is a table: { frame = the part of the page (page_frame.lua), unit =
"word", "line", "paragraph", "formula", "figure" or nil (a frame drawn by hand), words
= how many it holds when it is nothing but words, out = the frames in it that hold
somebody else's words, boxes = the lines its words stand in, a frame each, ends = where
its first and its last word stand (PageWords.ends), around = function(above, below) ->
the lines it stands in, as another such table: with the unit and the words of what was
picked, mark = where in them it stands (PageWords.around) and lines = how many boxes
that is, span = { page, first, last }: its first and its last word, of the page as it
was read }, or { item = a picture of the book }, or, over the end of a page, { goes_on =
true, parts = the pick on the one page and the one on the next, words } (PageCapture.reach).

A picture that is ready is handed to `Pictures.add`, which keeps its bytes for
this session. KOReader's encoders write files only: the bytes pass through one
file, which is gone again before the function returns.

@module koassistant.ui.page_capture
]]

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local logger = require("koassistant.core.logger")
local Frame = require("koassistant.ui.page_frame")
local PageInk = require("koassistant.ui.page_ink")
local PageWords = require("koassistant.ui.page_words")
local Pictures = require("koassistant.request.pictures")

local PageCapture = {}

-- The size of a whole page, whatever the screen: large enough for the small
-- print of a book page (docs/vision_plan.md 12.4 says how it was picked).
PageCapture.LONG_SIDE = 1448
PageCapture.SHORT_SIDE = 1072
-- A part of a fixed page is drawn larger than the page would be, up to this
-- many pixels for a point of the file (288 dots an inch).
PageCapture.MAX_ZOOM = 4
-- (A DjVu's and a picture file's own measure is their pixels: there is nothing
-- more to see past them.)
-- The least height or width a picture is sent with (some models refuse less).
PageCapture.SMALLEST = 56
-- A PNG keeps letters sharp and is small for clean pages. A photograph or a
-- scan makes it large: past this it goes out as a JPEG.
PageCapture.PNG_BYTES = 200 * 1000
PageCapture.JPEG_QUALITY = 80
-- A picture of a flowing book that is a JPEG up to this size goes out as it is.
PageCapture.AS_IT_IS_BYTES = 1000 * 1000

--- How much larger (or smaller) a part w by h is drawn: as large as fits the
--- page size above, upright or sideways, but not past max_zoom unless it would
--- be too small to read.
function PageCapture.fit(w, h, max_zoom)
    local long, short = math.max(w, h), math.min(w, h)
    local most = math.min(PageCapture.LONG_SIDE / long, PageCapture.SHORT_SIDE / short)
    local zoom = math.min(most, max_zoom)
    if short * zoom < PageCapture.SMALLEST then
        zoom = math.min(most, PageCapture.SMALLEST / short)
    end
    return zoom
end

--------------------------------------------------------------------------------
-- From pixels to bytes
--------------------------------------------------------------------------------

local function tempFile()
    return DataStorage:getDataDir() .. "/koassistant_picture"
end

-- What a KOReader encoder writes, as a string. The file is gone afterwards.
local function written(path, write)
    os.remove(path)
    local ok, err = pcall(write)
    local fh = ok and io.open(path, "rb")
    local data = fh and fh:read("*a")
    if fh then fh:close() end
    os.remove(path)
    if not ok then logger.warn("KOAssistant: a picture was not encoded:", err) end
    return data and data ~= "" and data or nil
end

-- A buffer as a file's bytes: PNG, or JPEG where that is large.
local function encode(bb)
    local path = tempFile()
    local data, mime = written(path, function() bb:writePNG(path) end), "image/png"
    if not data or #data > PageCapture.PNG_BYTES then
        local jpg = written(path, function() bb:writeJPG(path, PageCapture.JPEG_QUALITY) end)
        if jpg and (not data or #jpg < #data) then data, mime = jpg, "image/jpeg" end
    end
    return data, mime
end

-- The same picture on white paper, without a see-through layer: a formula drawn
-- in black on nothing would reach a model as black on black. `lay` = how what is
-- see-through is laid on it, where it is meant so: MuPDF's and crengine's
-- pictures "pmulalphablitFrom", a picture file's own pixels "alphablitFrom".
-- The buffer handed in is freed.
local function onPaper(bb, lay)
    local kind = bb:getType()
    if kind == Blitbuffer.TYPE_BB8 or kind == Blitbuffer.TYPE_BBRGB24 then return bb end
    local w, h = bb:getWidth(), bb:getHeight()
    local grey = kind == Blitbuffer.TYPE_BB8A or kind == Blitbuffer.TYPE_BB4
    if lay and (kind == Blitbuffer.TYPE_BB8A or kind == Blitbuffer.TYPE_BBRGB32) then
        -- the paper is grey or has 32 bits: KOReader's drawing code takes a
        -- see-through picture on those two alone and ENDS THE APP on any other
        -- (blitbuffer.c: "incompatible bb", then exit)
        local paper = Blitbuffer.new(w, h, grey and Blitbuffer.TYPE_BB8 or Blitbuffer.TYPE_BBRGB32)
        paper:fill(Blitbuffer.COLOR_WHITE)
        paper[lay](paper, bb, 0, 0, 0, 0, w, h)
        bb:free()
        if grey then return paper end
        bb = paper
    end
    local out = Blitbuffer.new(w, h, grey and Blitbuffer.TYPE_BB8 or Blitbuffer.TYPE_BBRGB24)
    out:blitFrom(bb, 0, 0, 0, 0, w, h)
    bb:free()
    return out
end

-- The same picture at another size. The buffer handed in is freed.
local function resized(bb, zoom)
    if zoom == 1 then return bb end
    return require("ui/renderimage"):scaleBlitBuffer(bb,
        math.max(1, math.floor(bb:getWidth() * zoom + 0.5)), math.max(1, math.floor(bb:getHeight() * zoom + 0.5)))
end

-- Somebody else's words in a picture (`out`) go under the paper beside them, and
-- what the picture is about (`mark`) gets a line around it, red where the picture
-- has colours. Both are frames of the page; the picture shows `frame` of it.
local function markUp(bb, frame, out, mark)
    local w, h = bb:getWidth(), bb:getHeight()
    local by_x, by_y = w / (frame.x1 - frame.x0), h / (frame.y1 - frame.y0)
    local function onPicture(f)
        local x0, y0 = math.max(0, math.floor((f.x0 - frame.x0) * by_x)), math.max(0, math.floor((f.y0 - frame.y0) * by_y))
        local x1, y1 = math.min(w, math.ceil((f.x1 - frame.x0) * by_x)), math.min(h, math.ceil((f.y1 - frame.y0) * by_y))
        return x0, y0, x1 - x0, y1 - y0
    end
    -- (an older KOReader paints greys alone)
    local function fill(x, y, fw, fh, color)
        if bb.paintRectRGB32 then
            bb:paintRectRGB32(x, y, fw, fh, color)
        else
            bb:paintRect(x, y, fw, fh, color:getColor8())
        end
    end
    for _idx, f in ipairs(out or {}) do
        local x, y, fw, fh = onPicture(f)
        if fw > 0 and fh > 0 then
            -- the paper there: the lightest corner
            local paper, light
            for _i, at in ipairs({ { x, y }, { x + fw - 1, y }, { x, y + fh - 1 }, { x + fw - 1, y + fh - 1 } }) do
                local pixel = bb:getPixel(at[1], at[2])
                local shade = pixel:getColor8().a
                if not light or shade > light then paper, light = pixel:getColorRGB32(), shade end
            end
            fill(x, y, fw, fh, paper)
        end
    end
    for _idx, f in ipairs(mark or {}) do
        local x, y, fw, fh = onPicture(f)
        local thick = math.max(2, math.floor(fh * 0.05 + 0.5))
        local red = Blitbuffer.ColorRGB32(0xD8, 0, 0, 0xFF)
        fill(x, y, fw, thick, red)
        fill(x, y + fh - thick, fw, thick, red)
        fill(x, y, thick, fh, red)
        fill(x + fw - thick, y, thick, fh, red)
    end
    return bb
end

--------------------------------------------------------------------------------
-- What stands on a page
--------------------------------------------------------------------------------

-- How long the longer side of the picture is that is looked at, and of the larger
-- one for small print at most
local INK_SIDE, MOST_SIDE = 800, 2000

-- A page as page_ink.lua and page_words.lua read it, or nil. How dark a pixel is
-- counts from the paper's own shade, the one most of the page has: a scan is not
-- white.
-- @param side number|nil  how long its longer side is (a flowing page has one
--   size, the screen's)
local function inkOf(view, side)
    local grey
    local ok, ink = pcall(function()
        grey = view:grey(side)
        local w, h = grey:getWidth(), grey:getHeight()
        local rows, shades, paper = {}, {}, nil
        for y = 0, h - 1 do rows[y] = grey:getPixelP(0, y) end
        for y = 0, h - 1, 5 do
            for x = 0, w - 1, 5 do
                local shade = rows[y][x].a
                shades[shade] = (shades[shade] or 0) + 1
                if not paper or shades[shade] > shades[paper] then paper = shade end
            end
        end
        return {
            w = w, h = h, buffer = grey,        -- (the rows point into it)
            at = function(x, y) return math.max(0, paper - rows[y][x].a) end,
        }
    end)
    if ok then return ink end
    if grey then grey:free() end
    logger.dbg("KOAssistant: the page was not looked at:", ink)
    return nil
end

-- The picture that is looked at, drawn once for all touches on this page
local function smallInk(view)
    if view.ink == nil then view.ink = inkOf(view, INK_SIDE) or false end
    return view.ink or nil
end

-- The page's lines and words, read once, or nil. Small print is read in a larger
-- picture of the page, which goes again.
local function wordsOf(view)
    if view.words ~= nil then return view.words or nil end
    view.words = false
    local ink = smallInk(view)
    if not ink then return nil end
    -- (Arabic is known by its letters; Hebrew looks like any other script)
    local language = view.ui.doc_props and view.ui.doc_props.language
    local rtl = type(language) == "string" and require("ui/language"):isLanguageRTL(language:lower():match("^%a+")) or nil
    local larger
    local ok, page, letter = pcall(PageWords.read, ink, { rtl = rtl, least = view.fixed and PageWords.LEAST or nil })
    if ok and not page and letter then
        larger = inkOf(view, math.min(MOST_SIDE, INK_SIDE * PageWords.LETTER / letter))
        ok, page = pcall(PageWords.read, larger or ink, { rtl = rtl })
        if larger then larger.buffer:free() end
    end
    if ok then
        view.words = page
    else
        logger.dbg("KOAssistant: the page's words were not read:", page)
    end
    return view.words or nil
end

-- What a pick is, and the lines around it
local function called(pick, unit, words, around)
    pick.unit, pick.words = unit, words
    pick.around = function(above, below)
        local lines = around(above, below)
        if not lines then return nil end
        lines.unit, lines.words, lines.lines = unit, words, #lines.mark
        return lines
    end
    return pick
end

-- Some words of a page, picked
local function asWords(pick, page, words, unit)
    local ends, first, last = PageWords.ends(page, words)
    pick.ends, pick.span = ends, { page = page, first = first, last = last }
    return called(pick, unit, #words, function(above, below) return PageWords.around(page, words, above, below) end)
end

local function pickOf(page, words, unit)
    return asWords(PageWords.part(page, words), page, words, unit)
end

-- What a tap can mean, from the smallest: the word there, its line, its paragraph
-- (or the formula it is part of), and the drawing there. One that would be the same
-- as the one before it is left out.
-- @param frame table|nil  what page_ink.lua found
-- @param drawn boolean  that is a drawing, not a block of text
-- @param comic boolean
-- @return table|nil  the one it means most likely, with `choices` = all of them
local function meant(view, x, y, frame, drawn, comic)
    local page = wordsOf(view)
    local word = page and PageWords.at(page, x, y)
    local choices = {}
    local formula, signs
    if page then formula, signs = PageWords.formula(page, x, y) end
    -- (tall brackets and the bars of fractions can look like a drawing)
    if formula and drawn and Frame.overlap(frame, formula.frame) < 0.7 then formula = nil end
    if formula then frame, drawn = nil, false end
    if word and not (formula and #signs == 1) then choices[1] = pickOf(page, { word }, "word") end
    if formula then
        choices[#choices + 1] = called(formula, "formula", nil, function(above, below)
            return PageWords.aroundFormula(page, formula.frame, above, below)
        end)
    elseif word then
        local line, all = word.line, PageWords.paragraph(word.line)
        if #line.words > 1 then choices[#choices + 1] = pickOf(page, line.words, "line") end
        if #all > #line.words then choices[#choices + 1] = pickOf(page, all, "paragraph") end
    end
    if frame and (drawn or not word) then
        choices[#choices + 1] = { frame = frame, unit = drawn and "figure" or nil }
    end
    -- A word of a sentence is itself. A sign of a formula, a label, or a number in a
    -- table, is more likely touched for the whole: unless that is most of the page.
    local whole = formula or drawn and (comic or not word or Frame.share(frame) <= 0.5 and not PageWords.running(word))
    for _idx, choice in ipairs(choices) do choice.choices = choices end
    return choices[whole and #choices or 1]
end

-- The word at a place, or nil; `reach` = how far beside its line it may be, in letters
local function wordAt(view, x, y, reach)
    local page = wordsOf(view)
    return page and PageWords.at(page, x, y, reach)
end

-- What a finger that rests at a place takes: the word there, whatever it stands in, else
-- what a tap there would
local function held(view, x, y)
    local found = view:find(x, y)
    local first = found and found.choices and found.choices[1]
    return first and first.unit == "word" and first or found
end

-- The words from one to another, as they are read
local function between(view, a, b)
    local page = wordsOf(view)
    local words = PageWords.between(page, a, b)
    return pickOf(page, words, #words == 1 and "word" or nil)
end

-- What a touch will need is worked out beforehand, a step at a time.
-- @return boolean  whether there is more to do
local function ahead(view)
    if not view.finds then return false end
    if view.ink == nil then
        smallInk(view)
        return true
    end
    wordsOf(view)
    return false
end

-- A frame drawn by hand, as something to pick: its sides go to the words'
local function fitted(view, frame)
    local page = wordsOf(view)
    if not page then return { frame = frame } end
    local pick, words = PageWords.fit(page, frame)
    if #words > 0 and not pick.drawn then asWords(pick, page, words, #words == 1 and "word" or nil) end
    return pick
end

-- The page's words as KOReader knows a page's words (page_highlights.lua), or nil
local function textBoxes(view)
    local page = wordsOf(view)
    return page and PageWords.boxes(page, view.w, view.h)
end

-- What was worked out for the touches goes; the view itself stays usable
local function forget(view)
    if view.ink then view.ink.buffer:free() end
    view.ink, view.words = nil, nil
end

-- What both kinds of page can do
local function withWords(kind)
    kind.wordAt, kind.held, kind.between, kind.fitted = wordAt, held, between, fitted
    kind.ahead, kind.free, kind.textBoxes = ahead, forget, textBoxes
end

--------------------------------------------------------------------------------
-- A fixed page
--------------------------------------------------------------------------------

-- A part of a DjVu page. KOReader's engine for these files reads where a part
-- begins in the drawing context, and KOReader's own renderPage does not put it
-- there: every part would be the page's upper left corner. Its contrast is a
-- scale of its own too: 2 = as the file has it (KOReader's 1, the one a reader
-- sees unless they change it, draws every grey lighter).
local function renderDjvu(doc, page, rect, zoom)
    local dc = require("ffi/drawcontext").new()
    dc:setZoom(zoom)
    dc:setOffset(-rect.x, -rect.y)
    dc:setGamma(2.0)
    local out = Blitbuffer.new(rect.w, rect.h, doc.render_color and Blitbuffer.TYPE_BBRGB24 or Blitbuffer.TYPE_BB8)
    out:fill(Blitbuffer.COLOR_WHITE)
    local drawn = doc._document:openPage(page)
    drawn:draw(dc, out, rect.x, rect.y, 0)
    drawn:close()
    return out
end

-- A part of the page (rect: whole pixels of the page drawn at `zoom`), drawn
-- from the file. KOReader's own renderPage of the page as the file has it:
-- never the reflowed page, which the documents' own renderPage would give.
local function render(doc, page, rect, zoom)
    if doc.is_djvu then return renderDjvu(doc, page, rect, zoom) end
    local Document = require("document/document")
    local part = Geom:new{ x = rect.x, y = rect.y, w = rect.w, h = rect.h }
    -- KOReader draws this part alone where the rectangle says that it is scaled
    -- already (since 2024.11); before that it draws the whole page when that
    -- fits its cache, and the part is cut from it below
    part.scaled_rect = Geom:new{ x = rect.x, y = rect.y, w = rect.w, h = rect.h }
    -- the argument after gamma: the saturation (2026.07), a hint to draw fast
    -- (2024.11 to 2026.03), the drawing mode (2024.07 and before: 0 = as it is)
    local tile = Document.renderPage(doc, page, part, zoom, 0, 1.0, Document.getPagePartHash and 1.0 or 0)
    if not (tile and tile.bb) then return nil end
    -- the tile is KOReader's (its cache frees it): the picture is a copy
    local kind = tile.bb:getType()
    local out = Blitbuffer.new(rect.w, rect.h, kind == Blitbuffer.TYPE_BB8 and kind or Blitbuffer.TYPE_BBRGB24)
    local off_x, off_y = 0, 0
    if tile.bb:getWidth() ~= rect.w or tile.bb:getHeight() ~= rect.h then
        local drawn = tile.excerpt or {}
        off_x, off_y = rect.x - (drawn.x or 0), rect.y - (drawn.y or 0)
    end
    out:fill(Blitbuffer.COLOR_WHITE)
    out:blitFrom(tile.bb, 0, 0, off_x, off_y, rect.w, rect.h)
    return out
end

-- A part of a picture file opened as a book (a GIF, a WebP), in its own pixels.
-- KOReader's engine draws the whole picture into whatever it is handed, so a
-- part is cut from the picture itself.
local function cutFromPicture(doc, page, rect)
    local drawn = doc._document:openPage(page)
    local out = Blitbuffer.new(rect.w, rect.h, drawn.image_bb:getType())
    out:blitFrom(drawn.image_bb, 0, 0, rect.x, rect.y, rect.w, rect.h)
    drawn:close()
    return onPaper(out, "alphablitFrom")
end

-- pcall(draw), with MuPDF's pixels red first as a picture file has them: on a
-- Kobo whose screen wants blue first KOReader has MuPDF turn them, and a model
-- would be told the wrong colours.
local function redFirst(draw)
    local mupdf = require("ffi/mupdf")
    local was = mupdf.bgr
    mupdf.bgr = nil
    local ok, a, b = pcall(draw)
    mupdf.bgr = was
    return ok, a, b
end

-- Runs `draw` with the document drawing in colour, on a grey reader too: two
-- lines of a chart can be the same grey. The document is as it was afterwards.
local function inColour(doc, draw)
    local engine = doc._document
    local was = doc.render_color
    local can = not was and doc.is_color_capable and pcall(function() engine:setColorRendering(true) end)
    if can then doc.render_color = true end
    local ok, res = redFirst(draw)
    if can then
        doc.render_color = was
        pcall(function() engine:setColorRendering(was or false) end)
    end
    if not ok then
        logger.warn("KOAssistant: a page was not drawn:", res)
        return nil
    end
    return res
end

-- A frame around a thing with a little room, so that no letter is cut at its edge
local function roomy(view, frame)
    return Frame.padded(frame, 0.008, 0.008 * view.w / view.h)
end

local Fixed = {}
Fixed.__index = Fixed
withWords(Fixed)

function Fixed:draw(max_w, max_h, window)
    local doc = self.doc
    local win = window or Frame.whole()
    local w, h = (win.x1 - win.x0) * self.w, (win.y1 - win.y0) * self.h
    local zoom = math.min(max_w / w, max_h / h)
    local ok, bb = pcall(function()
        if window and doc.is_pic then
            return resized(cutFromPicture(doc, self.page, Frame.onPage(window, self.w, self.h)), zoom)
        end
        return render(doc, self.page, { x = math.floor(win.x0 * self.w * zoom), y = math.floor(win.y0 * self.h * zoom),
            w = math.max(1, math.floor(w * zoom)), h = math.max(1, math.floor(h * zoom)) }, zoom)
    end)
    if not ok then logger.warn("KOAssistant: the page was not drawn:", bb) end
    return ok and bb or nil
end

-- KOReader's getPageBlock gives a block's whole height, but its width only at
-- the height that was asked for (it is made for a zoom to the column): a touch on
-- a paragraph's short last line would cut the lines above it. So the block is
-- asked for at other heights too, and is as wide as its widest line.
-- @param at function(y) -> the block at another height, or nil
local function wholeBlock(block, at)
    local x0, x1 = block.x0, block.x1
    local tall = block.y1 - block.y0
    local rows = math.min(24, math.ceil(tall / 0.008))
    for i = 1, rows do
        local line = at(block.y0 + tall * (i - 0.5) / rows)
        -- (another height: another block)
        if line and math.abs(line.y0 - block.y0) < 0.001 and math.abs(line.y1 - block.y1) < 0.001 then
            x0, x1 = math.min(x0, line.x0), math.max(x1, line.x1)
        end
    end
    return Frame.between(x0, block.y0, x1, block.y1)
end

-- The page in grey, its longer side so long
function Fixed:grey(side)
    local zoom = side / math.max(self.w, self.h)
    local w, h = math.floor(self.w * zoom), math.floor(self.h * zoom)
    local drawn = render(self.doc, self.page, { x = 0, y = 0, w = w, h = h }, zoom)
    local grey = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    grey:blitFrom(drawn, 0, 0, 0, 0, w, h)
    drawn:free()
    return grey
end

--- What a touch at x, y (0 to 1) finds: the word there, or a chart, a table or a
--- drawing (page_ink.lua), or the block of text where no word could be read. Never
--- the page as a whole.
--- @return table|nil  something to pick (the head of this file), with `choices` =
---   all that was found there, itself among them
function Fixed:find(x, y)
    local function asked(name, ...)
        local fn = self.doc[name]
        if type(fn) ~= "function" then return nil end
        local ok, res = pcall(fn, self.doc, self.page, ...)
        return ok and type(res) == "table" and res or nil
    end
    local function good(frame, at_y)
        return Frame.contains(frame, x, at_y) and Frame.share(frame) <= 0.9 and frame or nil
    end
    local box = asked("getPanelFromPage", { x = x * self.w, y = y * self.h })
    local panel = box and box.w and box.h and box.w > 0 and box.h > 0 and good(Frame.ofRect(box, self.w, self.h), y) or nil
    local function blockAt(at_y)
        local block = asked("getPageBlock", x, at_y)
        return block and block.x0 and block.x1 and block.x1 > block.x0 and block.y1 > block.y0 and block or nil
    end
    -- a fingertip often lands in the gap beside a line or a formula: a little
    -- above and below is asked too, the nearest first
    local function textBlock()
        for _idx, off in ipairs({ 0, 0.01, -0.01, 0.02, -0.02 }) do
            local at_y = math.max(0, math.min(1, y + off))
            local block = blockAt(at_y)
            local frame = block and good(wholeBlock(block, blockAt), at_y)
            if frame then return frame end
        end
        return nil
    end
    if self.doc.is_pic then return nil end
    -- KOReader's switch for the panels of a comic, on for the usual comic files
    local highlight = self.ui.highlight
    local comic = highlight and highlight.panel_zoom_enabled or (self.doc.file or ""):lower():find("%.cb%w$") ~= nil
    local ink = smallInk(self)
    local frame, drawn
    if ink then
        frame, drawn = PageInk.find(x, y, ink, { panel = panel, block = textBlock, comic = comic })
    else
        frame, drawn = panel or textBlock(), panel ~= nil
    end
    return meant(self, x, y, frame and roomy(self, frame), drawn, comic)
end

--- Where what was picked stands in the book, for an answer shown beside it
--- (SelectionMark.boxes): its rectangle on the page of the file.
--- @param what table  what `take` was handed
--- @return table|nil { page, rect }
function Fixed:place(what)
    return { page = self.page, rect = Frame.onPage(what.frame, self.w, self.h) }
end

--- What was picked as a passage of the book in KOReader's own shape, for a highlight
--- there: its two ends and the rectangles that are drawn, without a text of its own.
--- `picked` in the ends keeps it where it is (page_highlights.lua): "words", or "part" for
--- anything else, a figure of which gets a line under it and no colour over it.
--- @return table|nil { pos0, pos1, pboxes, drawer }  nil for a picture file, in which
---   KOReader has no highlights
function Fixed:passage(what)
    if self.doc.is_pic then return nil end
    local w, h, frame, ends = self.w, self.h, what.frame, what.ends
    local boxes = {}
    for i, f in ipairs(ends and what.boxes or { frame }) do
        boxes[i] = Geom:new{ x = f.x0 * w, y = f.y0 * h, w = (f.x1 - f.x0) * w, h = (f.y1 - f.y0) * h }
    end
    local function place(x, y)
        return { page = self.page, x = x * w, y = y * h, zoom = 1, rotation = 0, picked = ends and "words" or "part" }
    end
    return {
        pos0 = ends and place(ends[1].x, ends[1].y) or place(frame.x0, frame.y0),
        pos1 = ends and place(ends[2].x, ends[2].y) or place(frame.x1, frame.y1),
        pboxes = boxes, drawer = not ends and what.unit ~= "formula" and "underscore" or nil,
    }
end

-- Frames as a chat keeps them, with no more figures than a picture can show
local function short(frames)
    if not (frames and frames[1]) then return nil end
    local list = {}
    local function part(v) return math.floor(v * 100000 + 0.5) / 100000 end
    for i, f in ipairs(frames) do list[i] = { x0 = part(f.x0), y0 = part(f.y0), x1 = part(f.x1), y1 = part(f.y1) } end
    return list
end

--- Whether the page a pick was made on can still be drawn as it was: its book is
--- open.
function Fixed:isThere()
    return self.ui.document == self.doc
end

--- What a chat remembers of the pick, for `again`: the page and the frame on it,
--- what in it is out and what is marked, and how many pages the file has (another
--- number: it is another file by now).
function Fixed:remembered(what)
    local frame = what.frame
    return { page = self.page, of = self.doc:getPageCount(),
        x0 = frame.x0, y0 = frame.y0, x1 = frame.x1, y1 = frame.y1, out = short(what.out), mark = short(what.mark) }
end

--- How a pick is marked on the page (selection_mark.lua): words in KOReader's own
--- grey, anything else with a line around it.
function Fixed:marked(what)
    if not what.words then return { place = self:place(what) } end
    local boxes = {}
    for i, box in ipairs(what.boxes) do boxes[i] = Frame.onPage(box, self.w, self.h) end
    return { sboxes = boxes, pos0 = { page = self.page } }
end

-- How large a part of it is drawn at most
function Fixed:mostZoom()
    return (self.doc.is_djvu or self.doc.is_pic) and 1 or PageCapture.MAX_ZOOM
end

--- The picture of what was picked, as large as it goes out.
--- @param what table  { frame, out, mark } (the head of this file)
--- @param zoom number|nil  as large as this instead
function Fixed:part(what, zoom)
    local doc, frame = self.doc, what.frame
    zoom = zoom or PageCapture.fit((frame.x1 - frame.x0) * self.w, (frame.y1 - frame.y0) * self.h, self:mostZoom())
    if doc.is_pic then
        local ok, bb = pcall(cutFromPicture, doc, self.page, Frame.onPage(frame, self.w, self.h))
        if ok then return resized(bb, zoom) end
        logger.warn("KOAssistant: the picture was not read:", bb)
        return nil
    end
    local rect = Frame.onPage(frame, self.w * zoom, self.h * zoom)
    local bb = inColour(doc, function() return render(doc, self.page, rect, zoom) end)
    return bb and markUp(bb, frame, what.out, what.mark)
end

--------------------------------------------------------------------------------
-- A passage over the end of a page
--------------------------------------------------------------------------------

-- Two pages of a file with a part of one passage on each: { views = the two, as they are
-- read, shown = which of them is on the screen, rtl = the script is read from the right,
-- number = "14–15" }, and what `take` asks of a page.
local Both = {}
Both.__index = Both

local function bothOf(first, second, shown, rtl)
    return setmetatable({ views = { first, second }, shown = shown, rtl = rtl, ui = first.ui, doc = first.doc,
        page = (shown == 2 and second or first).page, number = first.number .. "–" .. second.number }, Both)
end

--- One picture of both, as if the page had never ended: the second part right under the
--- first, each at the side a line begins on. (Measured: with a gap between them, or side by
--- side, models begin a paragraph there, leave a broken word in two or read the second part
--- first: docs/vision_plan.md 19.4.)
function Both:part(what)
    local wide, high, most = 0, 0, PageCapture.MAX_ZOOM
    for i, view in ipairs(self.views) do
        local f = what.parts[i].frame
        wide, high = math.max(wide, (f.x1 - f.x0) * view.w), high + (f.y1 - f.y0) * view.h
        most = math.min(most, view:mostZoom())
    end
    local zoom = PageCapture.fit(wide, high, most)
    local first = self.views[1]:part(what.parts[1], zoom)
    local second = first and self.views[2]:part(what.parts[2], zoom)
    if not second then
        if first then first:free() end
        return nil
    end
    first, second = onPaper(first), onPaper(second)
    local grey = first:getType() == Blitbuffer.TYPE_BB8 and second:getType() == Blitbuffer.TYPE_BB8
    local w = math.max(first:getWidth(), second:getWidth())
    local out = Blitbuffer.new(w, first:getHeight() + second:getHeight(), grey and Blitbuffer.TYPE_BB8 or Blitbuffer.TYPE_BBRGB24)
    out:fill(Blitbuffer.COLOR_WHITE)
    for i, bb in ipairs({ first, second }) do
        out:blitFrom(bb, self.rtl and w - bb:getWidth() or 0, i == 2 and first:getHeight() or 0, 0, 0, bb:getWidth(), bb:getHeight())
    end
    first:free()
    second:free()
    return out
end

--- As a Fixed page has them, for the part of it that is on the screen.
function Both:place(what) return self.views[self.shown]:place(what.parts[self.shown]) end
function Both:marked(what) return self.views[self.shown]:marked(what.parts[self.shown]) end
function Both:isThere() return self.views[1]:isThere() end

--- What a chat remembers of both.
function Both:remembered(what)
    local at = self.views[1]:remembered(what.parts[1])
    at.more, at.rtl = self.views[2]:remembered(what.parts[2]), self.rtl or nil
    return at
end

--- Both as one passage, as KOReader keeps a highlight over pages: its ends, and in `ext`
--- what it has on each page.
function Both:passage(what)
    local ext, ends = {}, {}
    for i, view in ipairs(self.views) do
        local part = view:passage(what.parts[i])
        if not part then return nil end
        ext[view.page], ends[i] = { pos0 = part.pos0, pos1 = part.pos1, pboxes = part.pboxes }, part[i == 1 and "pos0" or "pos1"]
    end
    local function copy(place)
        local out = {}
        for k, v in pairs(place) do out[k] = v end
        return out
    end
    return { pos0 = copy(ends[1]), pos1 = copy(ends[2]), ext = ext }
end

--- What was picked before goes on to a word of this page (Select: page_hold.lua).
--- @param began table { page = the document's number of its page, span = the pick's }
--- @param word table  the word it goes on to, or back to (view:wordAt)
--- @return table|nil what  what of it is on this page; nil = its page is not this one, nor
---   one beside it
--- @return function|nil whole  where it is on two pages: () -> both as one view, and what
---   is picked on them
function PageCapture.reach(view, began, word)
    local span = began.span
    if view.page == began.page then
        local most = {}
        for _idx, ends in ipairs({ { span.first, word }, { span.last, word }, { span.first, span.last } }) do
            local words = PageWords.between(span.page, ends[1], ends[2])
            if #words > #most then most = words end
        end
        return pickOf(span.page, most, #most == 1 and "word" or nil)
    end
    if math.abs(view.page - began.page) ~= 1 then return nil end
    local page, onto = wordsOf(view), view.page > began.page
    local here = pickOf(page, PageWords.overEnd(page, word, span.page, onto))
    return here, function()
        local other = PageCapture.open(view.ui, began.page)
        local there = pickOf(span.page, PageWords.overEnd(span.page, onto and span.first or span.last, page, not onto))
        local rtl = span.first.line.rtl
        return onto and bothOf(other, view, 2, rtl) or bothOf(view, other, 1, rtl),
            { goes_on = true, parts = onto and { there, here } or { here, there }, words = here.words + there.words }
    end
end

--------------------------------------------------------------------------------
-- A flowing page
--------------------------------------------------------------------------------

local Flowing = {}
Flowing.__index = Flowing
withWords(Flowing)

function Flowing:draw(max_w, max_h, window)
    local full_h = self.h + self.header
    local bb = Blitbuffer.new(self.w, full_h, self.doc.render_color and Blitbuffer.TYPE_BBRGB32 or nil)
    -- the page as KOReader has just drawn it (its pictures turned over for
    -- night mode, as on the page)
    local ok, err = pcall(self.doc.drawCurrentView, self.doc, bb, 0, 0, Geom:new{ x = 0, y = 0, w = self.w, h = full_h })
    if not ok then
        logger.warn("KOAssistant: the page was not drawn:", err)
        bb:free()
        return nil
    end
    local rect = Frame.onPage(window or Frame.whole(), self.w, self.h)
    if rect.h < full_h or rect.w < self.w then
        -- (crengine's own line at the top of the page, the book's title and the
        -- page, is not the book's: it is cut off with what the window leaves out)
        local out = Blitbuffer.new(rect.w, rect.h, bb:getType())
        out:blitFrom(bb, 0, 0, rect.x, self.header + rect.y, rect.w, rect.h)
        bb:free()
        bb = out
    end
    return resized(bb, math.min(max_w / rect.w, max_h / rect.h))
end

-- Where the picture under a touch stands on the screen: crengine's rectangle of
-- what a selection made there would hold (its functions name pictures since
-- KOReader 2024.04; nil before that)
local function rectOfPicture(engine, x, y)
    local ok, rect = pcall(function()
        local range = engine:getTextFromPositions(x, y, x, y, false, false, true)
        if not (range and range.pos0 and range.pos1) then return nil end
        local boxes = engine:getWordBoxesFromPositions(range.pos0, range.pos1, true, true) or {}
        local found = #boxes == 1 and boxes[1] or nil
        for _idx, box in ipairs(boxes) do
            if x >= box.x0 and x <= box.x1 and y >= box.y0 and y <= box.y1 then found = box end
        end
        return found and found.x1 > found.x0 and found.y1 > found.y0
            and { x = found.x0, y = found.y0, w = found.x1 - found.x0, h = found.y1 - found.y0 } or nil
    end)
    return ok and rect or nil
end

-- The page in grey, without crengine's own line at its top
function Flowing:grey()
    local full = Blitbuffer.new(self.w, self.h + self.header, Blitbuffer.TYPE_BB8)
    local ok, err = pcall(self.doc._document.drawCurrentPage, self.doc._document, full, false, false, self.doc._smooth_scaling, false)
    if ok and self.header == 0 then return full end
    local grey = ok and Blitbuffer.new(self.w, self.h, Blitbuffer.TYPE_BB8)
    if grey then grey:blitFrom(full, 0, 0, 0, self.header, self.w, self.h) end
    full:free()
    return grey or error(err, 0)
end

--- What a touch at x, y (0 to 1) finds: a picture of the book, whole and as the
--- file has it, or a word.
--- @return table|nil { item = buffer, raw = the file's bytes when it is a JPEG,
---   rect = where it stands on the screen, or nil }, or as Fixed:find
function Flowing:find(x, y)
    local ok, bb, raw = redFirst(function()
        local px, py = x * self.w, self.header + y * self.h
        local ffi = require("ffi")
        local data, size, drawing = self.doc._document:getImageDataFromPosition(px, py, true)
        if data and size then
            local bytes = size <= PageCapture.AS_IT_IS_BYTES and ffi.string(data, size) or nil
            local image = require("ui/renderimage"):renderImageData(data, size)
            ffi.C.free(data)
            if not (bytes and bytes:sub(1, 2) == "\255\216") then bytes = nil end
            return image, bytes
        elseif drawing then
            -- a drawing (SVG): crengine draws it at the size asked for, and
            -- holds the pixels, so they are copied
            local pixels, w, h = drawing:renderScaled(0, PageCapture.SHORT_SIDE, PageCapture.SHORT_SIDE)
            local copy
            if pixels then
                copy = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
                copy:blitFrom(Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32, pixels), 0, 0, 0, 0, w, h)
            end
            drawing:free()
            return copy
        end
    end)
    if not ok then
        logger.warn("KOAssistant: the picture under the finger was not read:", bb)
        return nil
    end
    if not bb then return meant(self, x, y) end
    return { item = bb, raw = raw, rect = rectOfPicture(self.doc._document, x * self.w, self.header + y * self.h) }
end

-- (where the lines of a flowing page stand is the screen's and the font's:
-- there is nothing to remember)
function Flowing:remembered() end

--- As Fixed:place: the part of the screen the pick stood on, while the reader
--- sees the same piece of the book on it.
function Flowing:place(what)
    local rect = what.rect
    if what.frame then
        rect = Frame.onPage(what.frame, self.w, self.h)
        rect.y = rect.y + self.header
    end
    return rect and { page = self.page, rect = rect, pos = self.doc:getCurrentPos(),
        screen_w = Screen:getWidth(), screen_h = Screen:getHeight() } or nil
end

--- As Fixed:passage: the book's own text where the picked words stand, as KOReader
--- would select it. nil for a picture of the book, and for words in one.
function Flowing:passage(what)
    if not what.ends then return nil end
    local function place(at) return { x = at.x * self.w, y = self.header + at.y * self.h } end
    local ok, found = pcall(self.doc.getTextFromPositions, self.doc, place(what.ends[1]), place(what.ends[2]), true)
    if not (ok and found and found.pos0 and found.pos1 and (found.text or ""):find("%S")) then return nil end
    return { text = found.text, pos0 = found.pos0, pos1 = found.pos1, sboxes = found.sboxes }
end

-- (its lines stand where they stood while the same piece of the book is shown)
function Flowing:isThere(place)
    return self.ui.document == self.doc and place ~= nil and self.doc:getCurrentPos() == place.pos
        and Screen:getWidth() == place.screen_w and Screen:getHeight() == place.screen_h
end

function Flowing:part(what)
    local full_h = self.h + self.header
    -- drawn once more, in colour and without what belongs to the screen
    -- (turned over for night mode, dots for an e-ink screen)
    local bb = Blitbuffer.new(self.w, full_h, Blitbuffer.TYPE_BBRGB32)
    local ok, err = pcall(function()
        self.doc._document:drawCurrentPage(bb, true, false, self.doc._smooth_scaling, false)
    end)
    if not ok then
        logger.warn("KOAssistant: the page was not drawn:", err)
        bb:free()
        return nil
    end
    local rect = Frame.onPage(what.frame, self.w, self.h)
    local out = Blitbuffer.new(rect.w, rect.h, Blitbuffer.TYPE_BBRGB24)
    out:blitFrom(bb, 0, 0, rect.x, self.header + rect.y, rect.w, rect.h)
    bb:free()
    return markUp(resized(out, PageCapture.fit(rect.w, rect.h, 1)), what.frame, what.out, what.mark)
end

--------------------------------------------------------------------------------
-- The page in view
--------------------------------------------------------------------------------

--- The pages on the screen, the one that shows the most first. More than one
--- only where KOReader scrolls through a fixed document.
--- @return table of page numbers (empty without an open book)
function PageCapture.pages(ui)
    if not (ui and ui.document and ui.view) then return {} end
    local states = ui.paging and ui.view.page_scroll and ui.view.page_states
    if type(states) ~= "table" or #states == 0 then
        return { require("koassistant.request.context_extractor").currentPage(ui) }
    end
    local list = {}
    for i, state in ipairs(states) do
        local area = state.visible_area
        list[i] = { page = state.page, share = area and area.w * area.h or 0, at = i }
    end
    table.sort(list, function(a, b)
        if a.share ~= b.share then return a.share > b.share end
        return a.at < b.at
    end)
    local pages = {}
    for i, entry in ipairs(list) do pages[i] = entry.page end
    return pages
end

--- The number the reader knows a page by.
local function shownNumber(ui, page)
    local map = not ui.paging and ui.pagemap
    if map and map.wantsPageLabels and map.getCurrentPageLabel then
        local ok, label = pcall(function()
            return map:wantsPageLabels() and map:getCurrentPageLabel(true) or nil
        end)
        if ok and label and tostring(label) ~= "" then return tostring(label) end
    end
    return tostring(page)
end

--- A page opened to pick from.
--- @param page number|nil  one of `pages(ui)`; nil = the first
--- @return table|nil view  { w, h = its size in its own measure, number = what
---   the reader knows it by, fixed = whether it is a page of the file, finds =
---   what a touch may find: "part" (a word, a drawing), "picture" (a word, a
---   picture of the book), nil (nothing) } with draw(max_w, max_h, window) = the
---   page, or the part of it that a frame names, drawn to fit (the caller frees
---   it), find(x, y) = what a touch finds, held(x, y) = what a finger that rests there
---   takes, wordAt(x, y) = the word there,
---   between(word, other) = all from one to the other, fitted(frame) = a frame
---   drawn by hand with its sides at the words', ahead() = one step of the work a
---   first touch would wait for, part(what) = the picture of a pick, free() = to be
---   called when nothing more is touched on it
function PageCapture.open(ui, page)
    page = page or PageCapture.pages(ui)[1]
    if not page then return nil end
    local doc = ui.document
    if ui.paging then
        local size = doc:getNativePageDimensions(page)
        if not (size and size.w > 0 and size.h > 0) then return nil end
        return setmetatable({ ui = ui, doc = doc, page = page, fixed = true, finds = not doc.is_pic and "part" or nil,
            number = shownNumber(ui, page), w = size.w, h = size.h }, Fixed)
    end
    local area = ui.view.visible_area
    local w = area and area.w > 0 and area.w or Screen:getWidth()
    local h = area and area.h > 0 and area.h or Screen:getHeight()
    local header = 0
    if ui.view.view_mode == "page" then
        local ok, height = pcall(doc.getHeaderHeight, doc)
        header = ok and tonumber(height) or 0
    end
    return setmetatable({ ui = ui, doc = doc, page = page, header = header, finds = "picture",
        number = shownNumber(ui, page), w = w, h = h - header }, Flowing)
end

--- What KOReader's selection stands on, as something to pick. On a page without text
--- the words KOReader finds are often beside the ones under the finger, so there they
--- are ours, at the two places it was at; else the frame around KOReader's boxes.
--- @param selected table|nil  KOReader's selected_text
--- @return number|nil page  the page it is on (a fixed document)
--- @return table|nil what  (the head of this file)
--- @return table|nil view  what was opened for it, for a screen that shows that page
function PageCapture.selected(ui, selected)
    if type(selected) ~= "table" then return nil end
    local from = ui.paging and type(selected.pos0) == "table" and selected.pos0 or nil
    local page = from and from.page
    if ui.paging and not page then return nil end
    local view = PageCapture.open(ui, page)
    if not view then return page end
    if page and from.x and from.y and not require("koassistant.request.fixed_page").hasText(view.doc, page) then
        local to = selected.pos1 or from
        -- (a finger beside a line's end is still about that line)
        local first = view:wordAt(from.x / view.w, from.y / view.h, 6)
        local last = first and view:wordAt(to.x / view.w, to.y / view.h, 6)
        if last then return page, view:between(first, last), view end
    end
    -- (on the page of the file, or on the screen)
    local boxes = ui.paging and selected.pboxes or not ui.paging and selected.sboxes
    if type(boxes) ~= "table" or not boxes[1] then return page, nil, view end
    local box = Geom.boundingBox(boxes)
    local frame = Frame.ofRect({ x = box.x, y = box.y - (view.header or 0), w = box.w, h = box.h }, view.w, view.h)
    return page, Frame.share(frame) > 0 and { frame = roomy(view, frame) } or nil, view
end

--- The picture of what was picked, ready to go with a message.
--- @param view table  from `open`
--- @param what table  something to pick (the head of this file): what `find` or
---   `fitted` gave, or { frame = frame }
--- @return table|nil pick  { record = what a message carries (pictures.lua),
---   bb = the picture as it goes out (the caller frees it), page = the
---   document's own number of the page it is on, place = where on that page it
---   stands (SelectionMark.boxes reads it; nil for a whole page), passage = the same
---   for a highlight of it (Fixed:passage; nil for a whole page and where there can be
---   none), around = function(above, below) -> the record of a picture of the lines it stands in,
---   with a box around it (nil for what is no words; the function gives nil where
---   nothing more stands around it, and once the page is gone) }
--- @return string|nil err  "draw" (no picture), or `Pictures.add`'s
function PageCapture.take(view, what)
    local bb, data, mime, kind
    if what.item then
        kind = "item"
        bb = onPaper(what.item, "pmulalphablitFrom")
        local zoom = PageCapture.fit(bb:getWidth(), bb:getHeight(), 1)
        if zoom == 1 and what.raw then
            data, mime = what.raw, "image/jpeg"
        else
            bb = resized(bb, zoom)
        end
    else
        kind = what.frame and Frame.share(what.frame) > 0.98 and "page" or "area"
        bb = view:part(what)
        if not bb then return nil, "draw" end
        bb = onPaper(bb)
    end
    if not data then data, mime = encode(bb) end
    if not data then
        bb:free()
        return nil, "draw"
    end
    local record, err = Pictures.add{
        data = data, mime = mime, w = bb:getWidth(), h = bb:getHeight(), kind = kind, page = view.number,
        unit = what.unit, words = what.words, lines = what.lines, goes_on = what.goes_on,
        broken = (what.goes_on or #(what.mark or what.boxes or {}) > 1) and true or nil,
        book = view.doc.file, at = (what.frame or what.parts) and view:remembered(what),
    }
    if not record then
        bb:free()
        return nil, err
    end
    logger.dbg("KOAssistant: a picture of", kind, record.w .. "x" .. record.h, mime, record.size, "bytes")
    local place = kind ~= "page" and view:place(what) or nil
    return { record = record, bb = bb, page = view.page, place = place, passage = place and view:passage(what),
        around = what.around and function(above, below)
            local lines = view:isThere(place) and what.around(above, below)
            local pick = lines and PageCapture.take(view, lines)
            if not pick then return nil end
            pick.bb:free()
            return pick.record
        end or nil }
end

--- A picture of a page of a file, drawn again from what a chat remembers of it
--- (a record's `at`), for a chat opened later: chat_pictures.lua.
--- @param at table  Fixed:remembered's
--- @param path string  the book's file
--- @param ui table|nil  the reader, when a book is open
--- @return string|nil data, string mime, number w, number h  nil when the file
---   is gone, locked or not the one the picture was taken from
function PageCapture.again(at, path, ui)
    local doc, opened = ui and ui.document, nil
    if not (doc and doc.file == path) then
        if require("libs/libkoreader-lfs").attributes(path, "mode") ~= "file" then return nil end
        opened = require("document/documentregistry"):openDocument(path)
        doc = opened
    end
    local bb
    if doc and not doc.is_locked and doc:getPageCount() == at.of then
        local ui_like = { document = doc, paging = true }
        local view, more = PageCapture.open(ui_like, at.page), at.more
        local what = { frame = at, out = at.out, mark = at.mark }
        if view and more then
            local second = PageCapture.open(ui_like, more.page)
            view = second and bothOf(view, second, 1, at.rtl)
            what = { parts = { what, { frame = more, out = more.out } } }
        end
        bb = view and view:part(what)
        bb = bb and onPaper(bb)
    end
    if opened then opened:close() end
    if not bb then return nil end
    local data, mime = encode(bb)
    local w, h = bb:getWidth(), bb:getHeight()
    bb:free()
    return data, mime, w, h
end

return PageCapture
