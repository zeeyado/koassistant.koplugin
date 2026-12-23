--[[--
The page on the reader's screen as a picture (B085): which page that is, what a
touch on it finds, and the picture of a part of it as a model gets it.

Nothing here is a screenshot. A page of a PDF or DjVu is drawn from the file, at
a size of its own whatever the screen's size and KOReader's zoom, crop or reflow
are; a page of an EPUB is drawn by crengine once more. So a picture never holds
KOReader's status bar, the reader's highlights, X-Ray's marks or a window, and
night mode does not turn it over.

Two kinds of page:

  - fixed (PDF, DjVu, comic): the page of the file. A touch finds a chart, a
    table, a drawing or the block of text under it (page_ink.lua). A picture
    file opened as a book is one too; a touch finds nothing on it.
  - flowing (EPUB and its kind): the page as the screen shows it. A touch finds
    a picture of the book, which is then taken from the file as it is.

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

-- A small picture of the page as page_ink.lua reads it, or nil. How dark a pixel
-- is counts from the paper's own shade, the one most of the page has: a scan is
-- not white.
local INK_SIDE = 800
local function inkOf(self)
    local grey
    local ok, ink = pcall(function()
        local zoom = INK_SIDE / math.max(self.w, self.h)
        local w, h = math.floor(self.w * zoom), math.floor(self.h * zoom)
        local drawn = render(self.doc, self.page, { x = 0, y = 0, w = w, h = h }, zoom)
        grey = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        grey:blitFrom(drawn, 0, 0, 0, 0, w, h)
        drawn:free()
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

--- What a touch at x, y (0 to 1) finds: a chart, a table or a drawing, or the
--- block of text under it (page_ink.lua says which). Never the page as a whole.
--- @return table|nil { frame = frame }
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
    -- (drawn once for all touches on this page)
    self.ink = self.ink or inkOf(self)
    -- KOReader's switch for the panels of a comic, on for the usual comic files
    local highlight = self.ui.highlight
    local frame
    if self.ink then
        frame = PageInk.find(x, y, self.ink, {
            panel = panel, block = textBlock,
            comic = highlight and highlight.panel_zoom_enabled or (self.doc.file or ""):lower():find("%.cb%w$") ~= nil,
        })
    else
        frame = panel or textBlock()
    end
    return frame and { frame = roomy(self, frame) } or nil
end

--- Where what was picked stands in the book, for an answer shown beside it
--- (SelectionMark.boxes): its rectangle on the page of the file.
--- @param what table  what `take` was handed
--- @return table|nil { page, rect }
function Fixed:place(what)
    return { page = self.page, rect = Frame.onPage(what.frame, self.w, self.h) }
end

--- What a chat remembers of the pick, for `again`: the page and the frame on it,
--- and how many pages the file has (another number: it is another file by now).
function Fixed:remembered(frame)
    return { page = self.page, of = self.doc:getPageCount(),
        x0 = frame.x0, y0 = frame.y0, x1 = frame.x1, y1 = frame.y1 }
end

--- What was worked out for the touches goes; the view itself stays usable.
function Fixed:free()
    if self.ink then self.ink.buffer:free() end
    self.ink = nil
end

function Fixed:part(frame)
    local doc = self.doc
    local on_page = Frame.onPage(frame, self.w, self.h)
    local zoom = PageCapture.fit(on_page.w, on_page.h, (doc.is_djvu or doc.is_pic) and 1 or PageCapture.MAX_ZOOM)
    if doc.is_pic then
        local ok, bb = pcall(cutFromPicture, doc, self.page, on_page)
        if ok then return resized(bb, zoom) end
        logger.warn("KOAssistant: the picture was not read:", bb)
        return nil
    end
    local rect = Frame.onPage(frame, self.w * zoom, self.h * zoom)
    return inColour(doc, function() return render(doc, self.page, rect, zoom) end)
end

--------------------------------------------------------------------------------
-- A flowing page
--------------------------------------------------------------------------------

local Flowing = {}
Flowing.__index = Flowing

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

--- What a touch at x, y (0 to 1) finds: a picture of the book, whole and as the
--- file has it.
--- @return table|nil { item = buffer, raw = the file's bytes when it is a JPEG,
---   rect = where it stands on the screen, or nil }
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
    if not bb then return nil end
    return { item = bb, raw = raw, rect = rectOfPicture(self.doc._document, x * self.w, self.header + y * self.h) }
end

function Flowing:free() end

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

function Flowing:part(frame)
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
    local rect = Frame.onPage(frame, self.w, self.h)
    local out = Blitbuffer.new(rect.w, rect.h, Blitbuffer.TYPE_BBRGB24)
    out:blitFrom(bb, 0, 0, rect.x, self.header + rect.y, rect.w, rect.h)
    bb:free()
    return resized(out, PageCapture.fit(rect.w, rect.h, 1))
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
---   what a touch may find: "part" (it is framed), "picture" (it is taken), nil
---   (nothing) } with draw(max_w, max_h, window) = the page, or the part of it
---   that a frame names, drawn to fit (the caller frees it), find(x, y) = what a touch finds, part(frame) = the picture of a
---   part, free() = to be called when nothing more is touched on it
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

--- Where KOReader's selection stands: the frame around its boxes, which a line
--- of a scan has too, though there is no text in it.
--- @param selected table|nil  KOReader's selected_text
--- @return number|nil page  the page it is on (a fixed document)
--- @return table|nil frame
function PageCapture.frameOf(ui, selected)
    if type(selected) ~= "table" then return nil end
    local page = ui.paging and type(selected.pos0) == "table" and selected.pos0.page or nil
    -- (on the page of the file, or on the screen)
    local boxes = ui.paging and selected.pboxes or not ui.paging and selected.sboxes
    if type(boxes) ~= "table" or not boxes[1] or (ui.paging and not page) then return page end
    local view = PageCapture.open(ui, page)
    if not view then return page end
    local box = Geom.boundingBox(boxes)
    local frame = Frame.ofRect({ x = box.x, y = box.y - (view.header or 0), w = box.w, h = box.h }, view.w, view.h)
    if Frame.share(frame) == 0 then return page end
    return page, roomy(view, frame)
end

--- The picture of what was picked, ready to go with a message.
--- @param view table  from `open`
--- @param what table  { frame = frame } or what `find` gave ({ item, raw })
--- @return table|nil pick  { record = what a message carries (pictures.lua),
---   bb = the picture as it goes out (the caller frees it), page = the
---   document's own number of the page it is on, place = where on that page it
---   stands (SelectionMark.boxes reads it; nil for a whole page) }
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
        kind = Frame.share(what.frame) > 0.98 and "page" or "area"
        bb = view:part(what.frame)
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
        book = view.doc.file, at = what.frame and view:remembered(what.frame),
    }
    if not record then
        bb:free()
        return nil, err
    end
    logger.dbg("KOAssistant: a picture of", kind, record.w .. "x" .. record.h, mime, record.size, "bytes")
    return { record = record, bb = bb, page = view.page, place = kind ~= "page" and view:place(what) or nil }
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
        local view = PageCapture.open({ document = doc, paging = true }, at.page)
        bb = view and view:part(at)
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
