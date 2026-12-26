--[[--
A part of the open book's text that the reader sends with a message they type
(the whole text, up to their place, a section, the page): the list it is picked
in, its text, the words a question names it by and the question before a long
text.

One list (BookPart.show) for every window. Where the window has a Scope button
the pick is that button's, and its text is read when the message goes out. In a
reply, and in a chat that is not about the open book, it is attached with its
text (BookPart.attach), as a notebook or a saved result is.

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

-- "34%" and 0.34, or nil where the place is not known
local function placeOf(ui, features)
    local ok, progress = pcall(function() return extractor(ui, features or {}):getReadingProgress() end)
    if ok and progress then return progress.formatted, progress.decimal end
end

-- What the model is told the text is (untranslated, as every such label; never
-- "the book", since it can be a paper or a manual, B973). A text that a limit
-- cut is never called whole.
local function labelOf(pick, range, place, cut)
    if pick.kind == "to_position" or pick.kind == "full" and range.clamped then
        return string.format("Text from the beginning to the reader's current position (%s):", place)
    elseif pick.kind == "full" then
        return cut and "Text from the work:" or "The whole text of the work:"
    elseif pick.kind == "from_section" then
        return string.format('Text from the start of the section "%s" to the reader\'s current position (%s):',
            pick.title or "", place)
    elseif pick.kind == "range" then
        if range.clamped then
            return string.format('Text from the section "%s" through "%s", trimmed to the reader\'s current position (%s):',
                pick.from_title or "", pick.to_title or "", place)
        end
        return string.format('Text from the section "%s" through "%s":',
            pick.from_title or "", pick.to_title or "")
    elseif range.clamped then
        return string.format('Text of the section "%s", trimmed to the reader\'s current position (%s):',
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
---   in the words of the window it is sent from, attach = it is attached now and
---   sent later }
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
    local yes = cut and _("Send this part") or _("Continue")
    if opts.attach then yes = cut and _("Attach this part") or _("Attach") end
    rows[#rows + 1] = row(yes, proceed)
    dialog = require("ui/widget/buttondialog"):new{ title = table.concat(lines, "\n\n"), buttons = rows }
    UIManager:show(dialog)
    return true
end

-- ── The list ─────────────────────────────────────────────────────────────────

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
        -- The chapter the reader is in, whole and up to their place, where each
        -- says something of its own (ScopeResolver.chapterPresets)
        local chapter = plugin and plugin._currentChapterInfo and plugin:_currentChapterInfo() or nil
        local presets = require("koassistant.request.scope_resolver").chapterPresets({
            chapter = chapter, current_page = page, spoiler_free = opts.protected, include_first_page = true,
        })
        if presets.chapter then
            textRow("section", "chapter", _("Current chapter"), function()
                pick({
                    kind = "section", preset = "chapter", title = chapter.title,
                    start_page = presets.chapter.start_page, end_page = presets.chapter.end_page,
                    starts_at = presets.chapter.starts_at, ends_at = presets.chapter.ends_at,
                })
            end)
        end
        if presets.chapter_so_far then
            textRow("from_section", "chapter_so_far", _("Current chapter (to current position)"), function()
                pick({
                    kind = "from_section", preset = "chapter_so_far", title = chapter.title,
                    start_page = presets.chapter_so_far.start_page, starts_at = presets.chapter_so_far.starts_at,
                })
            end)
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
    dialog = require("ui/widget/buttondialog"):new{
        title = _("Text to include with your message"),
        buttons = rows,
        tap_close_callback = left,
    }
    UIManager:show(dialog)
end

-- ── Attached to a message ────────────────────────────────────────────────────

--- Whether a part of the text goes with the input window's message already: the
--- message has it, so nothing is looked up for it.
--- @param features table the window's
--- @return string|nil "scope" (picked with its Scope button) or "attached"
---   (BookToolRunner.unavailableText's reasons)
function BookPart.goesAlong(features)
    if (features or {})._session_scope then return "scope" end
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
