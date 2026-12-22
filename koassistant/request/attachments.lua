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
  { type = "notebook"|"artifact"|"chat"|"file"|"note",
    label = <UI label for the manage list>,
    text  = <already budget-truncated content>,
    note  = <truncation note string or nil>,
    name/title/filename/book_title = per-type framing fields }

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

function Attachments.count()
    return #staged
end

--- Whether an entry of this type is staged (the Send's data question asks
--- for the notebook kind when one is).
function Attachments.hasType(kind)
    for _idx, e in ipairs(staged) do
        if e.type == kind then return true end
    end
    return false
end

function Attachments.add(entry)
    if entry then table.insert(staged, entry) end
end

function Attachments.remove(idx)
    table.remove(staged, idx)
end

function Attachments.clear()
    if #staged > 0 then staged = {} end
end

--- Whether an action takes no attachments (D12, B395 slice 5): one that
--- writes an artifact (one on part of the work too), and the dictionary and
--- translate family, whose answers are no chat about the attachment.
--- Attachments ride a freeform Send and plain actions only. Pure.
function Attachments.skippedBy(action)
    return type(action) == "table" and (action.use_response_caching or action.cache_as_xray
        or action.cache_as_analyze or action.cache_as_summary or action.dictionary_view
        or action.translate_view or action.compact_view
        or require("koassistant.request.run_options").savesPart(action)) and true or false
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
--- receive highlights. Any other text passes through unchanged.
function Attachments.xrayChatTextFor(text, features, provider)
    local hl = features and features._xray_chat_highlights
    if type(text) ~= "string" or type(hl) ~= "table" or type(hl.block) ~= "string"
            or hl.block == "" then
        return text
    end
    -- the chat's allowance (the question's Allow once) is bound to its book
    local book_path = features.book_metadata and features.book_metadata.file
    if Attachments.highlightsAllowed(features, provider, hl.override, book_path) then return text end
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

--- The staged list minus notebook entries this provider may not receive. A
--- notebook is checked when it is staged, against the dialog's provider; a run
--- option or the Quick preset's model can send the request to another provider
--- (B345). Tells the reader when one is left out.
--- @return table|nil the list to send (nil when empty)
function Attachments.forProvider(list, features, provider, ui)
    if not list then return nil end
    local out, dropped, dropped_artifacts = {}, 0, 0
    for _idx, e in ipairs(list) do
        if e.type == "notebook" and not Attachments.notebookAllowed(features, provider,
                Attachments.notebookOverrideFor(e.path, ui), e.path) then
            dropped = dropped + 1
        elseif e.type == "artifact" and not Attachments.artifactAllowed(features, provider, e, ui) then
            -- stored material follows its stamps at every send (B395 slice 5)
            dropped_artifacts = dropped_artifacts + 1
        else
            out[#out + 1] = e
        end
    end
    if dropped > 0 or dropped_artifacts > 0 then
        require("koassistant.core.logger").warn("KOAssistant: attachment left out: not allowed for", provider,
            "notebook", dropped, "artifacts", dropped_artifacts)
        local UIManager = require("ui/uimanager")
        UIManager:show(require("ui/widget/notification"):new{
            text = dropped > 0 and _("Your notebook was left out: it is not allowed for this provider.")
                or _("An attached artifact was left out: what it was built from is not allowed for this provider."),
            timeout = 3,
        })
    end
    if #out == 0 then return nil end
    return out
end

-- --------------------------------------------------------------- builders ---

--- Notebook (this book). Privacy: caller must have checked
--- enable_notebook_sharing == true OR trusted provider (same gate as
--- use_notebook) — this builder only loads and shapes.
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
                local okr, rendered = pcall(XrayParser.renderToMarkdown,
                    parsed, book_title or "", progress)
                if okr and rendered then result = rendered end
            end
        end
    end
    return result
end

--- Saved artifact (per-action cache, doc cache, section entry, AI Wiki).
--- The entry carries its book and its stamps (B395 slice 5): the Attach pick
--- asks for the kinds it was built from, and the send re-judges them for the
--- provider the request goes to (forProvider).
function Attachments.makeArtifact(name, key, data, book_title, section_type, book_path)
    if Attachments.isQuizKey(key, section_type) then
        return nil, _("Quiz artifacts can't be attached (they are stored as quiz data, not text).")
    end
    local content = Attachments.artifactText(key, data, book_title)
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

--- Whether an attached artifact may go to this provider: every kind it was
--- built from, for its own book (the book's value, the run's allowance, the
--- column). The same rule as the artifact chat's.
function Attachments.artifactAllowed(features, provider, entry, ui)
    local Gates = require("koassistant.request.privacy_gates")
    local kinds = Gates.stampedList(entry or {})
    if #kinds == 0 then return true end
    local ctx = Gates.context(features, provider, { path = entry.path, ui = ui })
    for _idx, kind in ipairs(kinds) do
        if not Gates.allows(kind, ctx) then return false end
    end
    return true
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

local function frameHeader(entry)
    if entry.type == "notebook" then
        return "[Attached: the reader's own notebook for this book]"
    elseif entry.type == "artifact" then
        local h = string.format('[Attached: a saved AI artifact — "%s"', entry.name or "Artifact")
        if entry.book_title and entry.book_title ~= "" then
            h = h .. string.format(' (about "%s")', entry.book_title)
        end
        return h .. "]"
    elseif entry.type == "chat" then
        local h = string.format(
            '[Attached: an earlier conversation between the reader and the assistant — "%s"',
            entry.title or "Untitled")
        if entry.book_title and entry.book_title ~= "" then
            h = h .. string.format(' (about "%s")', entry.book_title)
        end
        return h .. "]"
    elseif entry.type == "file" then
        return string.format("[Attached file: %s]", entry.filename or "file")
    end
    return "[Note from the reader]"
end

--- Build the is_context wire message from a staged list. One framed section
--- per attachment (attach_plan.md §4). Returns nil when there is nothing.
function Attachments.buildMessage(list)
    if type(list) ~= "table" or #list == 0 then return nil end
    local sections = {}
    for _idx, entry in ipairs(list) do
        local parts = { frameHeader(entry), entry.text }
        if entry.note then table.insert(parts, entry.note) end
        table.insert(sections, table.concat(parts, "\n"))
    end
    return table.concat(sections, "\n\n")
end

return Attachments
