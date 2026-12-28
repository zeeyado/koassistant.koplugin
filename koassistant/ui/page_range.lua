--[[--
Which pages? The window that asks for a part of the open document by its page numbers, where it
has no table of contents to pick a section from: a PDF, a DjVu or an EPUB without one.

It is KOReader's own window for two numbers (the arrows; a tap on a number types it), with two
rows that pick in one tap. The numbers are the pages as KOReader counts them: the pages of a
hidden flow are not among them. What it hands on has the shape of a section picked from the
contents, so whoever asked needs no second way: AskGPT:_showSectionPicker is the one door here.

@module koassistant.ui.page_range
]]

local ContextExtractor = require("koassistant.request.context_extractor")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local PageRange = {}

--- The pages that can be picked, each by the number its reader sees.
--- @return table { count, raw(n) = the document's page, number(page) = its number }
function PageRange.pages(document)
    local total = document.info and document.info.number_of_pages or 0
    if not (document.hasHiddenFlows and document:hasHiddenFlows()) then
        local function same(n) return math.max(1, math.min(n, total)) end
        return { count = total, raw = same, number = same }
    end
    local shown = {}
    for page = 1, total do
        if document:getPageFlow(page) == 0 then shown[#shown + 1] = page end
    end
    return {
        count = #shown,
        raw = function(n) return shown[math.max(1, math.min(n, #shown))] end,
        -- (a hidden page counts as the last one shown before it)
        number = function(page)
            local n = 1
            while shown[n + 1] and shown[n + 1] <= page do n = n + 1 end
            return n
        end,
    }
end

--- The two numbers the window opens with: up to the reader's page, from the one after the part
--- saved last before it, so that nothing unread is picked for them. On the first page: all pages.
--- @param count number how many pages there are
--- @param mine number the reader's page
--- @param done number|nil the last page of the part saved last before it
function PageRange.first(count, mine, done)
    if mine <= 1 then return 1, count end
    return done and done < mine and done + 1 or 1, mine
end

--- What a part is called until its reader names it: its pages. In a book whose page numbers
--- change with the font, its share of the book.
local function nameOf(document, a, b, first, last)
    if document.info and document.info.has_pages then
        return a == b and T(_("Page %1"), a) or T(_("Pages %1–%2"), a, b)
    end
    local function percent(page) return math.floor(ContextExtractor.flowFraction(document, page) * 100 + 0.5) end
    local from, to = percent(first - 1), percent(last)
    return from == to and T(_("%1%"), to) or T(_("%1%–%2%"), from, to)
end

--- The picked pages as a section, in either order. `by_page` = no heading stands behind its name;
--- `last_number` = its last page as its reader counts.
--- @param pages table PageRange.pages
--- @param name string|nil what it is called (nil: its pages)
function PageRange.entry(document, pages, a, b, name)
    a, b = math.floor(a), math.floor(b)
    if a > b then a, b = b, a end
    local first, last = pages.raw(a), pages.raw(b)
    return {
        title = name or nameOf(document, a, b, first, last),
        start_page = first, end_page = last, depth = 1, by_page = true, last_number = b,
    }
end

--- @param opts table
---   ui         the reader's UI, its document open
---   title      the window's title
---   ok_text    the button that takes the numbers (nil: "Next…", a name is asked for after it)
---   done       the document's page the part saved last ends at, or nil
---   end_only   one number, the last page: the part begins where the document does
---   on_select  function(entry), once the window is gone
---   on_cancel  function(), at every way out without a pick, or nil
function PageRange.show(opts)
    local UIManager = require("ui/uimanager")
    local document = opts.ui.document
    local pages = PageRange.pages(document)
    local count = pages.count
    local mine = pages.number(ContextExtractor.currentPage(opts.ui) or 1)
    local picked
    -- KOReader runs close_callback at every way out: a button, a tap outside, the Back key
    local function closed()
        if picked then
            opts.on_select(picked)
        elseif opts.on_cancel then
            opts.on_cancel()
        end
    end

    if opts.end_only then
        UIManager:show(require("ui/widget/spinwidget"):new{
            title_text = opts.title,
            value = mine, value_min = 1, value_max = count, value_hold_step = 10, precision = "%d",
            cancel_text = _("Cancel"), ok_text = opts.ok_text or _("OK"), ok_always_enabled = true,
            callback = function(spin)
                picked = PageRange.entry(document, pages, 1, spin.value, T(_("Page %1"), math.floor(spin.value)))
            end,
            close_callback = closed,
        })
        return
    end

    local function pick(a, b) picked = PageRange.entry(document, pages, a, b) end
    local from, to = PageRange.first(count, mine, opts.done and pages.number(opts.done))
    local window = {
        title_text = opts.title, is_range = true,
        left_text = _("From page"), left_value = from, left_min = 1, left_max = count,
        left_hold_step = 10, left_precision = "%d",
        right_text = _("To page"), right_value = to, right_min = 1, right_max = count,
        right_hold_step = 10, right_precision = "%d",
        cancel_text = _("Cancel"), ok_text = opts.ok_text or _("Next…"), ok_always_enabled = true,
        callback = pick,
        close_callback = closed,
    }
    -- (on the first page and on the last one a row would say all pages, or this one alone)
    if mine > 1 and mine < count then
        window.default_text = T(_("Up to my page (%1–%2)"), 1, mine)
        window.left_default, window.right_default = 1, mine
        window.extra_text = T(_("From my page on (%1–%2)"), mine, count)
        window.extra_callback = function() pick(mine, count) end
    end
    local DoubleSpinWidget = require("ui/widget/doublespinwidget")
    local Window = DoubleSpinWidget:extend{}
    -- KOReader's row of default values only sets the two numbers; here it picks them, as the row
    -- under it does. Every layout of the window (one at each change of a number) hands its rows of
    -- buttons over here; into the window's own `layout` they go on a device with a D-pad alone.
    function Window:mergeLayoutInVertical(rows, ...)
        for _idx, row in ipairs(rows.buttons_layout or {}) do
            for _j, button in ipairs(row) do
                if self.default_text and button.text == self.default_text then
                    button.callback = function()
                        pick(1, mine)
                        self:onClose()
                    end
                end
            end
        end
        return DoubleSpinWidget.mergeLayoutInVertical(self, rows, ...)
    end
    UIManager:show(Window:new(window))
end

return PageRange
