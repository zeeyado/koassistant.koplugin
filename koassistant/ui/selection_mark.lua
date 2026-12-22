--[[--
The selection an answer is about, kept marked on the page while the answer is
on its way and while the minimal popup shows it (B810).

KOReader's own selection is gone by then, and has to be: while KOReader still
holds a hold's place it reads the next tap as that hold's end and runs the
long-press action again. So what stays is the MARK alone, drawn KOReader's own
way and owned by nobody but this module: crengine's selection for a reflowable
book (set again from the selection's two positions), the page's temporary
highlight boxes for a PDF or DjVu page. KOReader's highlight module holds no
selection for it (no hold place, no selected text), so a tap is a tap.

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

local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")

local SelectionMark = {
    --- What is marked now: { ui, file, kind, page, boxes, lingers } or nil
    current = nil,
}

--- How a selection is marked, pure: crengine's own selection between two
--- positions in a reflowable book, the page's boxes in a paged one; nil where
--- the selection does not say enough.
-- @param paging boolean the document is a paged one (PDF, DjVu)
-- @param selection table what an action was handed: pos0, pos1, sboxes
-- @return table|nil { kind = "native", pos0, pos1 } | { kind = "boxes", page, boxes }
function SelectionMark.plan(paging, selection)
    if type(selection) ~= "table" then return nil end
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

--- Mark a selection on the open book's page. Any earlier mark comes off first.
-- @param ui the reader
-- @param selection table the selection an action was handed (pos0, pos1, sboxes)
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
        pageno = ok_page and pageno or nil,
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
    if readerSelects(ui) then return false end
    local ok, err = pcall(function()
        if cur.kind == "native" then
            ui.document:clearSelection()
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
