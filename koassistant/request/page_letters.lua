--[[--
The letters of an open page of KOReader's engine (MuPDF), each with its place.

KOReader's own page text (ffi/mupdf.lua, getPageText) makes words of them and drops them: a word
has one box, and where its letters stand is gone. Two places need them: a word in a window whose
letters stand apart (html_selection.lua), and the lines of a PDF that run from right to left
(right_to_left.lua). This is the one place that asks the engine for them, with the calls KOReader
makes itself.

NOT pure. Nil where this KOReader has no such door or anything fails: the caller then goes by what
KOReader gives.

@module koassistant.request.page_letters
]]

local PageLetters = {}

-- MuPDF's FZ_STEXT_IGNORE_ACTUALTEXT: the letters of the shapes alone, without the texts a file can
-- give beside them (KOReader declares the field, not the name)
local WITHOUT_TEXTS = 2048

--- Walk over a page's letters, line by line, in the order the engine holds them.
--- @param page table an open page of KOReader's engine (`document:openPage(n)`); it stays open
--- @param take function(line, ch, rect): put what is wanted of the letter into `line`. `ch` is the
---   engine's own record (c = its code, bidi, origin, quad, size, flags, valid during the call
---   alone), `rect` its upright box
--- @param without_texts boolean|nil read the shapes alone (WITHOUT_TEXTS)
--- @return table|nil the lines, each with what `take` put into it, `block` = the number of its
---   block, `across` = it is written across the page, right way up (a scan's may be a little askew),
---   and then `slope` = how much it sinks for each point to the right
function PageLetters.lines(page, take, without_texts)
    if not (page and page.ctx and page.page) then return nil end
    local ok, result = pcall(function()
        local ffi = require("ffi")
        if type(ffi.loadlib) ~= "function" then return nil end
        local W = ffi.loadlib("wrap-mupdf")
        -- every name is looked up before anything is made, so a KOReader that lacks one fails here
        -- with nothing to free
        local new_text_page, rect_from_quad, drop_text_page, TEXT =
            W.mupdf_new_stext_page_from_page, W.mupdf_fz_rect_from_quad, W.fz_drop_stext_page, W.FZ_STEXT_BLOCK_TEXT
        local rect, options = ffi.new("fz_rect"), nil
        if without_texts then
            options = ffi.new("fz_stext_options")
            options.flags = WITHOUT_TEXTS
        end
        local text_page = new_text_page(page.ctx, page.page, options)
        if text_page == nil then return nil end
        local lines, count = {}, 0
        local walked, problem = pcall(function()
            local block = text_page.first_block
            while block ~= nil do
                if block.type == TEXT then
                    count = count + 1
                    local line = block.u.t.first_line
                    while line ~= nil do
                        local out, ch = { block = count }, line.first_char
                        if line.wmode == 0 and math.abs(line.dir.y) < 0.05 then
                            out.across, out.slope = true, line.dir.y / line.dir.x
                        end
                        while ch ~= nil do
                            if ch.quad.ul.y > ch.quad.ll.y then out.across = nil end
                            rect_from_quad(rect, ch.quad)
                            take(out, ch, rect)
                            ch = ch.next
                        end
                        lines[#lines + 1] = out
                        line = line.next
                    end
                end
                block = block.next
            end
        end)
        drop_text_page(page.ctx, text_page)
        if not walked then error(problem, 0) end
        return lines
    end)
    if ok then return result end
    local err = result -- KOReader's own words for what went wrong, never the page's
    require("koassistant.core.logger").dbg("PageLetters: not read:", err)
    return nil
end

return PageLetters
