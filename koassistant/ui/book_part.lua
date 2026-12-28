--[[--
A part of the open book's text that the reader sends with a message they type
(the whole text, up to their place, a section, the page): the list it is picked
in, its text, the words a question names it by and the question before a long
text.

One list (BookPart.show) for every window. Where the window has a Scope button
the pick is that button's, and its text is read when the message goes out. In a
reply, and in a chat that is not about the open book, it is attached with its
text (BookPart.attach), as a notebook or a saved result is.

A part can also go along by itself (Send with Every Request, a setting of a book,
a group, a folder or all books; B1072): it stands picked on the Scope button when
the window opens (seed), and an action on a passage that takes no text of its own
sends it too, from any door (ofRun).

A pick is a small table:
  { kind = "page"|"full"|"to_position"|"from_section"|"section"|"range",
    start_page, end_page, title,   -- the section kinds
    starts_at, ends_at,            -- the headings the text stands between (ScopeResolver.section)
    from_title, to_title,          -- a range's two sections
    preset,                        -- a chapter row's mark in the list
    spoiler_consented,             -- the reader said yes to pages after theirs
    standing }                     -- it goes along by itself: the setting's value
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local BookPart = {}

local function extractor(ui, settings)
    return require("koassistant.request.context_extractor"):new(ui, settings)
end

-- "34%" and 0.34, or nil where the place is not known
local function placeOf(ui, features)
    local ok, progress = pcall(function() return extractor(ui, features or {}):getReadingProgress() end)
    if ok and progress then return progress.formatted, progress.decimal end
end

-- What the model is told the text is (untranslated, as every such label; never
-- "the book", since it can be a paper or a manual, B973). A text that a limit
-- cut is never called whole. Without `place` where it goes along with one
-- question after another: it stands first in each, and a provider reuses the
-- start of a request only as far as it is the same.
local function labelOf(pick, range, place, cut)
    place = place and " (" .. place .. ")" or ""
    if pick.kind == "to_position" or pick.kind == "full" and range.clamped then
        return string.format("Text from the beginning to the reader's current position%s:", place)
    elseif pick.kind == "full" then
        return cut and "Text from the work:" or "The whole text of the work:"
    elseif pick.kind == "from_section" then
        return string.format('Text from the start of the section "%s" to the reader\'s current position%s:',
            pick.title or "", place)
    elseif pick.kind == "range" then
        if range.clamped then
            return string.format('Text from the section "%s" through "%s", trimmed to the reader\'s current position%s:',
                pick.from_title or "", pick.to_title or "", place)
        end
        return string.format('Text from the section "%s" through "%s":',
            pick.from_title or "", pick.to_title or "")
    elseif range.clamped then
        return string.format('Text of the section "%s", trimmed to the reader\'s current position%s:',
            pick.title or "", place)
    end
    return string.format('Text of the section "%s":', pick.title or "")
end

--- What a pick is called in a list of ours, as its own row calls it.
--- @return string
function BookPart.nameOf(pick, ui, features)
    if pick.kind == "page" then return _("Current page") end
    if pick.kind == "full" then return _("Full document") end
    if pick.kind == "to_position" then
        local place = placeOf(ui, features)
        return place and T(_("Up to current position (%1)"), place) or _("Up to current position")
    end
    local title = (pick.title or "") ~= "" and pick.title or _("section")
    if pick.kind == "from_section" then return T(_("%1 (to current position)"), title) end
    return title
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
    elseif pick.kind == "from_section" and (pick.title or "") ~= "" then
        amount = T(_("the text of \"%1\" from this book, up to your position"), pick.title)
    end
    return "book_text", amount
end

--- The text a pick stands for now. Reading alone: whether it may go out is
--- decided before this, for the provider it goes to.
--- @param opts table { ui, features, protected = spoiler protection is on for
---   this chat }
--- @return table|nil block { label, text, kind, standing (the pick's), cut = what a limit of the
---   reader's left out, in words, or nil, cut_from, cut_to = the part it is, in
---   percent of the document, reach = how far it goes (ContextExtractor.reachOf) }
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
        if pick.kind == "full" and not range.clamped then return reader:getFullDocumentText({ marks = "answer" }) end
        return reader:getPageRangeText(range.start_page, range.end_page, {
            starts_at = range.starts_at, ends_at = range.ends_at, place = to_place and page or nil, marks = "answer",
        })
    end)
    local text = ok and res and res.text or ""
    if text == "" then return nil, "empty" end
    local cut = res.truncated
        and ContextExtractor.cutWords(res.coverage_start, res.coverage_end, res.cut_by) or nil
    local place = not pick.standing and (placeOf(ui, features) or "?") or nil
    return {
        label = labelOf(pick, range, place, cut), text = text,
        kind = "book_text", cut = cut,
        cut_from = cut and res.coverage_start, cut_to = cut and res.coverage_end,
        reach = ContextExtractor.reachOf(ui.document, res, range),
        standing = pick.standing,
    }
end

--- What a chat keeps of a part that its newest message brought, at every place where one goes
--- in: how far it goes, for the search of the replies (MessageHistory:bringsText), and where a
--- limit cut it, which part of the document the AI read: the chat says it above its answer, as
--- the chat of an action whose text was cut does.
function BookPart.tellChat(history, block)
    history:bringsText(block.reach)
    if not block.cut then return end
    history.book_text_truncated = true
    history.book_text_coverage_start, history.book_text_coverage_end = block.cut_from, block.cut_to
end

--- The question before a part that is long, more than the model takes, or cut
--- by a limit of the reader's: its size and what is missing, with the way to
--- the limit. Cancel leaves the window with what was typed.
--- @param opts table { features, provider, model, smaller = how to send less,
---   in the words of the window it is sent from, attach = it is attached now and
---   sent later, cancel = function() or nil }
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
    local rows = { row(_("Cancel"), opts.cancel) }
    if cut and plugin and plugin.onKOAssistantSettings then
        rows[#rows + 1] = row(_("Change the limit…"), function()
            if opts.cancel then opts.cancel() end
            plugin:onKOAssistantSettings("text_extraction")
        end)
    end
    local yes = cut and _("Send this part") or _("Continue")
    if opts.attach then yes = cut and _("Attach this part") or _("Attach") end
    rows[#rows + 1] = row(yes, proceed)
    dialog = require("ui/widget/buttondialog"):new{
        title = table.concat(lines, "\n\n"), buttons = rows, tap_close_callback = opts.cancel,
    }
    UIManager:show(dialog)
    return true
end

-- The documents whose long text the reader has said yes to, while they are open
local long_is_fine = setmetatable({}, { __mode = "k" })

--- The question before a long part that goes along by itself: once while the document
--- is open, and each time where the model is known not to take it. (What a limit of
--- the reader's cut off is told above the answer.) Cancel sends nothing.
--- @param opts table { ui, features, provider, model, cancel = function() or nil,
---   changed = function() after a look at the setting, or nil }
--- @param proceed function() with it
--- @param without function() the same request without it
--- @return boolean true when a question is up
function BookPart.askLong(plugin, block, opts, proceed, without)
    local ui, features = opts.ui, opts.features or {}
    if features.suppress_large_extraction_warning then return false end
    local exceeded, window = require("koassistant.request.model_constraints").checkContextWindow(
        opts.provider, opts.model, #block.text)
    if not exceeded and (long_is_fine[ui.document]
            or #block.text <= require("koassistant.core.constants").LARGE_EXTRACTION_THRESHOLD) then
        return false
    end
    local title = T(_("Send with Every Request adds ~%1K characters (~%2K-%3K tokens) of this text to each request."),
        math.floor(#block.text / 1000), math.floor(#block.text / 4000), math.floor(#block.text / 2000))
    if exceeded then
        title = title .. "\n\n" .. T(_("This likely exceeds the current model's context window (%1: ~%2K tokens)."),
            opts.model, math.floor(window / 1000))
    end
    local UIManager = require("ui/uimanager")
    local dialog
    local function cancel()
        if opts.cancel then opts.cancel() end
    end
    local function row(text, callback)
        return { { text = text, callback = function()
            UIManager:close(dialog)
            callback()
        end } }
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = title,
        buttons = {
            row(_("Cancel"), cancel),
            row(_("Change what goes along…"), function()
                cancel()
                require("koassistant.books.book_settings").showTextAlong({
                    plugin = plugin, ui = ui, document_path = ui.document.file, target_override = "book",
                    on_close = opts.changed,
                })
            end),
            row(_("Send without it"), without),
            row(_("Send"), function()
                if not exceeded then long_is_fine[ui.document] = true end
                proceed()
            end),
        },
        tap_close_callback = cancel,
    }
    UIManager:show(dialog)
    return true
end

-- ── The list ─────────────────────────────────────────────────────────────────

-- The chapter the reader is in, as two picks: whole, and up to their place, each
-- where it says something of its own (ScopeResolver.chapterPresets)
-- @return table|nil whole, table|nil so_far
local function chapterPicks(plugin, page, protected)
    local chapter = plugin and plugin._currentChapterInfo and plugin:_currentChapterInfo() or nil
    local presets = require("koassistant.request.scope_resolver").chapterPresets({
        chapter = chapter, current_page = page, spoiler_free = protected, include_first_page = true,
    })
    local whole, so_far = presets.chapter, presets.chapter_so_far
    return whole and {
        kind = "section", preset = "chapter", title = chapter.title,
        start_page = whole.start_page, end_page = whole.end_page,
        starts_at = whole.starts_at, ends_at = whole.ends_at,
    }, so_far and {
        kind = "from_section", preset = "chapter_so_far", title = chapter.title,
        start_page = so_far.start_page, starts_at = so_far.starts_at,
    }
end

--- What of the open book's text goes with a message: THE list, for the Scope
--- button, the Ctx button's "Also send book text…" and Attach's "Book text…".
--- What follows a pick is the caller's (opts.on_pick). A row whose text may
--- never go says so here; one on Ask is asked about where it is sent.
--- @param opts table { plugin, ui, features, provider = where the message goes,
---   path = the open book, protected = spoiler protection holds for this chat,
---   current = the pick that stands (nil: none), none = the words of its first
---   row, on_pick = function(pick, nil for none), on_left = function() at every
---   way out without a pick, or nil }
function BookPart.show(opts)
    local UIManager = require("ui/uimanager")
    local ContextExtractor = require("koassistant.request.context_extractor")
    local Gates = require("koassistant.request.privacy_gates")
    local ui, plugin, features = opts.ui, opts.plugin, opts.features or {}
    local left = opts.on_left or function() end
    local page = ContextExtractor.currentPage(ui) or 1
    local ctx = Gates.context(features, opts.provider, { path = opts.path, ui = ui })
    local standing = opts.current or { kind = "none" }
    local dialog
    local rows = {}

    local function say(text)
        UIManager:show(require("ui/widget/infomessage"):new{ text = text })
    end
    local function ask(text, yes, on_yes, on_no)
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = text, ok_text = yes, ok_callback = on_yes, cancel_callback = on_no,
        })
    end
    local function pick(part)
        UIManager:close(dialog)
        opts.on_pick(part)
    end
    -- `preset` tells a chapter's row from the section rows, whose kinds it shares
    local function row(kind, preset, label, callback)
        local on = kind == standing.kind and preset == standing.preset
        if on and standing.standing then
            callback = function()
                UIManager:close(dialog)
                left()
            end
        end
        rows[#rows + 1] = { { text = (on and "● " or "○ ") .. label, callback = callback } }
    end
    -- A row that takes the book's text: explained here while that is on Never
    local function textRow(kind, preset, label, callback)
        row(kind, preset, label, function()
            if Gates.usable("book_text", ctx) then return callback() end
            say(_("This scope needs book text, which is set to Never for this book or for all books (Book Settings → Privacy & Data, Settings → Privacy & Data). \"Current page\" works without it."))
        end)
    end

    -- A heading without words is shown by its page, as in the section picker
    local function titleOf(entry)
        if (entry.title or "") ~= "" then return entry.title end
        return T(_("Page %1"), ui.document.getPageNumberInFlow
            and ui.document:getPageNumberInFlow(entry.start_page) or entry.start_page)
    end
    -- (the picker closes itself before it hands a section on)
    local function pickSection(title, on_select, ok_text)
        plugin:_showSectionPicker({}, { title = title, ok_text = ok_text, on_select = on_select, on_cancel = left })
    end
    local function sectionRow(kind, title)
        UIManager:close(dialog)
        pickSection(title, function(entry)
            if kind == "from_section" and entry.start_page > page then
                left()
                say(_("That section starts after your current position: pick an earlier one."))
                return
            end
            local part = {
                kind = kind, title = titleOf(entry),
                start_page = entry.start_page, end_page = entry.end_page,
                starts_at = entry.starts_at, ends_at = entry.ends_at,
            }
            -- Pages after the reader's own go along on their word. (Ones typed as
            -- numbers are asked about wherever they start: the last one was picked
            -- too, and the reading would cut them short)
            if kind == "section" and opts.protected
                    and (entry.by_page and entry.end_page or entry.start_page) > page then
                ask(entry.by_page
                    and _("These pages go past your current position and spoiler protection is on. Include them anyway? The answer will discuss them.")
                    or _("That section is beyond your current position and spoiler protection is on. Include it anyway? The answer will discuss that section."),
                    entry.by_page and _("Include them") or _("Include it"), function()
                        part.spoiler_consented = true
                        opts.on_pick(part)
                    end, left)
                return
            end
            opts.on_pick(part)
        end, _("OK"))
    end
    -- Two picks, the first section and the last. An end after the reader's page
    -- is not asked about: the reading stops there and the label says so
    local function rangeRow()
        local function pickEnd(first, consented)
            pickSection(_("Range end: which section?"), function(last)
                local span = require("koassistant.request.scope_resolver").span(first, last)
                if not span then
                    left()
                    say(_("The end section comes before the start section."))
                    return
                end
                local from_title, to_title = titleOf(first), titleOf(last)
                opts.on_pick({
                    kind = "range", title = from_title .. " – " .. to_title,
                    from_title = from_title, to_title = to_title,
                    start_page = span.start_page, end_page = span.end_page,
                    starts_at = span.starts_at, ends_at = span.ends_at,
                    spoiler_consented = consented or nil,
                })
            end)
        end
        UIManager:close(dialog)
        pickSection(_("Range start: which section?"), function(first)
            if opts.protected and first.start_page > page then
                ask(_("That range starts beyond your current position and spoiler protection is on. Use it anyway? The answer will discuss that part of the book."),
                    _("Use the range"), function() pickEnd(first, true) end, left)
                return
            end
            pickEnd(first, false)
        end)
    end

    row("none", nil, opts.none, function() pick(nil) end)
    row("page", nil, _("Current page"), function()
        -- (the page is the text around what you tap, a kind of its own)
        if Gates.usable("nearby_text", ctx) then return pick({ kind = "page" }) end
        say(_("The current page counts as text around what you tap, which is set to Never for this book or for all books (Book Settings → Privacy & Data, or Settings → Privacy & Data)."))
    end)
    local place, progress = placeOf(ui, features)
    textRow("full", nil, _("Full document"), function()
        if opts.protected and (progress or 0) < 1 then
            ask(_("This covers parts you haven't read yet."), _("Continue"), function()
                pick({ kind = "full", spoiler_consented = true })
            end)
            return
        end
        pick({ kind = "full" })
    end)
    if page > 1 then
        textRow("to_position", nil, place and T(_("Up to current position (%1)"), place) or _("Up to current position"),
            function() pick({ kind = "to_position" }) end)
    end
    if #ContextExtractor.contents(ui) > 0 then
        local chapter, so_far = chapterPicks(plugin, page, opts.protected)
        if chapter then
            textRow("section", "chapter", _("Current chapter"), function() pick(chapter) end)
        end
        if so_far then
            textRow("from_section", "chapter_so_far", _("Current chapter (to current position)"),
                function() pick(so_far) end)
        end
        if page > 1 then
            textRow("from_section", nil, _("From section… (to current position)"), function()
                sectionRow("from_section", _("Start from which section?"))
            end)
        end
        textRow("range", nil, _("Pick section range…"), rangeRow)
    end
    -- (by its page numbers where there is no table of contents)
    if ContextExtractor.hasParts(ui) then
        textRow("section", nil, _("Choose section…"), function() sectionRow("section", _("Which section?")) end)
    end
    rows[#rows + 1] = { { text = _("Close"), callback = function()
        UIManager:close(dialog)
        left()
    end } }
    local title = _("Text to send along")
    if standing.standing then
        title = title .. "\n" .. _("Picked by Send with Every Request. A pick here is for this chat.")
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = title,
        buttons = rows,
        tap_close_callback = left,
    }
    UIManager:show(dialog)
end

-- ── Going along by itself ────────────────────────────────────────────────────

--- What goes along by itself with a request about the open book, here and now (Send
--- with Every Request: BookSettings.resolveTextAlong). It ends at the reader's place
--- while spoiler protection holds.
--- @param opts table { plugin, ui, features, provider, protected }
--- @return table|nil a pick, `standing` = the setting's value. nil = nothing: not set,
---   book text on Never, a document without text, nothing read yet, no chapter here
function BookPart.standing(opts)
    local ui, features = opts.ui, opts.features or {}
    if not (ui and ui.document) then return nil end
    local value = require("koassistant.books.book_settings").resolveTextAlong(ui.doc_settings, features)
    if value == "none" then return nil end
    local Gates = require("koassistant.request.privacy_gates")
    if not Gates.usable("book_text", Gates.context(features, opts.provider, { path = ui.document.file, ui = ui }))
            or not require("koassistant.tools.book_tool_runner").documentHasText(ui) then
        return nil
    end
    local page = require("koassistant.request.context_extractor").currentPage(ui) or 1
    local pick
    if value == "chapter" then
        local whole, so_far = chapterPicks(opts.plugin, page, opts.protected)
        pick = whole or so_far
    elseif value == "full" and (not opts.protected or (select(2, placeOf(ui, features)) or 0) >= 1) then
        pick = { kind = "full" }
    elseif page > 1 then
        pick = { kind = "to_position" }
    end
    if pick then pick.standing = value end
    return pick
end

--- The input window opens, or is drawn again: what goes along by itself stands on its
--- Scope button. A pick made there stays, "none" (false) among them.
--- @param features table the window's (_session_scope is written)
--- @param opts table as standing's
function BookPart.seed(features, opts)
    local pick = features._session_scope
    if pick == nil or pick and pick.standing then
        features._session_scope = BookPart.standing(opts)
    end
end

--- The text that goes along by itself, put into a chat: a message of its own that is
--- not kept with the saved chat (MessageHistory:addUnsavedText; the chats of a book are
--- one file, written whole each time), with a line in its place that says what went.
--- @param block table BookPart.read's
--- @return boolean the message needs no search of the text: it has all there is to read
---   (a chapter is not all: the search stays on beside it)
function BookPart.putAlong(history, block)
    local what = block.label:gsub(":$", "")
    history:addUnsavedText("[Sent along, not kept with the saved chat: " .. what .. "]",
        block.label .. "\n" .. block.text)
    BookPart.tellChat(history, block)
    return block.standing ~= "chapter"
end

--- Whether an action sends a part of the text along (THE action's half): one that
--- takes no text of the work itself and none out of a saved result. Not the
--- dictionary's and Translate's, not one whose result is kept, not one set to take
--- nothing around its passage. Pure.
--- @param action table|nil
--- @return boolean
function BookPart.takes(action)
    return type(action) == "table" and not action.local_handler
        and not (action.use_book_text or action.use_summary_cache or action.use_xray_cache
            or action.use_analyze_cache or action.source_selection or action.smart_retrieval)
        and action.use_surrounding_context ~= false
        and not require("koassistant.request.attachments").skippedBy(action)
end

--- What goes along with a run of an action, THE answer for its marks, its question and
--- its request: what stands on the Scope button of the window it is started from, else
--- what goes along by itself. For a passage of the open book alone: an action on the
--- book itself is answered from outside its text, and words selected in a window have
--- that window's.
--- @param action table
--- @param features table the run's features. `_text_along`: the window's pick, false =
---   none (a run nobody started by hand too); nil = a run with no window
--- @param opts table { plugin, ui, provider, session = the chat's Spoiler button (nil:
---   none) }
--- @return table|nil a pick
--- @return boolean protected  spoiler protection holds for this run
function BookPart.ofRun(action, features, opts)
    features = features or {}
    local BookSettings = require("koassistant.books.book_settings")
    if features._text_along == false or not BookPart.takes(action)
            or features._xray_context_prefix or features._non_document_selection
            or not BookSettings.passageOfOpenBook(features, opts.ui) then
        return nil, false
    end
    local protected = BookSettings.resolveSpoilerPosture(
        opts.ui.doc_settings, features, { session = opts.session }).protected
    return features._text_along or BookPart.standing({
        plugin = opts.plugin, ui = opts.ui, features = features, provider = opts.provider, protected = protected,
    }), protected
end

--- The same, read: what a run of an action sends along, its consent for the provider it
--- goes to included (its question came before this: DataAccess.askForDispatch). One that
--- goes along by itself stays behind without a word where it may not go or has no text; a
--- part picked in the window says so.
--- @param opts table as ofRun's
--- @return table|nil block BookPart.read's
function BookPart.forRun(action, features, opts)
    local pick, protected = BookPart.ofRun(action, features, opts)
    features._text_along = nil
    if not pick then return nil end
    local ui = opts.ui
    local Gates = require("koassistant.request.privacy_gates")
    local kind = pick.kind == "page" and "nearby_text" or "book_text"
    local block = Gates.allows(kind, Gates.context(features, opts.provider, { path = ui.document.file, ui = ui }))
        and BookPart.read(pick, { ui = ui, features = features, protected = protected })
    if block then return block end
    if not pick.standing then
        require("ui/uimanager"):show(require("ui/widget/notification"):new{
            text = _("The part of the text you picked could not be read. Sent without it."), timeout = 4,
        })
    end
    return nil
end

--- What a run sends along goes into its chat, once its size is settled.
--- @param block table forRun's
--- @param opts table { ui, features, provider, model, data = the run's (the kind it is
---   joins _attached_kinds), cancel = function() }
--- @param go function() the send goes on
--- @return boolean true when a question is up (go runs on its yes); false = it is in,
---   and the caller goes on itself
function BookPart.joinRun(plugin, history, block, opts, go)
    local function add()
        if block.standing then
            BookPart.putAlong(history, block)
        else
            history:addUserMessage(block.label .. "\n" .. block.text, true)
            BookPart.tellChat(history, block)
        end
        opts.data._attached_kinds = require("koassistant.ui.data_access").joinKinds(
            opts.data._attached_kinds, { block.kind })
    end
    local function with()
        add()
        go()
    end
    if block.standing then
        if BookPart.askLong(plugin, block, opts, with, go) then return true end
    elseif BookPart.askSize(plugin, block, opts, with) then
        return true
    end
    add()
    return false
end

-- ── Attached to a message ────────────────────────────────────────────────────

--- Whether a part of the text goes with the input window's message already: the
--- message has it, so nothing is looked up for it. (A chapter that goes along by
--- itself is no such part: what else is in the book can still be looked up.)
--- @param features table the window's
--- @return string|nil "scope" (its Scope button has it) or "attached"
---   (BookToolRunner.unavailableText's reasons)
function BookPart.goesAlong(features)
    local pick = (features or {})._session_scope
    if pick and pick.standing ~= "chapter" then return "scope" end
    return require("koassistant.request.attachments").hasType("book_text") and "attached" or nil
end

--- What a reply goes out without (Dialogs.retryOffer's shape): with a part of
--- the text attached it searches nothing, as the input window's Send.
--- @param without table|nil what this reply leaves out as it is
--- @return table|nil
function BookPart.without(without)
    if not require("koassistant.request.attachments").hasType("book_text") then return without end
    return { tools = true, web = without and without.web or nil }
end

-- The line that names the open book, for a chat that is about something else;
-- nil where Book info says None
local function workLine(ui, features)
    local BookSettings = require("koassistant.books.book_settings")
    local level = BookSettings.resolveBookInfoLevel(ui.doc_settings, features)
    if level == "none" then return nil end
    local props = ui.doc_props or {}
    local titled = (props.title or "") ~= ""
    return require("koassistant.request.message_builder").nameLine(BookSettings.applyMetadataOverride({
        title = titled and props.title or props.display_title,
        author = (props.authors or ""):gsub("\n", ", "),
        title_from_filename = not titled or nil,
    }, ui.doc_settings), level, false, BookSettings.typeWord(ui.doc_settings, features))
end

--- Attach's "Book text…" in a window that has no Scope button for it: a reply,
--- a chat that is not about the open book, a window whose Scope button is
--- hidden. The same list; the pick's text is read here and attached, one part of
--- a book at a time (another pick takes its place). Its question comes where it
--- is sent.
--- @param plugin table
--- @param opts table { ui, features = the chat's, provider, model, chat_path =
---   the book the chat is about (nil: none), spoiler = the chat's own Spoiler
---   button (nil: none), done = the window draws itself again }
function BookPart.attach(plugin, opts)
    local ui, features = opts.ui, opts.features or {}
    local path = ui.document.file
    local Attachments = require("koassistant.request.attachments")
    local old = Attachments.bookText(path)
    -- (the button speaks for the chat's own book)
    local session
    if opts.chat_path == path then session = opts.spoiler end
    local protected = require("koassistant.books.book_settings").resolveSpoilerPosture(
        ui.doc_settings, features, { session = session }).protected
    BookPart.show({
        plugin = plugin, ui = ui, features = features, provider = opts.provider, path = path,
        protected = protected, current = old and old.pick, none = _("No book text"),
        on_pick = function(pick)
            if not pick then
                if old then
                    Attachments.replace(old, nil)
                    opts.done()
                end
                return
            end
            local function read()
                local block = BookPart.read(pick, { ui = ui, features = features, protected = protected })
                if not block then
                    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
                        text = pick.kind == "page" and _("Couldn't extract the current page's text.")
                            or _("Couldn't extract the text of this part."),
                    })
                    return
                end
                local function attach()
                    Attachments.replace(old, Attachments.makeBookText(pick, block, {
                        path = path, name = BookPart.nameOf(pick, ui, features),
                        amount = select(2, BookPart.asked(pick, ui, features)),
                        about = opts.chat_path ~= path and workLine(ui, features) or nil,
                    }))
                    opts.done()
                end
                if not BookPart.askSize(plugin, block, {
                        features = features, provider = opts.provider, model = opts.model, attach = true,
                        smaller = _("You can pick a smaller part, or use KOReader's Hidden Flows to exclude irrelevant content."),
                    }, attach) then
                    attach()
                end
            end
            if not require("koassistant.ui.waiting").overPages(ui, read) then read() end
        end,
    })
end

return BookPart
