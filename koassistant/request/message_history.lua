local ModelConstraints = require("koassistant.request.model_constraints")
local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
local DebugUtils = require("koassistant.core.debug_utils")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local MessageHistory = {}

-- Message roles
MessageHistory.ROLES = {
    SYSTEM = "system",
    USER = "user",
    ASSISTANT = "assistant"
}

-- What was looked up in the open text for an answer (B1073), by its message. Later requests of
-- the chat get it back (wireMessages), so that "say that again, shorter" needs no new search.
-- In memory alone, and never a field of the message: a message is saved with its chat as it
-- is, and this is the text of the book. A chat read back from the history looks up again.
-- { text, whole = it is all there is to read (a short text, handed over at the first lookup) }
local looked_up = setmetatable({}, { __mode = "k" })

-- A text of the book that goes along with a chat and is not saved with it (B1072), by the
-- message that stands for it: the chats of a book are one file, written whole at every save.
-- In memory alone too: a chat read back from the history has the message, a line that says
-- what was there.
local unsaved = setmetatable({}, { __mode = "k" })

-- How far the document goes that a message brought from its start on, by the message
-- (bringsText). A chat that holds all there is to read has nothing to look up. In memory
-- alone: of a chat read back from the history it is not known.
local brought = setmetatable({}, { __mode = "k" })

-- What goes back in one request, the newest answers' first (bytes; a search's own bundle is
-- capped in book_tool_runner.lua). A text given whole is not counted: it stands once in a
-- chat, and the questions after it are asked about it. Over this the oldest go until half of
-- it is left: a provider that has kept a request's start reads the next one back only up to
-- the first that is gone, and with one gone at every message it is paid for each time (B1154).
MessageHistory.PASSAGES_BUDGET = 64000

-- Debug truncation settings for chat view (smaller than terminal for readability)
local DEBUG_MAX_CONTENT = 5000  -- Total chars to show in debug
local DEBUG_EDGE_SIZE = 2000   -- Chars to show from each end

--- Truncate long text for debug display
--- Uses shared DebugUtils for consistent truncation format across all contexts
--- @param text string The text to truncate
--- @return string Truncated text with notice, or original if short enough
local function truncateForDebug(text)
    return DebugUtils.truncate(text, DEBUG_MAX_CONTENT, DEBUG_EDGE_SIZE)
end

function MessageHistory:new(system_prompt, prompt_action, action_id)
    local history = {
        messages = {},
        model = nil,  -- Will be set after first response
        chat_id = nil, -- Chat ID for existing chats (present = saved on disk)
        -- One id per conversation from the FIRST message (B285 / #107): the
        -- save sites adopt it as the chat id, and providers that route a
        -- conversation to one server get it (OpenCode's required
        -- x-opencode-session, OpenRouter session_id, OpenAI prompt_cache_key).
        -- Same shape as ChatHistoryManager:generateChatId on purpose.
        conversation_id = os.time() .. "_" .. math.random(100000, 999999),
        prompt_action = prompt_action, -- Store the action/prompt type for naming
        -- The id of the action that started the chat, kept on its record
        -- beside the name: a name can change and two actions can share one
        -- (ref #97). nil for a typed chat.
        action_id = action_id,
        launch_context = nil, -- For general chats launched from within a book
        created_at = os.time(), -- When this chat session began
    }
    
    if system_prompt then
        table.insert(history.messages, {
            role = self.ROLES.SYSTEM,
            content = system_prompt
        })
    end
    
    setmetatable(history, self)
    self.__index = self
    return history
end

--- @param content string
--- @param is_context boolean|nil
--- @param pictures table|nil  the records of the pictures that go with it
---        (koassistant/request/pictures.lua: Pictures.add)
function MessageHistory:addUserMessage(content, is_context, pictures)
    if type(pictures) ~= "table" or #pictures == 0 then
        pictures = nil
    elseif type(content) ~= "string" or not content:match("%S") then
        -- every body builder leaves out a message without text
        content = require("koassistant.request.pictures").WORDLESS
    end
    table.insert(self.messages, {
        role = self.ROLES.USER,
        content = content,
        is_context = is_context or false,
        pictures = pictures,
    })
    return #self.messages
end

--- A text that every request of this chat sends and no saved chat holds.
--- @param note string  what the chat keeps in its place
--- @param text string
function MessageHistory:addUnsavedText(note, text)
    self:addUserMessage(note, true)
    unsaved[self:getLastMessage()] = text
end

--- The newest message brought all of a document up to a page.
--- @param reach table|nil  ContextExtractor.reachOf's (nil: it brought no such text)
function MessageHistory:bringsText(reach)
    if reach then brought[self:getLastMessage()] = reach end
end

--- The page up to which messages hold all of a document's text, as it is laid out now; nil
--- where they do not, or where the pages have changed since.
--- @param messages table  a chat's own, or those a request takes along
--- @param file string
--- @param pages number  how many the document has now
--- @return number|nil
function MessageHistory.textUpTo(messages, file, pages)
    local page
    for _idx, message in ipairs(messages or {}) do
        local reach = brought[message]
        if reach and reach.file == file and reach.pages == pages then page = math.max(page or 0, reach.page) end
    end
    return page
end

--- The model an answer's own record names, and its provider. A record made
--- where no model had been picked says "default": no name.
local function recorded(msg)
    local info = type(msg._debug_info) == "table" and msg._debug_info or {}
    local model, provider = info.model, info.provider
    if type(model) ~= "string" or model == "" or model == "default" then model = nil end
    if type(provider) ~= "string" or provider == "" or provider == "unknown" then provider = nil end
    return model, provider
end

--- The models that wrote a chat's answers, the newest answer's first. Every
--- answer keeps a record of its own request beside its text (`_debug_info`),
--- so nothing else is stored for this. An answer without one, or whose record
--- names no model, was written by the chat's own model (`model`: the one on
--- the chat's record), unless a record names that one too: then the chat went
--- on with another model since, and which one it was before is not known.
--- Pure.
--- @param messages table the chat's messages
--- @param model string|nil the model on the chat's record
--- @return table { { model = string|nil (not known), provider = string|nil, answers = number }, ... }
--- @return table the entry of each answer, by the answer's place in `messages`
function MessageHistory.modelsUsed(messages, model)
    messages = messages or {}
    if model == "" or model == "default" then model = nil end
    local models, wrote, by_key, named = {}, {}, {}, false
    for _idx, msg in ipairs(messages) do
        if model and msg.role == MessageHistory.ROLES.ASSISTANT and recorded(msg) == model then named = true end
    end
    for i = #messages, 1, -1 do
        local msg = messages[i]
        if msg.role == MessageHistory.ROLES.ASSISTANT and not msg.is_context then
            local name, provider = recorded(msg)
            if not name and not (named and provider) then name = model end
            local key = (name or "") .. "\n" .. (provider or "")
            local entry = by_key[key]
            if not entry and not provider then
                -- (nothing says who served it: the same model's entry takes it)
                for _idx, other in ipairs(models) do
                    if other.model == name then entry = other break end
                end
            end
            if not entry then
                entry = { model = name, provider = provider, answers = 0 }
                models[#models + 1], by_key[key] = entry, entry
            end
            entry.answers = entry.answers + 1
            wrote[i] = entry
        end
    end
    return models, wrote
end

--- Their names for a line of text, each once: without the date some ids end
--- in. A model that is not known is named by `unknown`.
--- @param models table what modelsUsed returns
--- @param unknown string|nil
--- @return table
function MessageHistory.modelNames(models, unknown)
    local names, seen = {}, {}
    for _idx, entry in ipairs(models) do
        local name = MessageHistory.shortModelName(entry.model) or unknown or _("default model")
        if not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return names
end

--- @param model string|nil
--- @return string|nil
function MessageHistory.shortModelName(model)
    return model and (model:gsub("%-20%d%d%d%d%d%d$", "")) or nil
end

--- The messages a chat's window shows: what was typed and what was answered,
--- without the ones that carry the context (createResultText).
--- @param messages table|nil
--- @return table
function MessageHistory.shown(messages)
    local shown = {}
    for i = 2, #(messages or {}) do
        if not messages[i].is_context then shown[#shown + 1] = messages[i] end
    end
    return shown
end

--- How many they are.
--- @param messages table|nil
--- @return number
function MessageHistory.shownCount(messages)
    return #MessageHistory.shown(messages)
end

function MessageHistory:addAssistantMessage(content, model, reasoning, debug_info, web_search_used)
    if model and self.model and self.model ~= model then
        -- The chat's record names one model, the newest answer's. An answer
        -- that leans on it for its name (modelsUsed) is given it before the
        -- record names another.
        local _models, wrote = MessageHistory.modelsUsed(self.messages, self.model)
        for i, entry in pairs(wrote) do
            local msg = self.messages[i]
            if entry.model and not recorded(msg) then
                msg._debug_info = type(msg._debug_info) == "table" and msg._debug_info or {}
                msg._debug_info.model = entry.model
            end
        end
    end
    local message = {
        role = self.ROLES.ASSISTANT,
        content = content
    }
    -- Store reasoning if provided (for models with visible thinking)
    -- A string (the text), true (streamed, not captured) or the table marker
    -- ({ _requested = true, ... }); never a decoded JSON null, a function
    -- sentinel the saved chats file cannot hold (sweep 2026-11-06)
    if reasoning ~= nil and type(reasoning) ~= "function" then
        message.reasoning = reasoning
    end
    -- Store response provenance. The 5th arg is either the legacy boolean (web search
    -- used, no details) or a provenance table:
    --   { web_search = true|nil, sources = {{url,title},...}, queries = {...},
    --     book_tools = { lookups = N, trace = {...}, passages = what was found, as text,
    --       whole_text = it is all of the readable text } }
    -- Detail fields persist with the chat and feed the "Show Sources" viewer.
    if type(web_search_used) == "table" then
        local prov = web_search_used
        if prov.web_search then
            message.web_search_used = true
            if type(prov.sources) == "table" and #prov.sources > 0 then
                message.web_search_sources = prov.sources
            end
            if type(prov.queries) == "table" and #prov.queries > 0 then
                message.web_search_queries = prov.queries
            end
        end
        if type(prov.book_tools) == "table" then
            message.book_tools_used = true
            message.book_lookups = prov.book_tools.lookups
            if type(prov.book_tools.trace) == "table" and #prov.book_tools.trace > 0 then
                message.book_tools_trace = prov.book_tools.trace
            end
            local passages = prov.book_tools.passages
            if type(passages) == "string" and passages ~= "" then
                looked_up[message] = { text = passages, whole = prov.book_tools.whole_text == true }
            end
        end
    elseif web_search_used then
        message.web_search_used = true
    end
    -- Store debug info for accurate historical display (NOT exported with chat)
    if debug_info then
        message._debug_info = debug_info
    end
    table.insert(self.messages, message)
    -- Answered: what went along with the question stays in the chat
    -- (Attachments.takeBack is for a reply that brought nothing)
    self._along = nil
    if model then
        self.model = model
    end
    return #self.messages
end

--- Remove the most recent message if it is a user turn. Reply seams call this to roll a
-- just-sent question back OUT of the history when the request fails or is cancelled —
-- otherwise the unanswered question silently rides into the NEXT request (bug: reply,
-- cancel mid-stream, reply again → the model answers both questions at once).
-- @return boolean true if a user message was removed
function MessageHistory:removeLastUserMessage()
    local last = self.messages[#self.messages]
    if last and last.role == self.ROLES.USER then
        table.remove(self.messages)
        return true
    end
    return false
end

function MessageHistory:getMessages()
    return self.messages
end

-- The messages without the shown copy of the first question. A chat opens with
-- its context message, which already holds what the reader typed (under "[User
-- Question]" or "[Additional user input]", or inside the prompt of an action with
-- {user_input}); once the answer is in, the same text is stored again as a
-- message of its own so the chat shows it. Sent too, every reply carried the
-- first question twice. The shape is exact: the context message first, any
-- attachment messages after it, the shown copy, then the answer. A chat whose
-- stored context is left out keeps its question.
local function withoutShownCopy(messages)
    local start = 1
    while type(messages[start]) == "table" and messages[start].role == MessageHistory.ROLES.SYSTEM do
        start = start + 1
    end
    local first = messages[start]
    if type(first) ~= "table" or first.role ~= MessageHistory.ROLES.USER
            or not first.is_context or type(first.content) ~= "string" then
        return messages
    end
    local at = start + 1
    while type(messages[at]) == "table" and messages[at].role == MessageHistory.ROLES.USER
            and messages[at].is_context do
        at = at + 1
    end
    local shown, answer = messages[at], messages[at + 1]
    if type(shown) ~= "table" or shown.role ~= MessageHistory.ROLES.USER or shown.is_context
            or type(shown.content) ~= "string" or shown.content == ""
            or type(answer) ~= "table" or answer.role ~= MessageHistory.ROLES.ASSISTANT
            or not first.content:find(shown.content, 1, true) then
        return messages
    end
    local out = {}
    for i, message in ipairs(messages) do
        if i ~= at then out[#out + 1] = message end
    end
    return out
end

-- The texts that are not saved with the chat, first in the request, and the lines that stand
-- for them left out. First, because a provider charges little for the start of a request it
-- has just read, and the next question about the same text, in another chat too, begins with
-- it (`stays`: what a provider's own mark for that goes by, cache_marks.lua, and its key, openai.lua).
-- @return table messages, number how many bytes they are
local function withUnsaved(messages)
    local texts, bytes, out = {}, 0, {}
    for _idx, message in ipairs(messages) do
        local text = unsaved[message]
        if text then
            texts[#texts + 1] = { role = MessageHistory.ROLES.USER, content = text, is_context = true, stays = true }
            bytes = bytes + #text
        else
            out[#out + 1] = message
        end
    end
    if #texts == 0 then return messages, 0 end
    local at = 1
    while out[at] and out[at].role == MessageHistory.ROLES.SYSTEM do at = at + 1 end
    for i, message in ipairs(texts) do table.insert(out, at + i - 1, message) end
    return out, bytes
end

--- A sum over the start of the text a request begins with, the same for every question about
--- that text. nil = it begins with no such text. Pure.
--- @param messages table a request's (wireMessages)
--- @return string|nil
function MessageHistory.textKey(messages)
    local first
    for _idx, message in ipairs(messages or {}) do
        if message.role ~= MessageHistory.ROLES.SYSTEM then
            first = message
            break
        end
    end
    if not (first and first.stays and type(first.content) == "string") then return nil end
    local sum = 0
    for i = 1, math.min(#first.content, 2000) do
        sum = (sum * 31 + first.content:byte(i)) % 2147483647
    end
    return string.format("text_%d", sum)
end

--- What a request belongs to, for a provider that keeps what it has read per key: such a text,
--- so that the next question about it, a chat of its own as often as not, finds it; else its
--- chat. nil = no conversation (a probe, a list of models).
--- @param messages table a request's (wireMessages)
--- @param conversation_id string|nil
--- @return string|nil
function MessageHistory.cacheKey(messages, conversation_id)
    return conversation_id and (MessageHistory.textKey(messages) or conversation_id)
end

-- What was looked up for the answers so far, each in front of its answer
local function withPassages(messages, fits)
    -- Told from the chat's start, so that the same ones stay out until the budget is full again
    local at, oldest, sum = {}, 1, 0
    for i, message in ipairs(messages) do
        local found = looked_up[message]
        if found and not found.whole then
            at[#at + 1] = i
            sum = sum + #found.text
            if sum > MessageHistory.PASSAGES_BUDGET then
                while sum > MessageHistory.PASSAGES_BUDGET / 2 and oldest < #at do
                    sum = sum - #looked_up[messages[at[oldest]]].text
                    oldest = oldest + 1
                end
            end
        end
    end
    local held, kept = 0, nil
    for i = #messages, 1, -1 do
        local found = looked_up[messages[i]]
        if found and (found.whole or i >= at[oldest]) and (not fits or fits(held + #found.text)) then
            held = held + #found.text
            kept = kept or {}
            kept[i] = found.text
        end
    end
    if not kept then return messages end
    local head = require("koassistant.prompts.templates").PASSAGES_HEAD
    local out = {}
    for i, message in ipairs(messages) do
        if kept[i] then
            out[#out + 1] = { role = MessageHistory.ROLES.USER, content = head .. "\n" .. kept[i], is_context = true }
        end
        out[#out + 1] = message
    end
    return out
end

--- The messages a request sends: the stored ones without the shown copy of the first
--- question, with the text that goes along unsaved, and with what was looked up in the text
--- for the answers so far. The stored ones are left as they are; the given table comes back
--- when there is nothing to do.
--- @param fits function|nil fits(bytes): whether the request takes so much beside the stored
---   messages
function MessageHistory.wireMessages(messages, fits)
    if type(messages) ~= "table" then return messages end
    local out, bytes = withUnsaved(withoutShownCopy(messages))
    local room = fits
    if fits and bytes > 0 then
        room = function(more) return fits(bytes + more) end
    end
    return withPassages(out, room)
end

--- An answer to be sent without what was looked up for it: a copy that has none. For a chat
--- that goes on without its stored context (DataAccess.sendableMessages).
function MessageHistory.withoutPassages(message)
    if type(message) ~= "table" or not looked_up[message] then return message end
    local copy = {}
    for k, v in pairs(message) do copy[k] = v end
    return copy
end

--- Whether this chat is about a picture (B085): the message it opened with
--- carries one. A picture attached to a chat rides in a message of its own,
--- never the first. Holds for a chat read back from the history too.
function MessageHistory:isAboutPicture()
    for _idx, message in ipairs(self.messages) do
        if message.role ~= self.ROLES.SYSTEM then
            return type(message.pictures) == "table" and #message.pictures > 0
        end
    end
    return false
end

-- The lines that name the pictures attached to a message (B085): they ride in
-- messages of their own before it, which the window does not show. The picture a
-- chat began with is named above the conversation, in the passage's place.
local function attachedPictures(messages, at)
    local lines = {}
    for i = at - 1, 1, -1 do
        local message, before = messages[i], messages[i - 1]
        if not message.is_context or not before or before.role == MessageHistory.ROLES.SYSTEM then break end
        for j = type(message.pictures) == "table" and #message.pictures or 0, 1, -1 do
            table.insert(lines, 1, require("koassistant.ui.picture_menu").label(message.pictures[j]) .. "\n\n")
        end
    end
    return table.concat(lines)
end

function MessageHistory:getLastMessage()
    if #self.messages > 0 then
        return self.messages[#self.messages]
    end
    return nil
end

function MessageHistory:getModel()
    return self.model
end

-- Count user messages (for determining if this is a multi-turn conversation)
-- Returns the number of user messages, excluding system messages
function MessageHistory:getUserTurnCount()
    local count = 0
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.USER then
            count = count + 1
        end
    end
    return count
end

-- Count assistant messages (responses) for scroll behavior
-- Returns the number of AI responses, used to determine if this is a follow-up
function MessageHistory:getAssistantTurnCount()
    local count = 0
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT then
            count = count + 1
        end
    end
    return count
end

-- Estimate total tokens in conversation (messages + system prompt)
-- Uses rough heuristic: 1 token ≈ 4 characters
-- @param system_text string Optional system prompt text to include
-- @return number Estimated token count
function MessageHistory:estimateTokens(system_text)
    local total_chars = 0
    for _idx, msg in ipairs(self.messages) do
        if msg.content then
            total_chars = total_chars + #(unsaved[msg] or msg.content)
        end
    end
    if system_text then
        total_chars = total_chars + #system_text
    end
    local Pictures = require("koassistant.request.pictures")
    local picture_tokens = 0
    for _idx, record in ipairs(Pictures.ofMessages(self.messages)) do
        picture_tokens = picture_tokens + Pictures.tokens(record)
    end
    return math.floor(total_chars / 4) + picture_tokens
end

-- Get all reasoning content from assistant messages (for "View Reasoning" feature)
-- Returns array of { index, reasoning, has_content } for messages with reasoning
function MessageHistory:getReasoningEntries()
    local entries = {}
    local msg_num = 0

    for i, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT and not msg.is_context then
            msg_num = msg_num + 1
            if msg.reasoning then
                local entry = {
                    index = i,
                    msg_num = msg_num,
                    has_content = type(msg.reasoning) == "string",
                    reasoning = msg.reasoning,
                }
                -- For OpenAI requested reasoning
                if type(msg.reasoning) == "table" and msg.reasoning._requested then
                    entry.requested_only = true
                    entry.effort = msg.reasoning.effort
                end
                table.insert(entries, entry)
            end
        end
    end

    return entries
end

-- Get response provenance from assistant messages (for the "Show Sources" viewer).
-- Returns array of { index, msg_num, web_search_used, sources, queries,
-- book_tools_used, lookups, trace } for messages with any provenance.
function MessageHistory:getProvenanceEntries()
    local entries = {}
    local msg_num = 0

    for i, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT and not msg.is_context then
            msg_num = msg_num + 1
            if msg.web_search_used or msg.book_tools_used then
                table.insert(entries, {
                    index = i,
                    msg_num = msg_num,
                    web_search_used = msg.web_search_used,
                    sources = msg.web_search_sources,
                    queries = msg.web_search_queries,
                    book_tools_used = msg.book_tools_used,
                    lookups = msg.book_lookups,
                    trace = msg.book_tools_trace,
                })
            end
        end
    end

    return entries
end

function MessageHistory:clear()
    -- Keep system message if it exists
    if self.messages[1] and self.messages[1].role == self.ROLES.SYSTEM then
        self.messages = {self.messages[1]}
    else
        self.messages = {}
    end
    return self
end

-- Create a new instance from saved messages
-- @param messages array The saved messages
-- @param model string The model name
-- @param chat_id string The chat ID
-- @param prompt_action string The action that created this chat
-- @param launch_context table Launch context for general chats from a book
-- @param chat_metadata table Additional chat-level metadata (cache info, truncation info)
function MessageHistory:fromSavedMessages(messages, model, chat_id, prompt_action, launch_context, chat_metadata)
    local history = self:new()

    -- Clear any default messages
    history.messages = {}

    -- Add all saved messages
    if messages and #messages > 0 then
        for _idx, msg in ipairs(messages) do
            table.insert(history.messages, msg)
        end
    end

    -- Set the model if provided
    if model then
        history.model = model
    end

    -- Set the chat ID if provided (a resumed chat keeps ONE id for life:
    -- the saved id is also its conversation id on the wire)
    if chat_id then
        history.chat_id = chat_id
        history.conversation_id = chat_id
    end

    -- Set the prompt action if provided
    if prompt_action then
        history.prompt_action = prompt_action
    end

    -- Set the launch context if provided (for general chats launched from a book)
    if launch_context then
        history.launch_context = launch_context
    end

    -- Restore chat-level metadata (cache info, truncation info)
    if chat_metadata then
        -- Cache continuation info (for "Updated from X% cache" notice)
        if chat_metadata.used_cache then
            history.used_cache = chat_metadata.used_cache
            history.cached_progress = chat_metadata.cached_progress
            history.cache_action_id = chat_metadata.cache_action_id
        end
        -- Book text truncation info
        if chat_metadata.book_text_truncated then
            history.book_text_truncated = chat_metadata.book_text_truncated
            history.book_text_coverage_start = chat_metadata.book_text_coverage_start
            history.book_text_coverage_end = chat_metadata.book_text_coverage_end
        end
        -- Unavailable data info
        if chat_metadata.unavailable_data then
            history.unavailable_data = chat_metadata.unavailable_data
        end
        -- Launch tag ("xray_chat" / "artifact") — kept across resume/re-save
        if chat_metadata.launched_from then
            history.launched_from = chat_metadata.launched_from
        end
        -- The action that started the chat, kept across resume/re-save
        if chat_metadata.action_id then
            history.action_id = chat_metadata.action_id
        end
    end

    return history
end

-- Get a title suggestion based on the first user message
function MessageHistory:getSuggestedTitle()
    -- Truncate and clean text for title use
    local function truncate(text, max)
        max = max or 40
        local clean = text:sub(1, max):gsub("\n", " "):gsub("^%s*(.-)%s*$", "%1")
        return #text > max and (clean .. "...") or clean
    end

    -- Build action prefix (e.g. "Explain - ")
    local action_prefix = ""
    if self.prompt_action then
        action_prefix = self.prompt_action .. " - "
    end

    -- Priority 1: Use stored source data (set at chat creation time)
    -- This avoids fragile regex extraction from message content, which breaks
    -- when templates embed {highlighted_text} directly (no "Selected text:" label)
    if self.prompt_action then
        -- Action chats: highlight is most identifying, then user's additional input
        if self.source_highlight and self.source_highlight ~= "" then
            return action_prefix .. truncate(self.source_highlight)
        end
        if self.source_input and self.source_input ~= "" then
            return action_prefix .. truncate(self.source_input)
        end
    else
        -- Send chats (no action): user question is most identifying, then highlight
        if self.source_input and self.source_input ~= "" then
            return truncate(self.source_input)
        end
        if self.source_highlight and self.source_highlight ~= "" then
            return truncate(self.source_highlight)
        end
    end

    -- Priority 2: Regex extraction from message content (legacy/continued chats)
    local highlighted_text = nil

    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.USER then
            -- Check if this is a consolidated message with sections
            if msg.content:match("%[Context%]") or msg.content:match("Highlighted text:") then
                local highlight_match = msg.content:match("Highlighted text:%s*\n?\"([^\"]+)\"")
                if not highlight_match then
                    highlight_match = msg.content:match("Selected text:%s*\n?\"([^\"]+)\"")
                end
                if highlight_match then
                    highlighted_text = highlight_match
                end
            end

            -- If we still don't have highlighted text, check for [Request] section
            if not highlighted_text and not msg.is_context then
                local request_match = msg.content:match("%[Request%]%s*\n([^\n]+)")
                if request_match then
                    return action_prefix .. truncate(request_match)
                end
            end
        end
    end

    if highlighted_text then
        return action_prefix .. truncate(highlighted_text)
    end

    -- Priority 3: First actual user message/question
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.USER and not msg.is_context then
            local content = msg.content
            local user_part = content:match("%[User Question%]%s*\n([^\n]+)") or
                            content:match("%[Additional user input%]%s*\n([^\n]+)") or
                            content

            local first_words = truncate(user_part)

            -- Don't return generic phrases
            if first_words ~= "I have a question for you." and first_words ~= "" then
                return action_prefix .. first_words
            end
        end
    end

    -- Ultimate fallback: just the action name (e.g. "Discussion Questions"), or "Chat"
    return self.prompt_action or "Chat"
end

--- Suggest a name for pinning the last AI response as an artifact.
--- Tries the first meaningful line of the response (better for pin naming),
--- then falls back to getSuggestedTitle().
function MessageHistory:getPinTitle()
    -- Try first meaningful line from last AI response
    for i = #self.messages, 1, -1 do
        if self.messages[i].role == self.ROLES.ASSISTANT then
            local content = self.messages[i].content or ""
            -- Find first non-empty line, strip markdown heading markers
            for line in content:gmatch("[^\n]+") do
                local clean = line:gsub("^#+%s*", ""):gsub("^%s+", ""):gsub("%s+$", "")
                -- Skip empty, very short, or markdown-only lines (e.g., "---", "***")
                if #clean > 3 and not clean:match("^[-*_=]+$") then
                    local max = 50
                    local action_prefix = self.prompt_action and (self.prompt_action .. " - ") or ""
                    if #clean > max then
                        clean = clean:sub(1, max) .. "..."
                    end
                    return action_prefix .. clean
                end
            end
            break
        end
    end
    return self:getSuggestedTitle()
end

function MessageHistory:createResultText(highlightedText, config)
    local result = {}

    -- Show cache notice if this response was generated from cached data
    -- This must be first so it appears at the top and persists through debug toggle
    if self.used_cache and self.cached_progress then
        table.insert(result, string.format("*Updated from %s cache*\n\n---\n\n", self.cached_progress))
    end

    -- Show book text truncation notice if extraction was limited
    -- Helps user understand why AI might not know about earlier content
    if self.book_text_truncated then
        local start_pct = self.book_text_coverage_start or 0
        local end_pct = self.book_text_coverage_end or 0
        table.insert(result, "*" .. T(_("The AI read part of this document: %1% to %2%. The rest was over a limit in Settings → Privacy & Data → Text Extraction."),
            start_pct, end_pct) .. "*\n\n---\n\n")
    end

    -- Show unavailable data notice if action requested data but didn't receive it
    if self.unavailable_data and #self.unavailable_data > 0 then
        local items = table.concat(self.unavailable_data, ", ")
        table.insert(result, "*" .. T(_("Response generated without: %1"), items) .. "*\n\n---\n\n")
    end

    -- Show launch context header if this is a general chat launched from a book
    if self.launch_context and self.launch_context.title then
        local launch_note = "[Launched from: " .. self.launch_context.title
        if self.launch_context.author then
            launch_note = launch_note .. " by " .. self.launch_context.author
        end
        launch_note = launch_note .. "]\n\n"
        table.insert(result, launch_note)
    end

    -- Check if we should show the highlighted text
    local should_hide = config and config.features and (
        config.features.hide_highlighted_text or
        (config.features.hide_long_highlights ~= false and highlightedText and
         require("koassistant.request.scope_resolver").utf8Len(highlightedText) > (config.features.long_highlight_threshold or 280))
    )

    if not should_hide and highlightedText and highlightedText ~= "" then
        -- Check context type and use appropriate label
        local is_book = config and config.features and config.features.is_book_context
        local is_multi = config and config.features and config.features.is_library_context
        -- Detect book context from content when flag isn't set (e.g., continued from history)
        if not is_book and not is_multi and (highlightedText:match("^Title:") or highlightedText:match("^Book:")) then
            is_book = true
        end
        if is_book then
            -- Book context: self-describing string (Title: ... Author: ...)
            table.insert(result, highlightedText .. "\n\n")
        elseif is_multi then
            -- Multiple books selected
            table.insert(result, "Selected books:\n" .. highlightedText .. "\n\n")
        elseif self.source_excerpt then
            -- Dictionary lookup: the word in its sentence (set by the dictionary
            -- views; display only)
            table.insert(result, self.source_excerpt .. "\n\n")
        elseif self:isAboutPicture() then
            -- A picture was the passage (B085): the line names it ("Picture:
            -- part of page 12") and quotes nothing
            table.insert(result, highlightedText .. "\n\n")
        else
            -- Default: highlighted text from reader. KOReader hands a selection
            -- over with ONE line break between its paragraphs, which the
            -- Markdown view reads as a space: a blank line between them shows
            -- them apart in both views (display only; the request is built
            -- elsewhere). A PDF selection has no line break at all
            local lead, core, trail = highlightedText:match("^(%s*)(.-)(%s*)$")
            core = core:gsub("[ \t]*\n[ \t\n]*", "\n\n")
            table.insert(result, "Highlighted text: \"" .. lead .. core .. trail .. "\"\n\n")
        end
    end

    -- Debug display: show messages sent to AI (controlled by show_debug_in_chat, independent of console debug)
    if config and config.features and config.features.show_debug_in_chat then
        local display_level = config.features.debug_display_level or "names"

        table.insert(result, "--- Debug Info ---\n\n")

        -- Show system config info based on display level
        if display_level == "names" or display_level == "full" then
            -- Find stored debug info from the last assistant message (what was USED)
            local stored_debug = nil
            for i = #self.messages, 1, -1 do
                if self.messages[i].role == self.ROLES.ASSISTANT and self.messages[i]._debug_info then
                    stored_debug = self.messages[i]._debug_info
                    break
                end
            end

            -- Use stored debug info if available, otherwise fall back to current config
            local provider, model, temp, behavior, domain, reasoning_info
            local background = false

            if stored_debug then
                -- Use what was ACTUALLY used for this chat
                provider = stored_debug.provider or "unknown"
                model = stored_debug.model or "default"
                temp = stored_debug.temperature or 0.7
                behavior = stored_debug.behavior or "standard"
                domain = stored_debug.domain or "none"
                background = stored_debug.background == true

                -- Build reasoning info from stored data
                reasoning_info = ""
                if stored_debug.reasoning then
                    local r = stored_debug.reasoning
                    if r.type == "anthropic" and r.budget then
                        reasoning_info = string.format(", thinking=%d", r.budget)
                    elseif r.type == "openai" and r.effort then
                        reasoning_info = string.format(", reasoning=%s", r.effort)
                    elseif r.type == "gemini" and r.level then
                        reasoning_info = string.format(", thinking=%s", r.level:lower())
                    elseif r.type == "deepseek" then
                        reasoning_info = ", reasoning=auto"
                    end
                end
            else
                -- Fall back to current config (for chats created before debug storage)
                provider = config.provider or config.default_provider or "unknown"
                -- what this config's own system text carries, when it has one
                local ConfigHelper = require("koassistant.core.config_helper")
                local sent = ConfigHelper.domainSent(config)
                behavior = (type(config.system) == "table" and config.system.behavior_id)
                    or config.features.selected_behavior or "standard"
                if sent == false then
                    domain = config.features.selected_domain or "none"
                else
                    domain = sent or "none"
                end
                background = type(config.system) == "table" and type(config.system.components) == "table"
                    and config.system.components.book_background ~= nil

                -- Get actual model from provider settings if available
                model = config.model
                if (not model or model == "default") and config.provider_settings and config.provider_settings[provider] then
                    model = config.provider_settings[provider].model
                end
                model = model or "default"

                temp = config.additional_parameters and config.additional_parameters.temperature or 0.7
                if config.api_params and config.api_params.temperature then
                    temp = config.api_params.temperature
                end

                -- Build reasoning info from current settings
                reasoning_info = ""
                local features = config.features or {}
                local full_model = config.model or model

                -- Reasoning info from the per-model resolver (stored prefs + stance).
                local rdecision = ModelConstraints.resolveReasoning(provider, full_model, {
                    global_stance = ReasoningPrefs.getStance(features),
                    model_pref = ReasoningPrefs.getModelPref(features, provider, full_model),
                })
                if rdecision.axis == "none" then
                    if rdecision.mode == "on" then reasoning_info = ", reasoning=always" end
                elseif rdecision.send_nothing then
                    reasoning_info = ", reasoning=default"
                elseif rdecision.mode == "off" then
                    reasoning_info = ", reasoning=off"
                elseif rdecision.effort then
                    reasoning_info = string.format(", reasoning=%s", rdecision.effort)
                elseif rdecision.budget ~= nil then
                    reasoning_info = string.format(", reasoning=budget:%d", rdecision.budget)
                else
                    reasoning_info = ", reasoning=on"
                end
            end

            -- Truncate long model names (e.g., "claude-sonnet-4-5-20250929" -> "claude-sonnet-4-5")
            if #model > 25 then
                model = model:sub(1, 22) .. "..."
            end

            -- Format temperature display (simple for stored, with constraints check for fallback)
            local temp_display = string.format("%.1f", temp)

            table.insert(result, string.format("● Config: provider=%s, behavior=%s, domain=%s%s\n", provider, behavior, domain,
                background and ", background=yes" or ""))
            table.insert(result, string.format("  model=%s, temp=%s%s\n\n", model, temp_display, reasoning_info))
            -- A translation no model wrote (B785): the block below is the
            -- chat's own record, and none of it left the device
            if stored_debug and stored_debug.machine then
                local sent = type(stored_debug.machine) == "table" and stored_debug.machine or {}
                table.insert(result, string.format(
                    "  no AI model: the text and two language codes (%s to %s) were sent, nothing of what is listed below\n\n",
                    tostring(sent.source or "auto"), tostring(sent.target or "?")))
            end
        end

        if display_level == "full" and config.system then
            -- Determine header based on provider (Anthropic uses array format)
            local provider = config.provider or config.default_provider or "unknown"
            local header = (provider == "anthropic") and "● System Array:\n" or "● System Prompt:\n"
            table.insert(result, header)

            -- Handle unified format (v0.5.2+): { text, enable_caching, components }
            if config.system.text ~= nil then
                local cached = config.system.enable_caching and " [CACHED]" or ""

                -- Build component names list for the header
                local comp_names = {}
                local comps = config.system.components or {}
                if comps.behavior then table.insert(comp_names, "behavior") end
                if comps.domain then table.insert(comp_names, "domain") end
                if comps.language then table.insert(comp_names, "language") end

                if #comp_names > 0 then
                    -- Show combined header like "behavior+domain+language [CACHED]:"
                    local combined = table.concat(comp_names, "+")
                    table.insert(result, string.format("  %s%s:\n", combined, cached))

                    -- Show each component as sub-item
                    if comps.behavior then
                        local preview = comps.behavior:sub(1, 80):gsub("\n", " ")
                        if #comps.behavior > 80 then preview = preview .. "..." end
                        table.insert(result, string.format("    - behavior: %s\n", preview))
                    end
                    if comps.domain then
                        local preview = comps.domain:sub(1, 80):gsub("\n", " ")
                        if #comps.domain > 80 then preview = preview .. "..." end
                        table.insert(result, string.format("    - domain: %s\n", preview))
                    end
                    if comps.language then
                        local preview = comps.language:sub(1, 80):gsub("\n", " ")
                        if #comps.language > 80 then preview = preview .. "..." end
                        table.insert(result, string.format("    - language: %s\n", preview))
                    end
                else
                    -- Fallback: show combined text
                    local preview = config.system.text or ""
                    if #preview > 100 then
                        preview = preview:sub(1, 100):gsub("\n", " ") .. "..."
                    else
                        preview = preview:gsub("\n", " ")
                    end
                    table.insert(result, string.format("  text%s: %s\n", cached, preview))
                end
            -- Legacy array format (for backwards compatibility)
            elseif #config.system > 0 then
                for _idx, block in ipairs(config.system) do
                    local label = block.label or "unknown"
                    local cached_flag = block.cache_control and " [CACHED]" or ""
                    local preview = block.text or ""
                    if #preview > 100 then
                        preview = preview:sub(1, 100):gsub("\n", " ") .. "..."
                    else
                        preview = preview:gsub("\n", " ")
                    end
                    table.insert(result, string.format("  %s%s: %s\n", label, cached_flag, preview))
                end
            else
                table.insert(result, "  (empty)\n")
            end
            table.insert(result, "\n")
        end

        -- Show messages (always, but label based on level)
        if display_level ~= "minimal" then
            table.insert(result, "● Messages:\n")
        end

        -- Find the last user message (current query)
        local last_user_index = #self.messages
        for i = #self.messages, 1, -1 do
            if self.messages[i].role == self.ROLES.USER then
                last_user_index = i
                break
            end
        end

        -- Show all messages up to and including the last user message
        for i = 1, last_user_index do
            local msg = self.messages[i]
            -- Brand the assistant role like the main renderer below and the
            -- export path do — the generic capitalization showed prior replies
            -- as "Assistant" in the debug panel (2026-08-15)
            local role_text = msg.role == self.ROLES.ASSISTANT and "KOAssistant"
                or msg.role:gsub("^%l", string.upper)
            local context_tag = msg.is_context and " [Initial]" or ""
            local prefix = ""
            if msg.role == self.ROLES.USER then
                prefix = "▶ "
            elseif msg.role == self.ROLES.ASSISTANT then
                prefix = "◉ "
            else
                prefix = "● "  -- For system messages
            end
            table.insert(result, prefix .. role_text .. context_tag .. ": " .. truncateForDebug(msg.content) .. "\n\n")
        end
        table.insert(result, "------------------\n\n")
    end

    -- What an answer came with is named under it, each a link to its own
    -- (koassistant/ui/answer_links.lua); the reader's three switches, on as
    -- shipped. Dictionary windows leave the thinking out: a model that always
    -- thinks put the line under every lookup, and the gear has it.
    local AnswerLinks = require("koassistant.ui.answer_links")
    local features = config and config.features or {}
    -- In a chat that more than one model answered, each answer names its own
    -- there too (not in the windows that show no labels).
    local models, wrote = MessageHistory.modelsUsed(self.messages, self.model)
    local several = #MessageHistory.modelNames(models) > 1 and not (features.compact_view or features.dictionary_view)
    local named = {
        reasoning = features.show_reasoning_indicator ~= false
            and not (features.compact_view or features.dictionary_view),
        web = features.show_web_search_indicator ~= false,
        text = features.show_book_tools_indicator ~= false,
    }

    -- Show conversation (non-context messages)
    -- In compact mode (dictionary lookups), hide prefixes for cleaner display
    local hide_prefixes = config and config.features and (config.features.compact_view or config.features.dictionary_view)
    local added_first_message = false
    for i = 2, #self.messages do
        if not self.messages[i].is_context then
            local msg = self.messages[i]

            -- Add separator between messages (renders as <hr> in markdown, --- in plain text)
            if added_first_message then
                table.insert(result, "---\n\n")
            end
            added_first_message = true

            local prefix = ""
            if not hide_prefixes then
                -- Paragraph break after label (works in both markdown and plain text)
                prefix = msg.role == self.ROLES.USER and "▶ User:\n\n" or "◉ KOAssistant:\n\n"
            end

            -- (a question names what was attached to it; where nothing was
            -- typed the names stand above the answer)
            local attached = attachedPictures(self.messages, i)
            if msg.role ~= self.ROLES.USER then
                -- An answer that is the first thing in the window has no label:
                -- there is nothing to tell it apart from (an action run with
                -- nothing typed whose passage is not quoted, a long one; an
                -- action on a whole book). The label stood at the top of the
                -- page such a window opens on
                if #result == 0 and attached == "" then prefix = "" end
                prefix, attached = attached .. prefix, ""
            end
            local content = msg.content
            if msg.role == self.ROLES.ASSISTANT then
                named.model = several and wrote[i] and MessageHistory.modelNames({ wrote[i] })[1] or nil
                local line = AnswerLinks.line(msg, i, named)
                if line then content = AnswerLinks.under(content, line) end
            end
            table.insert(result, prefix .. attached .. content .. "\n\n")
        end
    end

    return table.concat(result)
end

--- Create formatted text for translate view
-- Shows original text and translation with minimal markers (▶ and ◉)
-- @param highlighted_text string The original highlighted text
-- @param hide_quote boolean Whether to hide the original text
-- @return string Formatted text for display
function MessageHistory:createTranslateViewText(highlighted_text, hide_quote)
    local result = {}

    -- Show original with User marker (unless hidden)
    if not hide_quote and highlighted_text and highlighted_text ~= "" then
        table.insert(result, "▶ " .. highlighted_text .. "\n\n")
        table.insert(result, "---\n\n")
    end

    -- Show translation with KOAssistant marker
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT then
            table.insert(result, "◉ " .. msg.content .. "\n\n")
        end
    end

    return table.concat(result)
end

return MessageHistory 