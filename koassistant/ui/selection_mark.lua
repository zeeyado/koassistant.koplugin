--[[--
The selection an answer is about, kept marked on the page while the answer is
on its way and while the minimal popup shows it (B810).

KOReader's own selection is gone by then, and has to be: while KOReader still
holds a hold's place it reads the next tap as that hold's end and runs the
long-press action again. So what stays is the MARK alone, drawn KOReader's own
way and owned by nobody but this module: crengine's selection for a reflowable
book (set again from the selection's two positions), the page's temporary
highlight boxes for a PDF or DjVu page. KOReader's highlight module holds no
selection for it (no hold place, no selected text), so a tap is a tap. A part of
a page picked as a picture (B085) gets a line around it, as it had on the screen
it was picked on.

`boxes` says where any of them stands on the screen, which is what the popup is
placed by.

One mark at a time. Who shows it: the dispatch of a run whose answer goes to
the minimal popup. Who takes it off: the popup when it closes, the answer's
full window when that opens instead, a run that ends with no answer, a saved
answer (the passage is a highlight from then on), and as a net a page that is
left and the next run. A selection the reader has made since is theirs: the
mark is forgotten and nothing of theirs is cleared.

A popup the reader closes with nothing after it leaves the mark for a moment
(linger), as KOReader leaves a word marked after its dictionary window: the
eye finds the place it read at.

@module koassistant.ui.selection_mark
]]

local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")

local SelectionMark = {
    --- What is marked now: { ui, file, kind, page, boxes, place, lingers } or nil
    current = nil,
}

-- A rectangle without what lies outside the screen; nil when nothing is left
local function inSight(rect)
    local x0, y0 = math.max(0, rect.x), math.max(0, rect.y)
    local x1 = math.min(Screen:getWidth(), rect.x + rect.w)
    local y1 = math.min(Screen:getHeight(), rect.y + rect.h)
    if x1 <= x0 or y1 <= y0 then return nil end
    return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end

--- Where a rectangle of a page of a PDF or DjVu file stands on the screen at this
--- moment, as KOReader places its own menu beside a selection there. Where it
--- shows one page at a time it does not ask which page a rectangle is of, and the
--- reader may have turned it.
-- @return table|nil { x, y, w, h }, whole: it can reach past the screen; nil = not in view
function SelectionMark.onScreen(ui, page, rect)
    local view = ui.view
    if type(page) ~= "number" or not (view and view.pageToScreenTransform) then return nil end
    -- view-page: a file of fixed pages shown one at a time, whose page the view keeps
    if not view.page_scroll and not (view.state and view.state.page == page) then return nil end
    local ok, on_screen = pcall(view.pageToScreenTransform, view, page,
        { x = rect.x, y = rect.y, w = rect.w, h = rect.h })
    return ok and on_screen or nil
end

-- Several of one page's rectangles, without what lies outside the screen
local function fromPage(ui, page, rects)
    local out = {}
    for _idx, rect in ipairs(rects) do
        local on_screen = SelectionMark.onScreen(ui, page, rect)
        out[#out + 1] = on_screen and inSight(on_screen) or nil
    end
    return #out > 0 and out or nil
end

--- Where what an answer is about stands on the screen now: its rectangles, or
--- nil where that is not known (nothing was handed over, another page since).
-- @param ui the reader
-- @param about table a selection: { sboxes, pos0 }, whose rectangles are the
--        screen's in a reflowable book and the page's in a PDF (`page` = that
--        page, for a caller without pos0); or { place = PageCapture.take's }
function SelectionMark.boxes(ui, about)
    if not ui or type(about) ~= "table" then return nil end
    local place = about.place
    if place then
        local doc = ui.document
        if not doc then return nil end
        if ui.paging then
            local rect = place.rect
            if doc.configurable and doc.configurable.text_wrap == 1 and doc.nativeToPageRectTransform then
                -- KOReader shows the page's text laid out anew
                local ok, moved = pcall(doc.nativeToPageRectTransform, doc, place.page, rect)
                rect = ok and moved or nil
            end
            return rect and fromPage(ui, place.page, { rect }) or nil
        end
        if place.screen_w ~= Screen:getWidth() or place.screen_h ~= Screen:getHeight()
                or place.pos ~= doc:getCurrentPos() then
            return nil
        end
        local rect = inSight(place.rect)
        return rect and { rect } or nil
    end
    local boxes = about.sboxes
    if type(boxes) ~= "table" or #boxes == 0 then return nil end
    if not ui.paging then return boxes end
    return fromPage(ui, about.page or (type(about.pos0) == "table" and about.pos0.page), boxes)
end

--- How a selection is marked, pure: crengine's own selection between two
--- positions in a reflowable book, the page's boxes in a paged one; nil where
--- the selection does not say enough.
-- @param paging boolean the document is a paged one (PDF, DjVu)
-- @param selection table what an action was handed: pos0, pos1, sboxes; or
--        { place } of a picked part of a page (`boxes` above)
-- @return table|nil { kind = "native", pos0, pos1 } | { kind = "boxes", page, boxes }
--         | { kind = "area", place }
function SelectionMark.plan(paging, selection)
    if type(selection) ~= "table" then return nil end
    if selection.place then return { kind = "area", place = selection.place } end
    if paging then
        local page = type(selection.pos0) == "table" and selection.pos0.page or nil
        local boxes = selection.sboxes
        if type(page) ~= "number" or type(boxes) ~= "table" or #boxes == 0 then return nil end
        local copy = {}
        for _idx, box in ipairs(boxes) do
            if type(box) == "table" and box.x and box.y and box.w and box.h then
                copy[#copy + 1] = { x = box.x, y = box.y, w = box.w, h = box.h }
            end
        end
        if #copy == 0 then return nil end
        return { kind = "boxes", page = page, boxes = copy }
    end
    if type(selection.pos0) ~= "string" or type(selection.pos1) ~= "string" then return nil end
    return { kind = "native", pos0 = selection.pos0, pos1 = selection.pos1 }
end

-- KOReader holds a selection of its own again (the reader held a word or a
-- passage since): its drawing is KOReader's to keep and to clear
local function readerSelects(ui)
    local highlight = ui and ui.highlight
    return highlight ~= nil and (highlight.hold_pos ~= nil or highlight.selected_text ~= nil)
end

local function repaint(ui)
    UIManager:setDirty(ui.dialog or ui, "ui")
end

-- The line around a picked part of a page, drawn with the page by KOReader (a
-- view module): black between two white ones, seen on paper and on a photograph
local AREA_MODULE = "koassistant_picked_area"
local outline = {}
function outline:paintTo(bb, x, y)
    local cur = SelectionMark.current
    if not (cur and cur.kind == "area") then return end
    local Blitbuffer = require("ffi/blitbuffer")
    local Size = require("ui/size")
    local thin, thick = Size.border.thin, Size.border.thick
    for _idx, box in ipairs(SelectionMark.boxes(cur.ui, { place = cur.place }) or {}) do
        local function border(out, width, color)
            bb:paintBorder(x + box.x - out, y + box.y - out, box.w + 2 * out, box.h + 2 * out, width, color)
        end
        border(thick + thin, thick + 2 * thin, Blitbuffer.COLOR_WHITE)
        border(thick, thick, Blitbuffer.COLOR_BLACK)
    end
end

--- Mark a selection on the open book's page. Any earlier mark comes off first.
-- @param ui the reader
-- @param selection table the selection an action was handed (pos0, pos1, sboxes),
--        or { place } of a picked part of a page
-- @return boolean marked
function SelectionMark.show(ui, selection)
    SelectionMark.clear()
    if not (ui and ui.document and ui.view) or readerSelects(ui) then return false end
    local plan = SelectionMark.plan(ui.paging ~= nil, selection)
    if not plan then return false end
    local ok, err
    if plan.kind == "native" then
        if not ui.document.getTextFromXPointers then return false end
        -- crengine marks the range itself and draws it with the page
        ok, err = pcall(ui.document.getTextFromXPointers, ui.document, plan.pos0, plan.pos1, true)
    elseif plan.kind == "area" then
        if not SelectionMark.boxes(ui, selection) then return false end
        ok, err = pcall(ui.view.registerViewModule, ui.view, AREA_MODULE, outline)
    else
        local Geom = require("ui/geometry")
        local boxes = {}
        for i, box in ipairs(plan.boxes) do boxes[i] = Geom:new(box) end
        ok, err = pcall(function()
            ui.view.highlight.temp[plan.page] = boxes
            plan.boxes = boxes
        end)
    end
    if not ok then
        logger.dbg("KOAssistant selection mark: not shown,", tostring(err))
        return false
    end
    local ok_page, pageno = pcall(function() return ui:getCurrentPage() end)
    SelectionMark.current = {
        ui = ui, file = ui.document.file, kind = plan.kind, page = plan.page, boxes = plan.boxes,
        place = plan.place, pageno = ok_page and pageno or nil,
    }
    repaint(ui)
    return true
end

--- A page that is left takes the mark with it: the net under a run that ended
--- where nothing took the mark off. Called at every page change. In KOReader's
--- continuous view the number is that of the text at the screen's top, so one
--- page on the passage may still be in sight: it is left two pages on.
function SelectionMark.onPage(pageno)
    local cur = SelectionMark.current
    if not (cur and cur.pageno ~= nil) then return end
    local scrolls = cur.kind == "native" and cur.ui.view and cur.ui.view.view_mode == "scroll"
    if math.abs(pageno - cur.pageno) > (scrolls and 1 or 0) then SelectionMark.clear() end
end

--- Whether a mark is shown, to stay (one that is about to go does not count:
--- who asks shows its own)
function SelectionMark.shown()
    return SelectionMark.current ~= nil and not SelectionMark.current.lingers
end

-- How long a passage stays marked after its popup, in seconds, where
-- KOReader does not say (its own delay for a closed dictionary window)
SelectionMark.LINGER_SECONDS = 0.5

--- Leave the mark on the page a moment longer, then take it off: the popup is
--- closed and nothing follows it. A mark shown in the meantime (another run's)
--- stays, a page that is left takes this one with it, and a selection the
--- reader makes in that moment is theirs.
-- @param ui, selection a passage to mark for that moment (as `show` takes them); nil = the mark that is shown
-- @return boolean a mark is left
function SelectionMark.linger(ui, selection)
    if selection and not SelectionMark.show(ui, selection) then return false end
    local cur = SelectionMark.current
    if not cur then return false end
    cur.lingers = true
    local delay = tonumber(G_defaults and G_defaults:readSetting("DELAY_CLEAR_HIGHLIGHT_S"))
    UIManager:scheduleIn(delay or SelectionMark.LINGER_SECONDS, function()
        if SelectionMark.current == cur then SelectionMark.clear() end
    end)
    return true
end

--- Take the mark off the page. Safe to call at any time, any number of times.
-- @return boolean a mark was taken off
function SelectionMark.clear()
    local cur = SelectionMark.current
    if not cur then return false end
    SelectionMark.current = nil
    local ui = cur.ui
    -- the book was closed (the mark went with its document), or the reader
    -- selects again: nothing of ours is left to take off
    if not (ui and ui.document and ui.document.file == cur.file and ui.view) then return false end
    -- (a line around a picked part is no selection: it goes whatever they do)
    if cur.kind ~= "area" and readerSelects(ui) then return false end
    local ok, err = pcall(function()
        if cur.kind == "native" then
            ui.document:clearSelection()
        elseif cur.kind == "area" then
            ui.view.view_modules[AREA_MODULE] = nil
        else
            local temp = ui.view.highlight.temp
            if temp and temp[cur.page] == cur.boxes then temp[cur.page] = nil end
        end
    end)
    if not ok then logger.dbg("KOAssistant selection mark: not cleared,", tostring(err)) end
    repaint(ui)
    return true
end

return SelectionMark
