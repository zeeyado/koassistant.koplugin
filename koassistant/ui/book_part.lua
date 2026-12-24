--[[--
A part of the open book's text that the reader sends with a message they type:
what a pick of the Scope list stands for (the whole text, up to the reader's
place, a section, the page), read when the message goes out, with the words a
question names it by and the question before a long text.

A pick is a small table:
  { kind = "page"|"full"|"to_position"|"from_section"|"section"|"range",
    start_page, end_page, title,   -- the section kinds
    starts_at, ends_at,            -- the headings the text stands between (ScopeResolver.section)
    from_title, to_title,          -- a range's two sections
    preset,                        -- a chapter row's mark in the list
    spoiler_consented }            -- the reader said yes to pages after theirs
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local BookPart = {}

local function extractor(ui, settings)
    return require("koassistant.request.context_extractor"):new(ui, settings)
end

-- "34%", or nil where the place is not known
local function placeOf(ui, features)
    local ok, progress = pcall(function() return extractor(ui, features or {}):getReadingProgress() end)
    return ok and progress and progress.formatted or nil
end

-- What the model is told the text is (untranslated, as every such label)
local function labelOf(pick, range, place, cut)
    if pick.kind == "to_position" or pick.kind == "full" and range.clamped then
        return string.format("Text from the book, from the beginning to the reader's current position (%s):", place)
    elseif pick.kind == "full" then
        return cut and "Text from the book:" or "The whole text of the book:"
    elseif pick.kind == "from_section" then
        return string.format('Text from the book, from the start of the section "%s" to the reader\'s current position (%s):',
            pick.title or "", place)
    elseif pick.kind == "range" then
        if range.clamped then
            return string.format('Text from the book, from the section "%s" through "%s", trimmed to the reader\'s current position (%s):',
                pick.from_title or "", pick.to_title or "", place)
        end
        return string.format('Text from the book, from the section "%s" through "%s":',
            pick.from_title or "", pick.to_title or "")
    elseif range.clamped then
        return string.format('Text of the section "%s" from the book, trimmed to the reader\'s current position (%s):',
            pick.title or "", place)
    end
    return string.format('Text of the section "%s" from the book:', pick.title or "")
end

--- What a pick is, in the words of the question before it goes out.
--- @return string kind  the kind of the reader's data it is
--- @return string amount
function BookPart.asked(pick, ui, features)
    if pick.kind == "page" then return "nearby_text", _("the text of your current page") end
    local amount = _("text from this book, the scope you picked")
    if pick.kind == "full" then
        amount = _("the whole text of this book")
    elseif pick.kind == "to_position" then
        local place = placeOf(ui, features)
        amount = place and T(_("text from this book, up to your position (%1)"), place)
            or _("text from this book, up to your reading position")
    elseif (pick.kind == "section" or pick.kind == "range") and (pick.title or "") ~= "" then
        amount = T(_("the text of \"%1\" from this book"), pick.title)
    end
    return "book_text", amount
end

--- The text a pick stands for now. Reading alone: whether it may go out is
--- decided before this, for the provider it goes to.
--- @param opts table { ui, features, protected = spoiler protection is on for
---   this chat }
--- @return table|nil block { label, text, kind, cut = what a limit of the
---   reader's left out, in words, or nil, cut_from, cut_to = the part it is, in
---   percent of the document }
--- @return string|nil why there is none: "page" (the page has no text),
---   "beyond_position", "nothing" (nothing read yet), "empty"
function BookPart.read(pick, opts)
    local ui, features = opts.ui, opts.features or {}
    local ContextExtractor = require("koassistant.request.context_extractor")
    if pick.kind == "page" then
        local ok, res = pcall(function() return extractor(ui, features):getVisiblePageText() end)
        local text = ok and res and res.text or ""
        if text == "" then return nil, "page" end
        return { label = "Text of the reader's current page:", text = text, kind = "nearby_text" }
    end
    local page = ContextExtractor.currentPage(ui) or 1
    -- (a yes to pages after the reader's own was the decision: such a pick
    -- is neither cut there nor refused)
    local to_place = opts.protected == true and not pick.spoiler_consented
    local range, reason = require("koassistant.request.scope_resolver").chipScope(pick, {
        current_page = page,
        total_pages = ui.document.info and ui.document.info.number_of_pages,
        spoiler_free = to_place,
    })
    if not range then return nil, reason == "beyond_position" and reason or "nothing" end
    local ok, res = pcall(function()
        local reader = extractor(ui, {
            enable_book_text_extraction = true,
            max_book_text_chars = features.max_book_text_chars,
            max_pdf_pages = features.max_pdf_pages,
        })
        if pick.kind == "full" and not range.clamped then return reader:getFullDocumentText() end
        return reader:getPageRangeText(range.start_page, range.end_page, {
            starts_at = range.starts_at, ends_at = range.ends_at, place = to_place and page or nil,
        })
    end)
    local text = ok and res and res.text or ""
    if text == "" then return nil, "empty" end
    local cut = res.truncated
        and ContextExtractor.cutWords(res.coverage_start, res.coverage_end, res.cut_by) or nil
    return {
        label = labelOf(pick, range, placeOf(ui, features) or "?", cut), text = text,
        kind = "book_text", cut = cut,
        cut_from = cut and res.coverage_start, cut_to = cut and res.coverage_end,
    }
end

--- The chat a part was sent in says above its answer which part of the
--- document the AI read, as the chat of an action whose text was cut does.
function BookPart.tellCut(history, block)
    if not block.cut then return end
    history.book_text_truncated = true
    history.book_text_coverage_start, history.book_text_coverage_end = block.cut_from, block.cut_to
end

--- The question before a part that is long, more than the model takes, or cut
--- by a limit of the reader's: its size and what is missing, with the way to
--- the limit. Cancel leaves the window with what was typed.
--- @param opts table { features, provider, model, smaller = how to send less,
---   in the words of the window it is sent from }
--- @return boolean true when a question is up (proceed runs on its yes)
function BookPart.askSize(plugin, block, opts, proceed)
    local features = opts.features or {}
    local exceeded, window = require("koassistant.request.model_constraints").checkContextWindow(
        opts.provider, opts.model, #block.text)
    local large = (exceeded or #block.text > require("koassistant.core.constants").LARGE_EXTRACTION_THRESHOLD)
        and not features.suppress_large_extraction_warning
    local cut = block.cut and not features.suppress_truncation_warning and block.cut or nil
    if not (large or cut) then return false end
    local lines = {}
    if cut then
        lines[#lines + 1] = cut
        lines[#lines + 1] = _("You can change the limit, pick a section or a section range, or leave pages out with KOReader's Hidden Flows.")
    end
    if large then
        lines[#lines + 1] = T(_("Large text extraction: ~%1K characters (~%2K-%3K tokens). Make sure your model's context window can accommodate this."),
            math.floor(#block.text / 1000), math.floor(#block.text / 4000), math.floor(#block.text / 2000))
        if not cut then lines[#lines + 1] = opts.smaller end
        if exceeded then
            lines[#lines + 1] = T(_("This likely exceeds the current model's context window (%1: ~%2K tokens). Pick a smaller scope or switch models."),
                opts.model, math.floor(window / 1000))
        end
    end
    local UIManager = require("ui/uimanager")
    local dialog
    local function row(text, callback)
        return { { text = text, callback = function()
            UIManager:close(dialog)
            if callback then callback() end
        end } }
    end
    local rows = { row(_("Cancel")) }
    if cut and plugin and plugin.onKOAssistantSettings then
        rows[#rows + 1] = row(_("Change the limit…"), function() plugin:onKOAssistantSettings("text_extraction") end)
    end
    rows[#rows + 1] = row(cut and _("Send this part") or _("Continue"), proceed)
    dialog = require("ui/widget/buttondialog"):new{ title = table.concat(lines, "\n\n"), buttons = rows }
    UIManager:show(dialog)
    return true
end

return BookPart
