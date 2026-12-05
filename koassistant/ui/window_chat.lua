--[[--
Chats and runs about text selected INSIDE a window (B824, steps 2 and 3).

A selection made in a window (a footnote popup, KOReader's dictionary or
Wikipedia window, a chat window, a saved result, an X-Ray entry's page, a text
viewer) is not a passage of the book: a request about it says WHERE the words
were selected, and can take some of the window's own text along as context
(the sentence or the paragraph around the selection, or the whole footnote,
entry or answer). It is the X-Ray chat's mechanism made general: the same
special input window, the same action list, a chat saved with the window's
book (B829) and a mark that says what kind of window it came from.

What a window hands over (`opts.window` of ChatGPTViewer.buildTextSelectionPopup):

    { kind  = "footnote" | "dictionary" | "wikipedia" | "chat" | "saved_result" | "xray" | "viewer",
      text  = the text the selection stands in, or a function that returns it:
              the window's text as shown, or the whole of what it shows a part
              of (an X-Ray card shows an entry's first sentence: the entry),
      word  = the looked-up word (dictionary, wikipedia),
      title = the window's title (a saved result, a text viewer), the
              dictionary's name (a dictionary entry),
      entry = { name, category, elsewhere } (an X-Ray entry; elsewhere = it
              is carried from another book's X-Ray),
      kinds = the kinds of the reader's data that text was made from
              (what a request that takes it along is judged by) }

The kind says what the CONTENT is wherever the one who shows it knows (a
dictionary entry, a Wikipedia article, an answer, a saved result, an X-Ray
entry in whatever window shows it), and the window's type only where nobody
does (a footnote popup, a text viewer). A KOReader window the plugin fills
itself says what it shows with `_koassistant_window` on the widget (the X-Ray
card in the footnote panel); main.lua's wrappers hand that on as it is.

The description that rides a run is `features._window_chat` on the run's OWN
configuration copy: the window's description plus `sel` (the selection) and
`mode` (how much of the window's text goes along).

Pure but for `start`, `chip` and `pickContext`, which show windows.

@module koassistant.ui.window_chat
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local WindowChat = {}

--- How much of the window's text goes along. "auto" (the default) = the whole
--- text of a short window, else the paragraph around the selection.
WindowChat.DEFAULT_MODE = "auto"
WindowChat.MODES = { "auto", "whole", "paragraph", "sentence", "none" }

local KIND_SET = {
    footnote = true, dictionary = true, wikipedia = true, chat = true,
    saved_result = true, xray = true, viewer = true,
}

local function limit()
    return require("koassistant.request.scope_resolver").MAX_CONTEXT_CHARS
end

local function known(kind)
    return KIND_SET[kind] and kind or "viewer"
end

--- The window's text, whichever way it was handed over. Never an error.
function WindowChat.textOf(wc)
    local text = wc and wc.text
    if type(text) == "function" then
        local ok, got = pcall(text)
        text = ok and got or nil
    end
    return type(text) == "string" and text or ""
end

--- Where the selection stands in the window's text: what is before it and
--- what is after. The text as shown and the text as selected can differ in
--- their white space (a line break where the widget wrapped a line), so a
--- second try matches any run of white space for each run in the selection.
--- @return string|nil prev, string|nil next (nil, nil when it is not found)
function WindowChat.locate(text, sel)
    if type(text) ~= "string" or type(sel) ~= "string" or sel == "" or text == "" then return nil, nil end
    local s, e = text:find(sel, 1, true)
    if not s then
        local pattern = sel:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%s+", "%%s+")
        local ok, a, b = pcall(string.find, text, pattern)
        if ok and a then s, e = a, b end
    end
    if not s then return nil, nil end
    return text:sub(1, s - 1), text:sub(e + 1)
end

--- Whether the window's text is short: what "auto" sends whole (the cap on
--- text around a selection in a book, the same measure)
function WindowChat.isShort(wc)
    local n = #WindowChat.textOf(wc)
    return n > 0 and n <= limit()
end

--- How long the window's text is, in characters (the row that sends a long
--- text whole says so)
function WindowChat.size(wc)
    return (select(2, WindowChat.textOf(wc):gsub("[^\128-\191]", "")))
end

--- The mode a pick resolves to for this window. "auto" (the default) is the
--- whole text where that is short, else the paragraph. "whole" is the whole
--- text whatever its length: the reader picked it, and its row says how long
--- it is (the maintainer, 2026-12-05: "I thought we limited it to paragraph
--- for long text by default, not permanently disabling the whole text").
function WindowChat.effectiveMode(wc, mode)
    mode = mode or (wc and wc.mode) or WindowChat.DEFAULT_MODE
    if mode == "none" or mode == "sentence" or mode == "paragraph" or mode == "whole" then return mode end
    return #WindowChat.textOf(wc) <= limit() and "whole" or "paragraph"
end

-- Marks that end a sentence. An ASCII one counts where white space (or the
-- text's end) follows it; the others need nothing after them.
local SENTENCE_ENDS = { ".", "!", "?", "\u{2026}", "\u{3002}", "\u{FF01}", "\u{FF1F}", "\u{061F}", "\u{06D4}", "\u{0964}" }

-- The part of `before` that belongs to the selection's own sentence
local function sentenceStart(before)
    local best = 0
    for _i, mark in ipairs(SENTENCE_ENDS) do
        local init = 1
        while true do
            local s, e = before:find(mark, init, true)
            if not s then break end
            local after = before:sub(e + 1, e + 1)
            if (#mark > 1 or after == "" or after:find("%s")) and e > best then best = e end
            init = e + 1
        end
    end
    return (before:sub(best + 1):gsub("^%s+", ""))
end

--- The text that goes along as context, the selection marked >>>like this<<<
--- in it: the whole text, the paragraph the selection stands in (from line
--- break to line break), or its sentence. The window's text is all there (it
--- is no cut of a book), so the cut is made here and nothing is marked as
--- left out. "" when the mode is none, when there is nothing but the
--- selection, or when the selection cannot be found for a mode that needs
--- its place. The paragraph and the sentence are never longer than the cap
--- on text around a selection (cut on both sides of it, the cuts marked);
--- the whole text is the whole text.
function WindowChat.contextText(wc, mode)
    if type(wc) ~= "table" then return "" end
    local eff = WindowChat.effectiveMode(wc, mode)
    if eff == "none" then return "" end
    local text, sel = WindowChat.textOf(wc), wc.sel or ""
    if text == "" then return "" end
    local prev, nxt = WindowChat.locate(text, sel)
    if eff == "whole" then
        if not prev then return text end
        if not (prev .. nxt):find("%S") then return "" end
        return prev .. ">>>" .. sel .. "<<<" .. nxt
    end
    if not prev then return "" end
    local ScopeResolver = require("koassistant.request.scope_resolver")
    local before, after = prev:match("[^\n]*$") or "", nxt:match("^[^\n]*") or ""
    if eff == "sentence" then
        before = sentenceStart(before)
        after = ScopeResolver.limitAfter(after, "sentence") or after
    end
    if not (before .. after):find("%S") then return "" end
    local half = math.floor((limit() - #sel) / 2)
    if half < 0 then half = 0 end
    if #before > half then before = "\u{2026}" .. ScopeResolver.utf8Tail(before, half) end
    if #after > half then after = ScopeResolver.utf8Head(after, half) .. "\u{2026}" end
    return before .. ">>>" .. sel .. "<<<" .. after
end

--- Where the words were selected, for the model (English, untranslated, as
--- the X-Ray chat's framing is). `no_book` = the window belongs to no book.
function WindowChat.where(wc, no_book)
    local kind = known(wc and wc.kind)
    local of_book = no_book and "" or " of this book"
    if kind == "footnote" then
        return "a footnote or note popup" .. of_book
    elseif kind == "dictionary" then
        -- the dictionary's own name says what the entry is (a plugin that
        -- shows its content through KOReader's lookup names its source there)
        local from = (wc.title and wc.title ~= "") and string.format(' in "%s"', wc.title) or ""
        if wc.word and wc.word ~= "" then
            return string.format('a dictionary entry for "%s"%s', wc.word, from)
        end
        return "a dictionary entry" .. from
    elseif kind == "wikipedia" then
        if wc.word and wc.word ~= "" then
            return string.format('the Wikipedia article "%s"', wc.word)
        end
        return "a Wikipedia article"
    elseif kind == "chat" then
        return "a chat with an AI assistant" .. (no_book and "" or " about this book")
    elseif kind == "saved_result" then
        if wc.title and wc.title ~= "" then
            return string.format('a saved AI-generated result ("%s")%s', wc.title, no_book and "" or " about this book")
        end
        return "a saved AI-generated result" .. (no_book and "" or " about this book")
    elseif kind == "xray" then
        local entry = wc.entry
        if type(entry) == "table" and entry.name then
            return string.format('the X-Ray entry for "%s" (%s)%s', entry.name, entry.category or "entry",
                entry.elsewhere and ", carried from another book's X-Ray" or of_book)
        end
        return "an entry of the X-Ray" .. of_book
    end
    if wc and wc.title and wc.title ~= "" then
        return string.format('a text window ("%s")', wc.title)
    end
    return "a text window"
end

-- What the text of such a window is, said once more where it matters
local function nature(kind)
    if kind == "xray" or kind == "saved_result" then
        return " It is AI-generated analysis, not text from the book itself."
    elseif kind == "chat" then
        return " It may be the assistant's own earlier answer, not text from the book itself."
    end
    return ""
end

--- The note a request carries before the selected text: where the words were
--- selected and, with `context`, the window's text they stand in.
--- @param wc table
--- @param context string|nil WindowChat.contextText's ("" or nil = the note alone)
--- @param no_book boolean|nil
--- @return string
function WindowChat.prefix(wc, context, no_book)
    local kind = known(wc and wc.kind)
    local note = "(Note: The reader selected the text below in " .. WindowChat.where(wc, no_book) .. "."
        .. nature(kind) .. ")"
    if type(context) == "string" and context ~= "" then
        note = note .. "\n\nThe text it stands in, for context"
            .. (context:find(">>>", 1, true) and " (the selection is marked >>>like this<<<)" or "")
            .. ":\n" .. context
    end
    return note
end

--- The mark a chat started from a window carries on its record
--- (`launched_from`). An X-Ray entry's stays "xray_chat": the X-Ray browser's
--- X-Ray chats row counts it.
function WindowChat.launchedFrom(wc)
    if type(wc) ~= "table" or wc.kind == "xray" then return "xray_chat" end
    return "window:" .. known(wc.kind)
end

--- The window kind a chat's mark names, nil for any other chat
function WindowChat.kindOf(launched_from)
    if type(launched_from) ~= "string" then return nil end
    local kind = launched_from:match("^window:(.+)$")
    return kind and KIND_SET[kind] and kind or nil
end

--- A short name of the window kind, for the reader (a chat list's label, the
--- input window's title, the context chip's rows)
function WindowChat.kindLabel(kind)
    if kind == "footnote" then return _("Footnote")
    elseif kind == "dictionary" then return _("Dictionary")
    elseif kind == "wikipedia" then return _("Wikipedia")
    elseif kind == "chat" then return _("Chat")
    elseif kind == "saved_result" then return _("Saved result")
    elseif kind == "xray" then return _("X-Ray")
    end
    return _("Text window")
end

--- The label a chat list puts before the title of a chat started from a
--- window ("Footnote · …"); nil for any other chat
function WindowChat.listLabel(launched_from)
    local kind = WindowChat.kindOf(launched_from)
    return kind and WindowChat.kindLabel(kind) or nil
end

--- The input window's title
function WindowChat.dialogTitle(wc)
    local kind = known(wc and wc.kind)
    if kind == "xray" then return _("KOAssistant: X-Ray Chat") end
    return T(_("KOAssistant: %1"), WindowChat.kindLabel(kind))
end

--- Where a chat was started, when that is not over its own book's page (the
--- maintainer, 2026-12-04: "a local, debug tag sort of thing, about which
--- document was open when these things happen ... same if you are in file
--- browser"): the book that was open ({ title, author, file }), or
--- { place = "file_browser" } when none was; nil for a chat started over its
--- own book. It goes on the chat's record as `launch_context`, the field a
--- general chat always had for the book it was started beside; a metadata
--- export prints a title where there is one, and no screen reads it yet.
--- @param document_path string|nil the chat's own book (nil = it has none)
function WindowChat.launchContext(document_path)
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and type(ReaderUI) == "table" and ReaderUI.instance or nil
    local file = reader and reader.document and reader.document.file or nil
    if not file then
        if not document_path then return nil end
        return { place = "file_browser" }
    end
    if file == document_path then return nil end
    local props = reader.doc_props
    local author = props and props.authors
    if type(author) == "string" and author:find("\n") then author = author:gsub("\n", ", ") end
    return { title = props and (props.display_title or props.title) or nil, author = author, file = file }
end

--- The row that sends the whole text along, named by what the window shows
function WindowChat.wholeLabel(kind)
    if kind == "footnote" then return _("Whole footnote")
    elseif kind == "dictionary" or kind == "xray" then return _("Whole entry")
    elseif kind == "wikipedia" then return _("Whole article text shown")
    end
    return _("Whole text")
end

--- The same row for this window: a long text says how long it is, since it
--- all goes along
function WindowChat.wholeRow(wc)
    local label = WindowChat.wholeLabel(known(wc and wc.kind))
    if WindowChat.isShort(wc) then return label end
    local n = tostring(WindowChat.size(wc))
    -- (digits in threes)
    local grouped = n:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return T(_("%1 (%2 characters)"), label, grouped)
end

--- A mode's name, for the settings row and the chip's rows
function WindowChat.modeLabel(mode, kind)
    if mode == "none" then return _("Nothing")
    elseif mode == "sentence" then return _("Sentence")
    elseif mode == "paragraph" then return _("Paragraph")
    elseif mode == "whole" then return WindowChat.wholeLabel(kind)
    end
    return _("Whole text when short, else the paragraph")
end

--- The reader's default for a new chat or run (Settings → Highlight Settings)
function WindowChat.defaultMode(features)
    local mode = features and features.window_selection_context
    for _i, m in ipairs(WindowChat.MODES) do
        if m == mode then return mode end
    end
    return WindowChat.DEFAULT_MODE
end

--- The kinds of the reader's data the window's text was made from, as a
--- plain list (what a request that takes that text along is judged by)
function WindowChat.kinds(wc)
    local out = {}
    for _i, kind in ipairs(type(wc) == "table" and type(wc.kinds) == "table" and wc.kinds or {}) do
        if type(kind) == "string" then out[#out + 1] = kind end
    end
    return out
end

--- Whether the window's text may go to this provider without a question:
--- every kind it was made from is allowed (the book's values, the provider's
--- column, an allowance given in this chat). A window whose text was made
--- from none of the reader's data (a dictionary entry, a Wikipedia article)
--- always may.
--- @return boolean allowed, string|nil the first kind that is not, string|nil its state
function WindowChat.contextAllowed(wc, features, provider, path, ui)
    local kinds = WindowChat.kinds(wc)
    if #kinds == 0 then return true end
    local Gates = require("koassistant.request.privacy_gates")
    local ctx = Gates.context(features or {}, provider, { path = path, ui = ui })
    for _i, kind in ipairs(kinds) do
        local state = Gates.resolve(kind, ctx)
        if state ~= "allow" then return false, kind, state end
    end
    return true
end

--- What a request from this configuration carries before its selected text:
--- the note, with the window's text where the mode asks for it AND it may go
--- to this provider. Nothing for a configuration that is no window's.
--- @param features table the run's own features (reads _window_chat)
--- @param provider string|nil where the request goes
--- @param path string|nil the window's book (nil = none)
--- @param ui table|nil
--- @return string|nil prefix
--- @return table kinds the kinds that went along with the window's text ({} when none did)
function WindowChat.requestPrefix(features, provider, path, ui)
    local wc = features and features._window_chat
    if type(wc) ~= "table" then return nil, {} end
    local context = WindowChat.contextText(wc)
    local sent = {}
    if context ~= "" then
        if WindowChat.contextAllowed(wc, features, provider, path, ui) then
            sent = WindowChat.kinds(wc)
        else
            context = ""
        end
    end
    return WindowChat.prefix(wc, context, path == nil), sent
end

--- Whether an action's run takes the note at all: a translation and a
--- dictionary-shaped answer are about the words alone (their prompts have a
--- place of their own for context, and a note before the text is one more
--- thing to translate).
function WindowChat.takesNote(action)
    if type(action) ~= "table" then return false end
    if action.id == "translate" or action.translate_view then return false end
    if action.compact_view or action.dictionary_view then return false end
    if action.local_handler then return false end
    return true
end

--- The description a run's configuration carries: the window's own plus the
--- selection and the mode. A copy: the window's table is the window's.
function WindowChat.describe(window, sel, mode)
    local wc = {}
    for k, v in pairs(type(window) == "table" and window or {}) do wc[k] = v end
    wc.kind = known(wc.kind)
    -- the text itself, read now: the description outlives the window
    wc.text = WindowChat.textOf(window)
    wc.sel = sel
    wc.mode = mode or WindowChat.DEFAULT_MODE
    return wc
end

--- The context chip of the input window, for a chat about text selected in a
--- window: how much of the window's text goes along. A tap opens the choices.
--- @param cfg table the chat's own configuration
--- @param o table { plugin, ui, path, emoji, refresh }
--- @return table { text, callback, hold_callback } | nil
function WindowChat.chip(cfg, o)
    local wc = cfg and cfg.features and cfg.features._window_chat
    if type(wc) ~= "table" or WindowChat.textOf(wc) == "" then return nil end
    local on = WindowChat.contextText(wc) ~= ""
        and WindowChat.contextAllowed(wc, cfg.features, cfg.provider, o.path, o.ui)
    local label
    if on then
        label = o.emoji and "\u{1F3AF} 1" or T(_("Ctx (%1)"), 1)
    else
        label = o.emoji and ("\u{1F3AF} " .. _("OFF")) or _("Ctx off")
    end
    local function pick() WindowChat.pickContext(cfg, o) end
    return { text = label, callback = pick, hold_callback = pick }
end

--- The chip's choices: nothing, the sentence, the paragraph, the whole text.
--- A pick whose text needs the reader's yes for this provider asks first.
function WindowChat.pickContext(cfg, o)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local features = cfg.features
    local wc = features._window_chat
    local kind = known(wc.kind)
    local current = WindowChat.effectiveMode(wc)
    local allowed = WindowChat.contextAllowed(wc, features, cfg.provider, o.path, o.ui)
    if not allowed then current = "none" end
    local dialog
    local function done()
        if o.refresh then o.refresh() end
    end
    local function set(mode)
        UIManager:close(dialog)
        if mode == "none" then
            wc.mode = "none"
            done()
            return
        end
        local function apply()
            wc.mode = mode
            done()
        end
        if WindowChat.contextAllowed(wc, features, cfg.provider, o.path, o.ui) then
            apply()
            return
        end
        -- the window's text was made from something of the reader's that is
        -- not allowed for this provider yet: asked for now, where it was picked
        local kinds = {}
        for _i, k in ipairs(WindowChat.kinds(wc)) do kinds[#kinds + 1] = { kind = k, required = true } end
        local line = T(_("the text of this window (%1)"), WindowChat.kindLabel(kind))
        local amounts = {}
        for _i, k in ipairs(WindowChat.kinds(wc)) do amounts[k] = line end
        if kind == "xray" then
            -- (the X-Ray chat's own words for the same text)
            amounts.book_text = _("this X-Ray entry, built from the book's text")
            amounts.annotations = _("this X-Ray entry, built with your notes")
        end
        require("koassistant.ui.data_access").withAccess(o.plugin, nil, {
            features = features, provider = cfg.provider, path = o.path, ui = o.ui,
            kinds = kinds, action_name = _("Chat about this"), amounts = amounts,
            on_cancel = done,
        }, apply)
    end
    local rows = {}
    local function row(mode, text, enabled)
        rows[#rows + 1] = { {
            text = ((mode == current) and "\u{25CF} " or "\u{25CB} ") .. text,
            enabled = enabled ~= false,
            callback = function() set(mode) end,
        } }
    end
    row("whole", WindowChat.wholeRow(wc))
    local located = WindowChat.locate(WindowChat.textOf(wc), wc.sel or "") ~= nil
    row("paragraph", _("Paragraph"), located)
    row("sentence", _("Sentence"), located)
    row("none", _("Nothing"))
    rows[#rows + 1] = { { text = _("Close"), callback = function() UIManager:close(dialog) end } }
    dialog = ButtonDialog:new{
        title = _("Text sent along from this window (for this chat)"),
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- "Chat about this…": the input window on the selection, as the X-Ray
--- chat's opens on an entry. The chat is the window's book's (B829), its
--- action list the X-Ray Chat list, its request says where the words were
--- selected, and the window's text goes along as the reader's default says.
--- Nothing is asked to open it: text that needs the reader's yes stays out
--- until it is picked in the context chip.
--- @param text string the selected words
--- @param o table { ui, plugin, configuration, document_path, window }
function WindowChat.start(text, o)
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local Dialogs = require("koassistant.ui.dialogs")
    local cfg = ChatGPTViewer.selectionRunConfig(o.plugin, o.configuration)
    local features = cfg.features
    local owner = ChatGPTViewer.selectionOwner(o.document_path)
    ChatGPTViewer.applySelectionOwner(cfg, owner)
    -- a selection of a window: never a passage of the open book
    features._non_document_selection = true
    features.selection_data = nil
    features.is_book_context = nil
    features.is_library_context = nil
    features.is_general_context = nil
    features.book_metadata = nil
    local wc = WindowChat.describe(o.window, text, WindowChat.defaultMode(features))
    features._window_chat = wc
    -- the pseudo-context the X-Ray chat made: its own action list, no saved
    -- results row, no book scope
    features._xray_chat_context = true
    features._hide_artifacts = true
    features._xray_chat_highlights = nil
    -- The dialog's own book: the window's, named as a chat about a book that
    -- need not be open names it; the open reader only where the window's book
    -- IS the open one
    local ui = o.ui
    local open_file = ui and ui.document and ui.document.file or nil
    if owner.book and owner.book ~= open_file then
        if not (features.book_metadata and features.book_metadata.file == owner.book) then
            local title, authors
            local ok = pcall(function()
                title, authors = require("koassistant.books.book_groups").displayProps(owner.book, ui)
            end)
            features.book_metadata = { file = owner.book, title = ok and title or nil, author = ok and authors or nil }
        end
        ui = nil
    elseif owner.store then
        -- a general or a library chat's window: no book at all
        ui = nil
    end
    if not ui or not ui.document then
        features._exclude_action_flags = { "use_book_text", "use_annotations" }
    end
    local path = owner.book or nil
    features._xray_context_prefix = WindowChat.requestPrefix(features, cfg.provider, path, o.ui)
    Dialogs.showChatGPTDialog(ui, text, cfg, nil, o.plugin)
end

return WindowChat
