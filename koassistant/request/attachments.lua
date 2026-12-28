--[[--
Attach chip engine (attach_plan.md v1): staging list helpers, per-type char
budgets with honest truncation notes, and the framed wire message.

Staged entries live MODULE-RESIDENT (dialog lifetime — cleared on fresh dialog
open, survives refresh via the _session_keep_scope marker, same lifetime rules
as the Scope chip). Deliberately NOT on configuration.features like the other
session transients: configuration.features shares identity with the persisted
settings table (main.lua updateConfigFromSettings assigns it by reference), so
any saveSetting("features")+flush while attachments are staged would write up
to ~150KB of private notebook/chat text into settings on disk. A require()'d
module table gives the same shared-state semantics with zero flush exposure.
Entry shape:
  { type = "notebook"|"artifact"|"xray_entries"|"book_text"|"chat"|"file"|"note"|"picture",
    label = <UI label for the manage list>,
    text  = <already budget-truncated content; a picture has none>,
    note  = <truncation note string or nil>,
    record = <a picture's record (pictures.lua)>, path = <the book it is of>,
    kind, amount, what, about, pick, cut = <a part of the open book's text (makeBookText)>,
    once = <the provider it was allowed for this once, where the request's own
           allowance is another book's (allowPictures, allowedOnce)>,
    names = <X-Ray entries: the names the reader picked>, entries = <how many
           entries those are>, sources = <the other books they hold something of>,
    name/title/filename/book_title = per-type framing fields }

A picture made from a chat window (Generate Image, B965) takes what is staged
along (take) and keeps it as a list of its own: the functions that change a
list take that list as their last argument.

Wire framing is deliberately untranslated (model-facing prose, same convention
as "[Context]" / section labels in message_builder). UI strings are translated.
]]

local _ = require("koassistant.core.gettext")

local Attachments = {}

-- Per-type char budgets (attach_plan.md §4: notebook/artifact generous, chats
-- tighter). Notes/typed input capped defensively.
Attachments.BUDGETS = {
    notebook = 30000,
    artifact = 30000,
    chat = 15000,
    file = 30000,
    note = 8000,
}

-- X-Ray entries in one attachment, at most (a picture's prompt takes five)
Attachments.XRAY_ENTRIES_MAX = 10

-- UTF-8 safety: don't cut inside a multi-byte sequence (the shared boundary trims).
local ScopeResolver = require("koassistant.request.scope_resolver")
local utf8TrimTail = ScopeResolver.utf8TrimTail
local utf8TrimHead = ScopeResolver.utf8TrimHead

--- Truncate text to a budget. keep = "head" (default) keeps the beginning,
--- "tail" keeps the end (notebook/chat: recent material matters more).
--- total_override: real source size when `text` is itself a partial read
--- (makeFile reads only budget+1 bytes) so the note reports honest numbers.
--- @return string text, string|nil note (wire-facing truncation note)
function Attachments.truncate(text, budget, keep, total_override)
    if type(text) ~= "string" then return "", nil end
    if #text <= budget then return text, nil end
    local total = total_override or #text
    local out, note
    if keep == "tail" then
        out = utf8TrimHead(text:sub(total - budget + 1))
        -- Start at the next line break when one is near, so we don't open mid-line
        local nl = out:find("\n", 1, true)
        if nl and nl < 200 then out = out:sub(nl + 1) end
        note = string.format(
            "[Attachment truncated: showing the most recent %d of %d characters]",
            #out, total)
    else
        out = utf8TrimTail(text:sub(1, budget))
        -- End at the previous line break when one is near, so we don't cut mid-line
        local last_nl = out:match("()\n[^\n]*$")
        if last_nl and (#out - last_nl) < 200 then out = out:sub(1, last_nl - 1) end
        note = string.format(
            "[Attachment truncated: showing the first %d of %d characters]",
            #out, total)
    end
    return out, note
end

-- ---------------------------------------------------------------- staging ---

-- Module-resident staging list (see header for why NOT features-resident).
-- require() caching makes this the same shared state everywhere, matching the
-- shared module-level `configuration` semantics the chips already rely on.
local staged = {}

function Attachments.getList()
    return #staged > 0 and staged or nil
end

function Attachments.count(list)
    return #(list or staged)
end

--- What is staged, handed to the one who takes it along: nothing stays for a
--- later reply (a picture's run, which reads it at its own time).
--- @return table list  (empty when nothing was staged)
function Attachments.take()
    local list = staged
    staged = {}
    return list
end

--- What a list holds, by the names its manage list shows.
--- @return string  "" when it is empty
function Attachments.labels(list)
    local names = {}
    for _idx, e in ipairs(list or staged) do names[#names + 1] = e.label or "" end
    return table.concat(names, ", ")
end

--- Whether an entry of this type is staged.
function Attachments.hasType(kind)
    for _idx, e in ipairs(staged) do
        if e.type == kind then return true end
    end
    return false
end

--- The pictures of a list of attachments (nil = the staged ones), as a
--- message carries them: MessageHistory:addUserMessage's third argument.
--- @return table|nil records  nil when there are none
function Attachments.pictures(list)
    local records = {}
    for _idx, e in ipairs(list or staged) do
        if e.type == "picture" then records[#records + 1] = e.record end
    end
    return #records > 0 and records or nil
end

function Attachments.add(entry, list)
    if entry then table.insert(list or staged, entry) end
end

function Attachments.remove(idx, list)
    table.remove(list or staged, idx)
end

--- The X-Ray entries attached from this book (one attachment holds them all).
--- @param path string  the book
--- @return table|nil entry
function Attachments.xrayEntries(path, list)
    for _idx, e in ipairs(list or staged) do
        if e.type == "xray_entries" and e.path == path then return e end
    end
end

--- The part of this book's text that is attached (one at a time).
--- @param path string  the book
--- @return table|nil entry
function Attachments.bookText(path)
    for _idx, e in ipairs(staged) do
        if e.type == "book_text" and e.path == path then return e end
    end
end

--- Another pick of the same thing: the new entry where the old one stood.
--- @param old table|nil  nil = nothing attached yet
--- @param entry table|nil  nil = nothing picked any more
function Attachments.replace(old, entry, list)
    for i, e in ipairs(list or staged) do
        if e == old then
            Attachments.remove(i, list)
            if entry then table.insert(list or staged, i, entry) end
            return
        end
    end
    Attachments.add(entry, list)
end

function Attachments.clear(list)
    if list then
        for i = #list, 1, -1 do list[i] = nil end
    elseif #staged > 0 then
        staged = {}
    end
end

--- An Allow once given for an attachment of another book than the request's
--- (DataAccess.attachedToAsk): kept on the entry, for the provider the
--- question named, since a request's own record holds one book's.
--- @param granted table|nil  DataAccess.withAccess's answer
--- @param provider string|nil  the one it was asked for
function Attachments.allowedOnce(entry, granted, provider)
    if type(entry) == "table" and type(granted) == "table" and granted.once then entry.once = provider end
    return entry
end

--- Whether an action takes no attachments (D12, B395 slice 5): one that
--- writes an artifact (one on part of the work too), a dictionary action and
--- the translate family, whose answers are no chat about the attachment.
--- Attachments ride a freeform Send and plain actions only. Pure.
function Attachments.skippedBy(action)
    return type(action) == "table" and (action.use_response_caching or action.cache_as_xray
        or action.cache_as_analyze or action.cache_as_summary
        or action.dictionary_action or action.translate_view
        or require("koassistant.request.run_options").savesPart(action)) and true or false
end

--- What a run started from a window takes along: what is staged there, for an
--- action that takes attachments (features._attachments_active: the window's
--- word that something is). nil = nothing.
function Attachments.forRun(action, features)
    if not (features and features._attachments_active) or Attachments.skippedBy(action) then return nil end
    return Attachments.getList()
end

--- B525: an action that skips the staged attachments drops them, so they
--- never ride the first reply of its result's chat. Returns how many it
--- dropped (0 when the action takes them, or none were staged).
function Attachments.dropFor(action)
    if not Attachments.skippedBy(action) or #staged == 0 then return 0 end
    local n = #staged
    staged = {}
    return n
end

--- The trusted-provider check, the gates module's (one copy).
function Attachments.isTrustedProvider(features, provider)
    return require("koassistant.request.privacy_gates").isTrusted(features, provider)
end

--- The notebook's consent for the provider a request goes to (the use_notebook
--- gate, attach_plan.md §4): the book's own value wins in both directions
--- (Never beats trusted), then the run's allowance (the question's Allow once,
--- on this config, for `path`), then notebook sharing or a trusted provider.
function Attachments.notebookAllowed(features, provider, book_override, path)
    local Gates = require("koassistant.request.privacy_gates")
    local book
    if book_override ~= nil then book = { notebook = book_override } end
    return Gates.allows("notebook",
        { features = features, provider = provider, book = book, once = Gates.onceFor(features, path) })
end

--- The highlights' consent for the provider a request goes to (the
--- use_highlights gate): the book's own value wins in both directions (Never
--- beats trusted), then the run's allowance for `path`, then highlights or
--- annotations sharing, or a trusted provider. Same rule as the extractor's.
function Attachments.highlightsAllowed(features, provider, book_override, path)
    local Gates = require("koassistant.request.privacy_gates")
    local book
    if book_override ~= nil then book = { highlights = book_override } end
    return Gates.allows("highlights",
        { features = features, provider = provider, book = book, once = Gates.onceFor(features, path) })
end

--- The X-Ray chat's text for the provider it goes to (B396 d). Its "Your
--- highlights" block is judged when the entry page is built, against the
--- global provider; the chat's Send, an action or a run option can send it
--- to another provider. features._xray_chat_highlights = { block, override }
--- (koassistant/xray/xray_browser.lua, chatAboutItem) names the block appended at
--- the end of the entry text; it is cut here when this provider may not
--- receive highlights. What other books of the group added to the entry goes
--- by their own Never, at this send too (B1027: features._xray_chat_made, the
--- same opener's). Any other text passes through unchanged.
--- @param provider string|table where it goes, or a list of everybody it
---   reaches (a picture's prompt writer and its image provider)
function Attachments.xrayChatTextFor(text, features, provider, ui)
    if type(features) ~= "table" or type(text) ~= "string" then return text end
    -- the chat's allowance (the question's Allow once) is bound to its book
    local book_path = features.book_metadata and features.book_metadata.file
    text = require("koassistant.request.privacy_gates").sendable(text, features._xray_chat_made, features, provider,
        { path = book_path, ui = ui })
    local hl = features._xray_chat_highlights
    if type(hl) ~= "table" or type(hl.block) ~= "string" or hl.block == "" then return text end
    local allowed = true
    for _idx, to in ipairs(type(provider) == "table" and provider or { provider or "" }) do
        allowed = allowed and Attachments.highlightsAllowed(features, to, hl.override, book_path)
    end
    if allowed then return text end
    if #text >= #hl.block and text:sub(-#hl.block) == hl.block then
        return text:sub(1, #text - #hl.block)
    end
    return text
end

--- A book's notebook privacy override (nil = follow the global setting).
function Attachments.notebookOverrideFor(path, ui)
    if not path then return nil end
    local ok, ds = pcall(function()
        return require("koassistant.storage.doc_settings").resolve(path, ui)
    end)
    if not (ok and ds) then return nil end
    return require("koassistant.books.book_settings").effectivePrivacyOverrides(ds).notebook
end

--- Whether one attachment may go to this provider: THE judge of every send.
--- What holds nothing of the reader's data by its stamps (a chat, a file, a
--- note: picking it is the consent) always may.
function Attachments.entryAllowed(entry, features, provider, ui)
    if entry.type == "notebook" then
        local override = Attachments.notebookOverrideFor(entry.path, ui)
        if entry.once ~= nil and entry.once == provider then return override ~= false end
        return Attachments.notebookAllowed(features, provider, override, entry.path)
    elseif entry.type == "artifact" or entry.type == "xray_entries" then
        -- stored material follows its stamps at every send (B395 slice 5)
        return Attachments.artifactAllowed(features, provider, entry, ui)
    elseif entry.type == "picture" then
        return Attachments.pictureAllowed(features, provider, entry, ui)
    elseif entry.type == "book_text" then
        return Attachments.bookTextAllowed(features, provider, entry, ui)
    end
    return true
end

--- What of a list has to be asked about before it goes to these providers: a
--- pick under Attach asks nothing, the send does (B1025).
--- @param list table|nil
--- @param features table  the request's, with what was allowed on it
--- @param providers table  everybody who gets it
--- @param path string|nil  the book the request is about
--- @return table own  the entries of that book, for the request's own question
--- @return table others  { { path, entries }, ... }: the other books', each
---   asked about by itself (its own settings decide, and an Allow once on a
---   request holds one book's)
function Attachments.toAsk(list, features, providers, path, ui)
    local own, others, by_book = {}, {}, {}
    for _idx, e in ipairs(list or {}) do
        local allowed = true
        for _p, provider in ipairs(providers) do
            allowed = allowed and Attachments.entryAllowed(e, features, provider, ui)
        end
        if not allowed and e.path == path then
            own[#own + 1] = e
        elseif not allowed then
            local key = e.path or ""
            if not by_book[key] then
                by_book[key] = { path = e.path, entries = {} }
                others[#others + 1] = by_book[key]
            end
            table.insert(by_book[key].entries, e)
        end
    end
    return own, others
end

--- An entry as these providers may read it: a whole X-Ray without what a book
--- of the group on Never gave to it (B1027), anything else as it is.
--- @param providers table everybody it goes to (a chat's provider; for a
---   picture the prompt writer's and the image provider's)
function Attachments.withoutHeld(entry, features, providers, ui)
    if not entry.made then return entry end
    local held = require("koassistant.request.privacy_gates").heldBack(entry.made.books, features, providers, ui)
    if not next(held) then return entry end
    local copy = {}
    for k, v in pairs(entry) do copy[k] = v end
    copy.text, copy.note = Attachments.truncate(entry.made.without(held), Attachments.BUDGETS.artifact, "head")
    return copy
end

--- The staged list minus the entries this provider may not receive: what the
--- question before the send did not settle (a value set to Never meanwhile, a
--- run option's or the Quick preset's model at another provider, B345). Tells
--- the reader when one is left out.
--- @return table|nil the list to send (nil when empty)
function Attachments.forProvider(list, features, provider, ui)
    if not list then return nil end
    local out, dropped = {}, {}
    for _idx, e in ipairs(list) do
        if Attachments.entryAllowed(e, features, provider, ui) then
            out[#out + 1] = Attachments.withoutHeld(e, features, { provider }, ui)
        else
            dropped[e.type] = (dropped[e.type] or 0) + 1
        end
    end
    if next(dropped) then
        local kinds = {}
        for kind, n in pairs(dropped) do kinds[#kinds + 1] = kind .. " " .. n end
        table.sort(kinds)
        require("koassistant.core.logger").warn("KOAssistant: attachment left out: not allowed for", provider,
            table.concat(kinds, ", "))
        local text
        if dropped.book_text then
            text = _("The book text was left out: it is not allowed for this provider.")
        elseif dropped.notebook then
            text = _("Your notebook was left out: it is not allowed for this provider.")
        elseif dropped.picture then
            text = _("The image was left out: the text around what you tap is not allowed for this provider.")
        elseif dropped.xray_entries then
            text = _("The X-Ray entries were left out: what they were built from is not allowed for this provider.")
        else
            text = _("An attached artifact was left out: what it was built from is not allowed for this provider.")
        end
        require("ui/uimanager"):show(require("ui/widget/notification"):new{ text = text, timeout = 3 })
    end
    if #out == 0 then return nil end
    return out
end

-- --------------------------------------------------------------- builders ---

--- Notebook (this book). This builder only loads and shapes: the send asks
--- for it (toAsk) and judges it (forProvider).
function Attachments.makeNotebook(document_path)
    local ok, Notebook = pcall(require, "koassistant.chat.notebook")
    if not ok then return nil, _("Notebook module unavailable.") end
    local content = Notebook.readForRequest(document_path)
    if not content or content:gsub("%s", "") == "" then
        return nil, _("No notebook for this book yet.")
    end
    local text, note = Attachments.truncate(content, Attachments.BUDGETS.notebook, "tail")
    return {
        type = "notebook",
        label = _("Notebook (this book)"),
        text = text,
        note = note,
        -- The book, for the send-time consent check (forProvider)
        path = document_path,
    }
end

--- Quiz artifacts are stored as machine JSON — refuse them honestly instead
--- of attaching garbage. Authoritative identifiers come from ActionCache
--- (ARTIFACT_KEYS entry "quiz", SECTION_PREFIXES.quiz "quiz_section:");
--- literals kept as fallback so the module stays loadable standalone.
function Attachments.isQuizKey(key, section_type)
    local k = tostring(key or "")
    if tostring(section_type or "") == "quiz" or k == "quiz" then return true end
    local quiz_prefix = "quiz_section:"
    local okc, ActionCache = pcall(require, "koassistant.artifacts.action_cache")
    if okc and ActionCache.SECTION_PREFIXES and ActionCache.SECTION_PREFIXES.quiz then
        quiz_prefix = ActionCache.SECTION_PREFIXES.quiz
    end
    return k:sub(1, #quiz_prefix) == quiz_prefix
end

--- Resolve a cache entry's attachable text. X-Ray JSON is rendered to
--- markdown (same as the viewer) so the model gets prose, not raw JSON.
--- @return string|nil text
--- @return table|nil made  an X-Ray's: XrayParser.fullText's
function Attachments.artifactText(key, data, book_title)
    local result = data and data.result
    if type(result) ~= "string" or result == "" then return nil end
    local k = tostring(key or "")
    local is_xray = k == "_xray_cache" or k:find("_xray_section:", 1, true) == 1
    if is_xray then
        local ok, XrayParser = pcall(require, "koassistant.xray.xray_parser")
        if ok and XrayParser.isJSON(result) then
            local parsed = XrayParser.parse(result)
            if parsed and not parsed.error then
                local progress = data.full_document and "Complete"
                    or (data.progress_decimal
                        and (math.floor(data.progress_decimal * 100 + 0.5) .. "%"))
                    or ""
                local okr, made = pcall(XrayParser.fullText, parsed, book_title or "", progress)
                if okr and made then return made.text, made end
            end
        end
    end
    return result
end

--- Saved artifact (per-action cache, doc cache, section entry, AI Wiki).
--- The entry carries its book and its stamps (B395 slice 5): the send asks for
--- the kinds it was built from (toAsk) and judges them for the provider the
--- request goes to (forProvider).
function Attachments.makeArtifact(name, key, data, book_title, section_type, book_path)
    if Attachments.isQuizKey(key, section_type) then
        return nil, _("Quiz artifacts can't be attached (they are stored as quiz data, not text).")
    end
    local content, made = Attachments.artifactText(key, data, book_title)
    if not content then return nil, _("This artifact has no attachable text.") end
    local display_name = name or _("Artifact")
    local text, note = Attachments.truncate(content, Attachments.BUDGETS.artifact, "head")
    return {
        type = "artifact",
        name = display_name,
        book_title = book_title,
        label = display_name,
        text = text,
        note = note,
        -- an X-Ray's: what other books of the group gave to it (withoutHeld)
        made = made and next(made.books) and made or nil,
        path = book_path,
        used_book_text = data and data.used_book_text,
        used_highlights = data and data.used_highlights,
        used_annotations = data and data.used_annotations,
        used_notebook = data and data.used_notebook,
    }
end

--- Pinned artifact (user-curated chat response). A pin made since B395
--- slice 5 carries the kinds its chat's context carried; an older pin of a
--- book chat counts as built from text (the stamps' rule), one of a general
--- or library chat sent nothing of the book.
function Attachments.makePinned(pin)
    local content = pin and pin.result
    if type(content) ~= "string" or content == "" then
        return nil, _("This artifact has no attachable text.")
    end
    local name = pin.name or pin.action_text or _("Pinned artifact")
    local text, note = Attachments.truncate(content, Attachments.BUDGETS.artifact, "head")
    local used_book_text = pin.used_book_text
    if used_book_text == nil and pin.context_type ~= nil and pin.context_type ~= "book" then
        used_book_text = false
    end
    return {
        type = "artifact",
        name = name,
        book_title = pin.book_title,
        label = name,
        text = text,
        note = note,
        path = pin.document_path,
        used_book_text = used_book_text,
        used_highlights = pin.used_highlights,
        used_annotations = pin.used_annotations,
        used_notebook = pin.used_notebook,
    }
end

--- Entries of a book's X-Ray, picked one by one (B546): each as its own page
--- gives it (what a chat about that entry sends), under the X-Ray's stamps.
--- @param names table  the names the reader picked, in that order
--- @param data table  the X-Ray they were picked from (ImageGenerator.pictureXray's)
--- @param xray table  the X-Ray's cache entry: its stamps, how far it reaches
--- @param path string  the book
--- @return table|nil entry  nil when none of them is there
function Attachments.makeXrayEntries(names, data, xray, path)
    local XrayParser = require("koassistant.xray.xray_parser")
    local PromptWriter = require("koassistant.images.prompt_writer")
    local found = PromptWriter.pickedIn(names, data)
    if #found == 0 then return nil end
    local blocks, sources = { require("koassistant.ui.window_chat").XRAY_IS }, {}
    -- (as the entries are called: a name that is none any more is left out,
    -- and two entries can share one, a person and a place)
    local kept, seen = {}, {}
    for i, f in ipairs(found) do
        local material = PromptWriter.entryMaterial(f.item, f.key)
        if not seen[material.name:lower()] then
            seen[material.name:lower()] = true
            kept[#kept + 1] = material.name
        end
        local what = material.type
        if material.carried then
            -- (its book is not named: Book info may be off)
            what = what .. ", carried from another book's X-Ray"
            if type(f.item.file) == "string" then sources[f.item.file] = true end
        end
        -- (what an earlier book added to an entry of this one)
        XrayParser.lineBooks(f.item, sources)
        blocks[#blocks + 1] = string.format("Entry %d (%s):\n%s", i, what,
            (XrayParser.formatItemDetail(f.item, f.key):gsub("%s+$", "")))
    end
    local text, note = Attachments.truncate(table.concat(blocks, "\n\n"), Attachments.BUDGETS.artifact, "head")
    local shown = table.concat(kept, ", ")
    if #shown > 40 then shown = utf8TrimTail(shown:sub(1, 40)) .. "…" end
    return {
        type = "xray_entries",
        label = require("ffi/util").template(_("X-Ray entries: %1"), shown),
        names = kept,
        entries = #found,
        reach = not xray.full_document and xray.progress_decimal or nil,
        text = text,
        note = note,
        path = path,
        -- the other books they hold something of: a Never there holds here
        sources = sources,
        used_book_text = xray.used_book_text,
        used_highlights = xray.used_highlights,
        used_annotations = xray.used_annotations,
        used_notebook = xray.used_notebook,
    }
end

-- What the reader allowed for this entry alone, as the gates read an allowance
-- (a request's own record holds one book's: a second book's replaces it)
local function ownOnce(ctx, entry, provider, kinds)
    if entry.once == nil or entry.once ~= provider then return end
    local once = {}
    for kind, v in pairs(ctx.once or {}) do once[kind] = v end
    for _idx, kind in ipairs(kinds) do once[kind] = true end
    ctx.once = once
end

--- Whether an attached artifact, or X-Ray entries, may go to this provider:
--- every kind it was built from, for its own book (the book's value, the run's
--- allowance or the one given for it alone, the column). The same rule as the
--- artifact chat's. What entries hold of another book of the group (carried
--- over from it, or a line it added) goes by that book's Never too.
function Attachments.artifactAllowed(features, provider, entry, ui)
    local Gates = require("koassistant.request.privacy_gates")
    for file in pairs(entry.sources or {}) do
        if not Gates.usable("book_text", Gates.context(features, provider, { path = file, ui = ui })) then return false end
    end
    local kinds = Gates.stampedList(entry)
    if #kinds == 0 then return true end
    local ctx = Gates.context(features, provider, { path = entry.path, ui = ui })
    ownOnce(ctx, entry, provider, kinds)
    for _idx, kind in ipairs(kinds) do
        if not Gates.allows(kind, ctx) then return false end
    end
    return true
end

--- A picture of a page, or of a part of one (B085: Select from Page Image). The
--- picture itself stays with pictures.lua; only its record is staged. It is a
--- piece of the page, so it goes by the reader's setting for the text around
--- what they tap, asked where it is sent (never at this pick) and judged once
--- more for the provider a send goes to (forProvider).
--- @param record table  Pictures.add's
--- @param label string  what the reader calls it ("Picture: part of page 12")
--- @param book_path string|nil  the book it is of
function Attachments.makePicture(record, label, book_path)
    return { type = "picture", label = label, record = record, path = book_path }
end

--- Whether an attached picture may go to this provider: its own book's rule,
--- and an Allow once the reader gave for it in a chat that is not about that
--- book (allowPictures).
function Attachments.pictureAllowed(features, provider, entry, ui)
    local Gates = require("koassistant.request.privacy_gates")
    local ctx = Gates.context(features, provider, { path = entry.path, ui = ui })
    ownOnce(ctx, entry, provider, { "nearby_text" })
    return Gates.allows("nearby_text", ctx)
end

--- A part of the open book's text, read when it was picked (BookPart.attach):
--- the whole of what the reader's own text limits let through, never cut to a
--- budget of the ones above.
--- @param pick table  the pick (book_part.lua), for the list's mark
--- @param block table  BookPart.read's
--- @param opts table  { path = the book, name = what the list calls the pick,
---   amount = the question's words for it, about = the line that names the
---   book, where the chat is not about it }
function Attachments.makeBookText(pick, block, opts)
    return {
        type = "book_text",
        label = require("ffi/util").template(_("Book text: %1"), opts.name),
        text = block.text,
        -- (the message's own label without its colon: "[Attached: the whole text of the work]")
        what = (block.label:gsub(":$", ""):gsub("^%u", string.lower)),
        kind = block.kind, amount = opts.amount, about = opts.about,
        pick = pick, path = opts.path,
        cut = block.cut, cut_from = block.cut_from, cut_to = block.cut_to, reach = block.reach,
    }
end

--- Whether an attached part of a book's text may go to this provider: that
--- book's rule for the kind it is, and an Allow once given for it alone.
function Attachments.bookTextAllowed(features, provider, entry, ui)
    local Gates = require("koassistant.request.privacy_gates")
    local ctx = Gates.context(features, provider, { path = entry.path, ui = ui })
    ownOnce(ctx, entry, provider, { entry.kind })
    return Gates.allows(entry.kind, ctx)
end

--- The same for every staged picture (true when none is staged).
function Attachments.picturesAllowed(features, provider, ui)
    for _idx, e in ipairs(staged) do
        if e.type == "picture" and not Attachments.pictureAllowed(features, provider, e, ui) then return false end
    end
    return true
end

--- The staged pictures may go to this provider, this once.
function Attachments.allowPictures(provider)
    for _idx, e in ipairs(staged) do
        if e.type == "picture" then e.once = provider end
    end
end

--- The kinds of the reader's data a list of attachments holds, for the record
--- of the chat they go to.
--- @return table kinds  (empty when there are none)
function Attachments.kindsOf(list)
    local Gates = require("koassistant.request.privacy_gates")
    local kinds = {}
    for _idx, e in ipairs(list or {}) do
        if e.type == "notebook" then
            kinds[#kinds + 1] = "notebook"
        elseif e.type == "picture" then
            kinds[#kinds + 1] = "nearby_text"
        elseif e.type == "book_text" then
            kinds[#kinds + 1] = e.kind
        elseif e.type == "artifact" or e.type == "xray_entries" then
            for _k, kind in ipairs(Gates.stampedList(e)) do kinds[#kinds + 1] = kind end
        end
    end
    return kinds
end

--- Saved chat: formatted as visible turns only (is_context messages are the
--- plugin's own context dumps — skipping them is what makes chats attachable
--- at a sane size). Tail-kept on truncation: later turns carry the conclusions.
function Attachments.makeChat(chat, doc_title)
    if not chat or type(chat.messages) ~= "table" then
        return nil, _("This chat has no messages.")
    end
    local turns = {}
    for _idx, msg in ipairs(chat.messages) do
        if not msg.is_context and msg.content and msg.content ~= "" then
            local role = msg.role == "assistant" and "Assistant" or "Reader"
            table.insert(turns, role .. ": " .. msg.content)
        end
    end
    if #turns == 0 then return nil, _("This chat has no messages.") end
    local content = table.concat(turns, "\n\n")
    local title = chat.title or _("Untitled chat")
    local text, note = Attachments.truncate(content, Attachments.BUDGETS.chat, "tail")
    return {
        type = "chat",
        title = title,
        book_title = doc_title,
        label = title,
        text = text,
        note = note,
    }
end

--- Text file (.txt/.md). Reads only budget+1 bytes — attaching from a huge
--- file must not stall an e-ink device.
function Attachments.makeFile(path)
    if type(path) ~= "string" or path == "" then return nil, _("No file selected.") end
    local f = io.open(path, "rb")
    if not f then return nil, _("Couldn't read the file.") end
    local total = f:seek("end") or 0
    f:seek("set", 0)
    local budget = Attachments.BUDGETS.file
    local data = f:read(budget + 1) or ""
    f:close()
    -- a UTF-8 byte order mark is not content
    if data:sub(1, 3) == "\239\187\191" then data = data:sub(4) end
    if data:gsub("%s", "") == "" then return nil, _("The file is empty.") end
    -- Pass the real file size — truncate() only saw the budget+1-byte window
    local text, note = Attachments.truncate(data, budget, "head",
        total > #data and total or nil)
    -- Text only (the sweep of 2026-11-06): a Latin-1 or UTF-16 file would
    -- reach the model repaired byte by byte, as mojibake or nothing
    if text:find("%z") or ScopeResolver.utf8FirstBad(text) then
        return nil, _("This file is not UTF-8 text.")
    end
    local filename = path:match("([^/]+)$") or path
    return {
        type = "file",
        filename = filename,
        label = filename,
        text = text,
        note = note,
    }
end

--- Free-text note (2026-07-17): typed session context. No privacy gate —
--- typing it is the consent.
function Attachments.makeNote(note_text)
    if type(note_text) ~= "string" or note_text:gsub("%s", "") == "" then
        return nil, _("Type a note first.")
    end
    local text, note = Attachments.truncate(note_text, Attachments.BUDGETS.note, "head")
    local label = text:match("[^\n]+") or _("Note")
    if #label > 40 then label = utf8TrimTail(label:sub(1, 40)) .. "…" end
    return {
        type = "note",
        label = label,
        text = text,
        note = note,
    }
end

-- ------------------------------------------------------- previous results ---

--- Whether a saved chat is a run of this action (ref #97). A chat keeps the
--- id of the action that started it beside the action's name, and the id
--- decides: a renamed action keeps its runs, and another action of the same
--- name has its own. The name decides for a chat from before the id was
--- kept, and for one whose id is only a place in custom_actions.lua
--- (ActionService.isFilePlace: that id comes to mean another action).
--- @param chat table a saved chat's record
--- @param action_text string the action's display text (= chat.prompt_action)
--- @param action_id string|nil the action's id (= chat.action_id)
function Attachments.isRunOf(chat, action_text, action_id)
    if type(chat) ~= "table" then return false end
    local kept = chat.action_id
    if type(kept) == "string" and kept ~= ""
            and not require("koassistant.prompts.action_service").isFilePlace(kept) then
        return kept == action_id
    end
    return type(action_text) == "string" and action_text ~= ""
        and chat.prompt_action == action_text
end

--- Action-scoped history stopgap (action_history_plan.md v0.5): build the
--- {previous_results} block for an action from its own recent saved runs.
--- Pure: takes the already-loaded chat list (ChatHistoryManager:getGeneralChats
--- order — newest first), the action's display text and its id; which chats
--- are the action's own is isRunOf's rule. Keeps only
--- assistant turns (never earlier context blocks or user questions). Output
--- runs oldest→newest with tail-keep truncation, so the newest run survives.
--- @param chats table array of chat entries, newest first
--- @param action_text string the action's display text (= chat.prompt_action)
--- @param max_runs number how many recent runs to include
--- @param action_id string|nil the action's id (= chat.action_id)
--- @return string|nil block text, nil when there are no usable previous runs
function Attachments.buildPreviousResults(chats, action_text, max_runs, action_id)
    if type(chats) ~= "table" or type(action_text) ~= "string"
            or action_text == "" then
        return nil
    end
    max_runs = max_runs or 3
    local runs = {}
    for _idx, chat in ipairs(chats) do
        if #runs >= max_runs then break end
        if Attachments.isRunOf(chat, action_text, action_id)
                and type(chat.messages) == "table" then
            local replies = {}
            for _midx, msg in ipairs(chat.messages) do
                if msg.role == "assistant" and not msg.is_context
                        and type(msg.content) == "string" and msg.content ~= "" then
                    table.insert(replies, msg.content)
                end
            end
            if #replies > 0 then
                local header = type(chat.timestamp) == "number"
                    and os.date("Result from %Y-%m-%d:", chat.timestamp)
                    or "Earlier result:"
                table.insert(runs, header .. "\n" .. table.concat(replies, "\n\n"))
            end
        end
    end
    if #runs == 0 then return nil end
    -- Reverse to oldest→newest so tail-keep truncation drops the oldest first
    local ordered = {}
    for i = #runs, 1, -1 do
        table.insert(ordered, runs[i])
    end
    local text, note = Attachments.truncate(
        table.concat(ordered, "\n\n---\n\n"), Attachments.BUDGETS.chat, "tail")
    if note then
        text = "[Older results truncated]\n" .. text
    end
    return text
end

-- ------------------------------------------------------------------- wire ---

--- What an attachment is, in words for the model; a note and a picture have
--- their own (nil).
function Attachments.whatItIs(entry)
    local what, about
    if entry.type == "notebook" then
        what = "the reader's own notebook for this work"
    elseif entry.type == "artifact" then
        what, about = string.format('a saved AI artifact — "%s"', entry.name or "Artifact"), entry.book_title
    elseif entry.type == "xray_entries" then
        what = entry.entries == 1 and "an entry of this work's X-Ray"
            or string.format("%d entries of this work's X-Ray", entry.entries)
        if entry.reach then what = what .. string.format(", built at %d%% reading progress", math.floor(entry.reach * 100 + 0.5)) end
    elseif entry.type == "chat" then
        what = string.format('an earlier conversation between the reader and the assistant — "%s"',
            entry.title or "Untitled")
        about = entry.book_title
    elseif entry.type == "book_text" then
        what = entry.what
    elseif entry.type == "file" then
        what = entry.filename or "file"
    end
    if what and about and about ~= "" then what = what .. string.format(' (about "%s")', about) end
    return what
end

local function frameHeader(entry)
    local what = Attachments.whatItIs(entry)
    if not what then return "[Note from the reader]" end
    return entry.type == "file" and "[Attached file: " .. what .. "]" or "[Attached: " .. what .. "]"
end

--- Build the is_context wire message from a staged list. One framed section
--- per attachment (attach_plan.md §4). Returns nil when there is nothing.
--- @return string|nil text
--- @return table|nil pictures  the records of the pictures it speaks of, which
---   go beside it (MessageHistory:addUserMessage's third argument)
--- @return table|nil kinds  the kinds of the reader's data it holds, for the
---   chat's record
function Attachments.buildMessage(list)
    if type(list) ~= "table" or #list == 0 then return nil end
    local sections = {}
    for _idx, entry in ipairs(list) do
        local parts
        if entry.type == "picture" then
            parts = { require("koassistant.request.pictures").attachedNote(entry.record) }
        else
            parts = { frameHeader(entry), entry.text }
            if entry.type == "book_text" and entry.about then table.insert(parts, 2, entry.about) end
        end
        if entry.note then table.insert(parts, entry.note) end
        table.insert(sections, table.concat(parts, "\n"))
    end
    return table.concat(sections, "\n\n"), Attachments.pictures(list), Attachments.kindsOf(list)
end

-- What a chat says above its answers of a text that was cut (BookPart.tellChat)
local CUT_NOTE = { "book_text_truncated", "book_text_coverage_start", "book_text_coverage_end" }

--- What goes along with a message, put into its chat as a message of its own:
--- every send does it here. With a part of the book's text among it the chat
--- says above its answers which part the AI read, where a limit cut it; and a
--- part the reader said yes to past their place takes the spoiler reminder off
--- that one request, in a chat about that book.
--- @param history table  the chat's MessageHistory
--- @param list table|nil  forProvider's
--- @param features table  the ones the request goes out with
--- @param path string|nil  the book the chat is about
--- @return table|nil kinds  what of the reader's data it holds, for the chat's
---   record; nil when nothing goes along
function Attachments.addTo(history, list, features, path)
    local text, pictures, kinds = Attachments.buildMessage(list)
    if not text then return nil end
    local along = { list = list, said = {} }
    for _idx, field in ipairs(CUT_NOTE) do along.said[field] = history[field] end
    history:addUserMessage(text, true, pictures)
    along.message = history:getLastMessage()
    history._along = along
    for _idx, e in ipairs(list) do
        if e.type == "book_text" then
            require("koassistant.ui.book_part").tellChat(history, e)
            if e.pick.spoiler_consented and e.path == path then features._spoiler_scope_consent = true end
        end
    end
    return kinds
end

--- A reply that brought no answer gives back what went along with it, as it
--- gives back the typed words (B618): out of the chat, where every later reply
--- would carry it with no sign of it on the screen, and attached once more, so
--- that it goes out again or is taken off. The question itself has been taken
--- out of the chat by then.
--- @param history table|nil  the chat's MessageHistory
function Attachments.takeBack(history)
    local along = history and history._along
    if not along then return end
    history._along = nil
    if history:getLastMessage() ~= along.message then return end
    history:removeLastUserMessage()
    for _idx, field in ipairs(CUT_NOTE) do history[field] = along.said[field] end
    for i, entry in ipairs(along.list) do table.insert(staged, i, entry) end
end

return Attachments
