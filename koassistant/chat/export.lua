--[[
    Unified export formatting module for KOAssistant.

    Handles all export formatting with two dimensions:
    - Content: full | qa | response | everything (what to include)
    - Style: markdown | text (how to format)

    Used by: Copy button, Note button, Chat History export, Save to File
]]

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local DebugUtils = require("koassistant.core.debug_utils")

local Export = {}

--- The models that answered in a chat, by name, the newest answer's first,
--- and how many answers each wrote.
-- @param data table export data (`models`: MessageHistory.modelsUsed)
-- @return table names, table answers by name
local function modelsOf(data)
    local names, answers = {}, {}
    for _idx, entry in ipairs(data.models or {}) do
        local name = entry.model or "default model"
        if not answers[name] then names[#names + 1] = name end
        answers[name] = (answers[name] or 0) + entry.answers
    end
    return names, answers
end

--- The header's line about them: "Model" and its name, or "Models" and each
--- with its number of answers.
local function modelLine(data)
    local names, answers = modelsOf(data)
    if #names < 2 then return "Model", data.model or "Unknown" end
    local parts = {}
    for i, name in ipairs(names) do
        parts[i] = string.format("%s (%d %s)", name, answers[name], answers[name] == 1 and "answer" or "answers")
    end
    return "Models", table.concat(parts, ", ")
end

--- Build minimal context line for Q+A mode
-- Format: [Action • model] - minimal since notes have implicit book context.
-- Every model that answered, where there are several.
-- `plain` = without the brackets, for a text KOReader may draw as Markdown (a
-- highlight's note): its Markdown library reads "[words]" as a link with no
-- address, and a note that STARTS with "[" is taken for Markdown whatever it
-- holds (ReaderHighlight:showHighlightNoteOrDialog).
-- @param data table export data
-- @return string context line
local function buildContextLine(data, plain)
    local action = data.title or "Chat"
    local names = modelsOf(data)
    local model = #names > 1 and table.concat(names, ", ") or data.model or "Unknown"
    return string.format(plain and "%s • %s" or "[%s • %s]", action, model)
end

--- Generate formatted text based on content and style settings
-- @param data table with: messages, model, title, date, book_title, book_author, books_info,
--                         domain, tags, launch_context, last_response, document_path (fallback)
-- @param content string: "full" | "qa" | "full_qa" | "response" | "everything"
--   - response: AI response only
--   - qa: Highlighted text + Question + Response (minimal context line)
--   - full_qa: All context messages + Highlighted text + Question + Response (no book metadata)
--   - full: Book metadata + Highlighted text + Question + Response (no context messages)
--   - everything: Book metadata + All context messages + All messages
-- @param style string: "markdown" | "text"
-- @param opts table|nil { plain_line = the first line of "qa" / "full_qa" without its brackets (a note) }
-- @return string formatted export text
function Export.format(data, content, style, opts)
    -- Response only - no styling needed, just raw text
    if content == "response" then
        return data.last_response or ""
    end

    local is_md = (style == "markdown")
    local result = {}

    -- Q+A and Full Q+A modes: Add minimal context line before messages
    if content == "qa" or content == "full_qa" then
        local context_line = buildContextLine(data, opts and opts.plain_line)
        if context_line then
            table.insert(result, context_line)
            table.insert(result, "")
        end
    end

    -- Full/Everything content: Include metadata header
    if content == "full" or content == "everything" then
        if is_md then
            table.insert(result, "# " .. (data.title or "Chat"))
            table.insert(result, "**Date:** " .. (data.date or "Unknown"))

            -- Smart book display: multi-book > single book > document path (fallback)
            if data.books_info and #data.books_info > 0 then
                -- Multi-book: numbered list
                table.insert(result, "**Books:**")
                for i, book in ipairs(data.books_info) do
                    local book_line = string.format('%d. "%s"', i, book.title or "Unknown")
                    if book.authors and book.authors ~= "" then
                        book_line = book_line .. " by " .. book.authors
                    end
                    table.insert(result, book_line)
                end
            elseif data.book_title then
                -- Single book: title format
                local book_line = string.format('**Book:** "%s"', data.book_title)
                if data.book_author and data.book_author ~= "" then
                    book_line = book_line .. " by " .. data.book_author
                end
                table.insert(result, book_line)
            elseif data.document_path and data.document_path ~= ""
                   and data.document_path ~= "__GENERAL_CHATS__"
                   and data.document_path ~= "__LIBRARY_CHATS__" then
                -- Fallback: show document path only if it's a real file
                table.insert(result, "**Document:** " .. data.document_path)
            end

            -- Domain and tags (Full/Everything only)
            if data.domain and data.domain ~= "" then
                table.insert(result, "**Domain:** " .. data.domain)
            end
            if data.tags and #data.tags > 0 then
                table.insert(result, "**Tags:** " .. table.concat(data.tags, ", "))
            end

            table.insert(result, string.format("**%s:** %s", modelLine(data)))

            -- Launch context (general chats launched from a book)
            if data.launch_context and data.launch_context.title then
                local launch_info = string.format('**Launched from:** "%s"', data.launch_context.title)
                if data.launch_context.author then
                    launch_info = launch_info .. " by " .. data.launch_context.author
                end
                table.insert(result, launch_info)
            end
        else
            -- Plain text version
            table.insert(result, data.title or "Chat")
            table.insert(result, "Date: " .. (data.date or "Unknown"))

            -- Smart book display: multi-book > single book > document path (fallback)
            if data.books_info and #data.books_info > 0 then
                table.insert(result, "Books:")
                for i, book in ipairs(data.books_info) do
                    local book_line = string.format('%d. "%s"', i, book.title or "Unknown")
                    if book.authors and book.authors ~= "" then
                        book_line = book_line .. " by " .. book.authors
                    end
                    table.insert(result, book_line)
                end
            elseif data.book_title then
                local book_line = string.format('Book: "%s"', data.book_title)
                if data.book_author and data.book_author ~= "" then
                    book_line = book_line .. " by " .. data.book_author
                end
                table.insert(result, book_line)
            elseif data.document_path and data.document_path ~= ""
                   and data.document_path ~= "__GENERAL_CHATS__"
                   and data.document_path ~= "__LIBRARY_CHATS__" then
                table.insert(result, "Document: " .. data.document_path)
            end

            -- Domain and tags
            if data.domain and data.domain ~= "" then
                table.insert(result, "Domain: " .. data.domain)
            end
            if data.tags and #data.tags > 0 then
                table.insert(result, "Tags: " .. table.concat(data.tags, ", "))
            end

            table.insert(result, string.format("%s: %s", modelLine(data)))

            -- Launch context
            if data.launch_context and data.launch_context.title then
                local launch_info = string.format('Launched from: "%s"', data.launch_context.title)
                if data.launch_context.author then
                    launch_info = launch_info .. " by " .. data.launch_context.author
                end
                table.insert(result, launch_info)
            end
        end
        table.insert(result, "")
    end

    -- For Full/Full_QA/Everything: Show highlighted text separately from user messages
    -- This represents what the user selected (distinct from typed input)
    if (content == "full" or content == "full_qa" or content == "everything") and data.highlighted_text and data.highlighted_text ~= "" then
        if is_md then
            table.insert(result, "### Highlighted")
            table.insert(result, data.highlighted_text)
        else
            table.insert(result, "Highlighted:")
            table.insert(result, data.highlighted_text)
        end
        table.insert(result, "")
    end

    -- Messages (for "full", "qa", "full_qa", and "everything" content types)
    local messages = data.messages or {}
    -- Include context messages for "everything" and "full_qa" modes
    local include_context = (content == "everything" or content == "full_qa")
    -- Truncate context messages in "everything" mode (they can contain huge book text)
    local truncate_content = (content == "everything")
    -- An answer says which model wrote it, in a chat that several answered
    local several = #modelsOf(data) > 1
    for i, msg in ipairs(messages) do
        -- Skip context messages unless "everything" mode
        if include_context or not msg.is_context then
            local role = msg.role or "unknown"
            local display_role = (role == "assistant") and "KOAssistant" or role:gsub("^%l", string.upper)
            if several and data.wrote[i] then
                display_role = display_role .. " (" .. (data.wrote[i].model or "default model") .. ")"
            end
            -- Truncate context messages in "everything" mode
            local msg_content = msg.content or ""
            if truncate_content and msg.is_context then
                msg_content = DebugUtils.truncate(msg_content)
            end
            if is_md then
                table.insert(result, "### " .. display_role)
                table.insert(result, msg_content)
            else
                table.insert(result, display_role .. ":")
                table.insert(result, msg_content)
            end
            table.insert(result, "")
        end
    end

    return table.concat(result, "\n")
end

--- Whether a chat is one answer with nothing the reader typed: an action run
--- on a selection, its prompt a context message. Such a chat has no question
--- to put beside its answer: what was asked is the action (singleAnswerNote).
--- Pure.
-- @param data what fromHistory / fromSavedChat returned
function Export.isSingleAnswer(data)
    local shown = 0
    local last
    for _idx, msg in ipairs(data and data.messages or {}) do
        if not msg.is_context then
            shown = shown + 1
            last = msg
        end
    end
    return shown == 1 and last.role == "assistant"
end

--- A note's Whole chat for a chat that is one answer with nothing the reader
--- typed (isSingleAnswer): one line that names the action, a blank line, the
--- answer ("Explain:", then the answer as its own paragraph). No model name
--- and no heading (a note is read beside its passage, and is the reader's to
--- keep short). The answer alone for a chat that has no action. Pure.
---
--- The line is plain words and a colon, NEVER the export's "[Action]" form:
--- KOReader's own note window takes a note whose first character is "[", "#"
--- or "*" for Markdown (ReaderHighlight:showHighlightNoteOrDialog), and its
--- Markdown library draws "[Explain]" as a link with no address, the brackets
--- gone and the word run into the answer's first line. The blank line is for
--- the same window: where the note is drawn as Markdown (the plugin names the
--- format of a note that is its own, HighlightNote.wantsMarkdown), one line
--- break is a space, and the line ran into the answer's first paragraph.
-- @param data what fromHistory / fromSavedChat returned
-- @param action_name the action's name as the reader sees it (nil = none)
-- @return string the note's text
-- @return number how many bytes of it stand before the answer (0 = none)
function Export.singleAnswerNote(data, action_name)
    local answer = data and data.last_response or ""
    if answer == "" or type(action_name) ~= "string" or not action_name:find("%S") then
        return answer, 0
    end
    local line = action_name:gsub("^%s+", ""):gsub("%s+$", "")
    -- a name that ends a sentence itself ("Why?") takes no colon
    if not line:find("[%?!:%.]$") then line = line .. ":" end
    line = line .. "\n\n"
    return line .. answer, #line
end

--- Build export data from a MessageHistory object (live chats)
-- @param history MessageHistory instance
-- @param highlighted_text string optional original highlighted text
-- @param book_metadata table optional {title, author} for current book
-- @param books_info table optional array of {title, authors} for multi-book context
-- @return table data suitable for Export.format()
function Export.fromHistory(history, highlighted_text, book_metadata, books_info)
    local messages = history:getMessages() or {}
    local last_msg = history:getLastMessage()
    local models, wrote = require("koassistant.request.message_history").modelsUsed(messages, history:getModel())

    return {
        messages = messages,
        model = history:getModel(),
        models = models,
        wrote = wrote,
        title = history.prompt_action or "Chat",
        date = os.date("%Y-%m-%d %H:%M", history.created_at),
        last_response = last_msg and last_msg.content or "",
        highlighted_text = highlighted_text,
        book_title = book_metadata and book_metadata.title,
        book_author = book_metadata and book_metadata.author,
        books_info = books_info,
    }
end

--- Build export data from a saved chat object (chat history)
-- @param chat table saved chat data from ChatHistoryManager
-- @return table data suitable for Export.format()
function Export.fromSavedChat(chat)
    local messages = chat.messages or {}
    local last_msg = messages[#messages]
    local models, wrote = require("koassistant.request.message_history").modelsUsed(messages, chat.model)

    return {
        messages = messages,
        model = chat.model,
        models = models,
        wrote = wrote,
        title = chat.title or "Chat",
        date = os.date("%Y-%m-%d %H:%M", chat.timestamp or os.time()),
        document_path = chat.document_path,
        book_title = chat.book_title,
        book_author = chat.book_author,
        books_info = chat.metadata and chat.metadata.books_info,
        highlighted_text = chat.metadata and chat.metadata.original_highlighted_text,
        domain = chat.domain,
        tags = chat.tags,
        launch_context = chat.launch_context,
        last_response = last_msg and last_msg.content or "",
    }
end

--- Cut a string to at most max_bytes WITHOUT splitting a UTF-8 sequence
-- (issue #90, 2026-08-26: a CJK title cut at byte 30 produced an invalid
-- filename that the Kindle filesystem refused with "Invalid argument").
local function cutUtf8(s, max_bytes)
    if #s <= max_bytes then return s end
    local n = max_bytes
    while n > 0 do
        local b = s:byte(n + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end
        n = n - 1
    end
    return s:sub(1, n)
end

--- Sanitize a string for use in filenames
-- @param str string Input string
-- @param max_len number Maximum length (default 30)
-- @return string Sanitized string safe for filenames
local function sanitizeForFilename(str, max_len)
    max_len = max_len or 30
    if not str or str == "" then
        return ""
    end

    -- Remove/replace problematic characters for filenames
    local safe = str:gsub("[/\\:*?\"<>|]", "_")
    -- Replace spaces with underscores
    safe = safe:gsub("%s+", "_")
    -- Collapse multiple consecutive underscores
    safe = safe:gsub("_+", "_")
    -- Remove leading/trailing underscores
    safe = safe:gsub("^_+", ""):gsub("_+$", "")

    -- Truncate if too long, try to break at underscore
    if #safe > max_len then
        safe = cutUtf8(safe, max_len)
        -- Remove partial word if we cut mid-word
        local last_underscore = safe:match(".*()_")
        if last_underscore and last_underscore > (max_len / 2) then
            safe = safe:sub(1, last_underscore - 1)
        end
        -- Remove trailing underscores after truncation
        safe = safe:gsub("_+$", "")
    end

    return safe
end

--- Generate a safe filename from book title, chat title, and timestamp
-- @param book_title string|nil Book title (optional)
-- @param chat_title string|nil Chat display name (optional, e.g. "Explain", or user-renamed "My Analysis")
-- @param chat_timestamp number|nil Unix timestamp of chat (optional, uses current time if nil)
-- @param extension string File extension ("md" or "txt")
-- @param skip_book_title boolean|nil If true, omit book title from filename (for saving alongside book)
-- @return string Safe filename
-- Format: [book]_[chat_title]_[YYYYMMDD_HHMMSS].[ext]
-- Example: "The_Clear_Quran_Explain_20260131_123559.md"
-- Example (skip_book_title): "Explain_20260131_123559.md"
function Export.getFilename(book_title, chat_title, chat_timestamp, extension, skip_book_title)
    extension = extension or "md"
    local timestamp = os.date("%Y%m%d_%H%M%S", chat_timestamp)

    local safe_chat = sanitizeForFilename(chat_title, 25)

    -- Build filename parts
    local parts = {}
    -- Only include book title if not skipped (skip when saving alongside book)
    if not skip_book_title then
        local safe_book = sanitizeForFilename(book_title, 30)
        if safe_book ~= "" then
            table.insert(parts, safe_book)
        end
    end
    if safe_chat ~= "" then
        table.insert(parts, safe_chat)
    end
    table.insert(parts, timestamp)

    return table.concat(parts, "_") .. "." .. extension
end

--- The name of a book's file for Anki: one file per book, written again at
--- every export (no time in the name), so the reader imports the same file
-- @param book_title string|nil
-- @return string
function Export.getAnkiFilename(book_title)
    local safe = sanitizeForFilename(book_title, 60)
    if safe == "" then safe = "Book" end
    return safe .. "_Anki.txt"
end

--- The one file that holds every book's saved answers for Anki (B788). Its
--- name cannot be a book's own file's (those end in the book's title).
function Export.getAnkiAllFilename()
    return "KOAssistant_All_Books_Anki.txt"
end

--- Get the export directory based on settings
-- @param settings table Features settings table
-- @param book_path string|nil Path to the current book (for "book_folder" option)
-- @param chat_type string|nil "book" | "general" | "library" | "anki" (default: "book")
-- @return string|nil Directory path, or nil if "ask" mode
-- @return string|nil Error message if path is invalid
-- @return boolean skip_book_title Whether to omit book title from filename (true when saving alongside book)
function Export.getDirectory(settings, book_path, chat_type)
    settings = settings or {}
    chat_type = chat_type or "book"
    local dir_option = settings.export_save_directory or "exports_folder"

    -- Migrate old settings on the fly
    if dir_option == "book_folder" or dir_option == "book_folder_custom" then
        -- Treat old book_folder options as exports_folder + book checkbox
        dir_option = "exports_folder"
        -- Note: We check export_book_to_book_folder below, which should be true for migrated users
    end

    if dir_option == "ask" then
        -- Caller should show PathChooser
        return nil, nil, false
    end

    local target_dir
    local skip_book_title = false
    local custom_path = settings.export_custom_path

    -- Helper to get book's folder
    local function getBookFolder()
        if book_path and book_path ~= "" and book_path ~= "__GENERAL_CHATS__" and book_path ~= "__LIBRARY_CHATS__" then
            local dir = book_path:match("(.*/)")
            if not dir then
                dir = book_path:match("(.*\\)")  -- Windows path
            end
            return dir
        end
        return nil
    end

    -- Check if book chats should go alongside books
    if chat_type == "book" and settings.export_book_to_book_folder then
        local book_folder = getBookFolder()
        if book_folder then
            target_dir = book_folder .. "chats"
            skip_book_title = true  -- Book title implied by location
            -- Ensure directory exists
            local attr = lfs.attributes(target_dir)
            if not attr then
                local ok, err = lfs.mkdir(target_dir)
                if not ok then
                    logger.warn("Export: Failed to create book chats directory:", target_dir, err)
                    -- Fall through to central location
                else
                    return target_dir, nil, skip_book_title
                end
            else
                return target_dir, nil, skip_book_title
            end
        end
        -- Fall through to central location if book path unavailable or mkdir failed
    end

    -- Determine base directory
    local base_dir
    if dir_option == "exports_folder" then
        base_dir = DataStorage:getDataDir() .. "/koassistant_exports"
    elseif dir_option == "custom" then
        base_dir = custom_path
        if not base_dir or base_dir == "" then
            return nil, "Custom path not set", false
        end
    else
        -- Default fallback
        base_dir = DataStorage:getDataDir() .. "/koassistant_exports"
    end

    -- Add subfolder based on chat type
    local subfolder_map = {
        book = "book_chats",
        general = "general_chats",
        library = "library_chats",
        anki = "anki",  -- a book's file for Anki (koassistant/chat/anki_export.lua)
    }
    target_dir = base_dir .. "/" .. (subfolder_map[chat_type] or "book_chats")

    -- Ensure directories exist (base and subfolder)
    local function ensureDir(path)
        local attr = lfs.attributes(path)
        if not attr then
            local ok, err = lfs.mkdir(path)
            if not ok then
                return false, err
            end
        elseif attr.mode ~= "directory" then
            return false, "Path exists but is not a directory"
        end
        return true
    end

    local ok, err = ensureDir(base_dir)
    if not ok then
        logger.warn("Export: Failed to create base directory:", base_dir, err)
        return nil, "Failed to create directory: " .. (err or "unknown error"), false
    end

    ok, err = ensureDir(target_dir)
    if not ok then
        logger.warn("Export: Failed to create subfolder:", target_dir, err)
        return nil, "Failed to create directory: " .. (err or "unknown error"), false
    end

    return target_dir, nil, false
end

--- Save formatted export text to a file
-- @param text string Formatted text to save
-- @param filepath string Full path to the output file
-- @return boolean Success status
-- @return string|nil Error message on failure
function Export.saveToFile(text, filepath)
    if not text or text == "" then
        return false, "No content to export"
    end

    if not filepath or filepath == "" then
        return false, "No file path specified"
    end

    local file, err = io.open(filepath, "w")
    if not file then
        logger.warn("Export: Failed to open file for writing:", filepath, err)
        return false, "Failed to open file: " .. (err or "unknown error")
    end

    local ok, write_err = file:write(text)
    file:close()

    if not ok then
        logger.warn("Export: Failed to write to file:", filepath, write_err)
        return false, "Failed to write file: " .. (write_err or "unknown error")
    end

    logger.info("Export: Successfully saved to:", filepath)
    return true, nil
end

--- Export chat to a file (convenience function combining format + save)
-- @param data table Export data (from fromHistory or fromSavedChat)
-- @param content string Content type: "full" | "qa" | "response" | "everything"
-- @param style string Style type: "markdown" | "text"
-- @param filepath string Full path to output file
-- @return boolean Success status
-- @return string|nil Error message on failure
function Export.exportToFile(data, content, style, filepath)
    local text = Export.format(data, content, style)
    return Export.saveToFile(text, filepath)
end

-- =============================================================================
-- Cache Content Export
-- =============================================================================

--- Format cached content (X-Ray, Summary, Analysis) for export
-- @param content string The cached content (result)
-- @param metadata table { cache_type, book_title, book_author, progress_decimal, model, timestamp, used_highlights, used_annotations }
-- @param style string "markdown" or "text"
-- @return string Formatted export content
function Export.formatCacheContent(content, metadata, style)
    local is_md = (style == "markdown")
    local result = {}

    -- Cache type display names
    local type_names = {
        xray = "X-Ray",
        section_xray = "Section X-Ray",
        summary = "Summary",
        analyze = "Analysis",
        pinned = "Pinned Artifact",
        wiki = "AI Wiki",
    }
    local type_name = type_names[metadata.cache_type] or metadata.cache_type or "Cache"

    -- Header
    if is_md then
        -- Markdown: # Type: Book Title
        local header = "# " .. type_name
        if metadata.scope_label then
            header = header .. ": " .. metadata.scope_label
        end
        if metadata.book_title then
            header = header .. ": " .. metadata.book_title
        end
        table.insert(result, header)
        table.insert(result, "")

        -- Author
        if metadata.book_author and metadata.book_author ~= "" then
            table.insert(result, "**Author:** " .. metadata.book_author)
        end

        -- Section scope
        if metadata.scope_page_summary then
            table.insert(result, "**Scope:** " .. (metadata.scope_label or "") .. " (" .. metadata.scope_page_summary .. ")")
        end

        -- Generated date
        if metadata.timestamp then
            local date_str = os.date("%Y-%m-%d", metadata.timestamp)
            table.insert(result, "**Generated:** " .. date_str)
        end

        -- Model
        if metadata.model and metadata.model ~= "" then
            table.insert(result, "**Model:** " .. metadata.model)
        end

        -- Coverage
        if metadata.progress_decimal then
            local coverage = math.floor(metadata.progress_decimal * 100 + 0.5)
            table.insert(result, "**Coverage:** " .. coverage .. "%")
        end

        -- Includes highlights (X-Ray only, when true)
        if metadata.used_highlights == true or metadata.used_annotations == true then
            table.insert(result, "**Includes highlights:** Yes")
        end

        table.insert(result, "")
        table.insert(result, "---")
        table.insert(result, "")
    else
        -- Text mode: decorative header
        local header_line = string.rep("=", 40)
        table.insert(result, header_line)

        local title_line = string.upper(type_name)
        if metadata.scope_label then
            title_line = title_line .. ": " .. metadata.scope_label
        end
        if metadata.book_title then
            title_line = title_line .. ": " .. metadata.book_title
        end
        table.insert(result, title_line)
        table.insert(result, header_line)
        table.insert(result, "")

        -- Author
        if metadata.book_author and metadata.book_author ~= "" then
            table.insert(result, "Author: " .. metadata.book_author)
        end

        -- Section scope
        if metadata.scope_page_summary then
            table.insert(result, "Scope: " .. (metadata.scope_label or "") .. " (" .. metadata.scope_page_summary .. ")")
        end

        -- Generated date
        if metadata.timestamp then
            local date_str = os.date("%Y-%m-%d", metadata.timestamp)
            table.insert(result, "Generated: " .. date_str)
        end

        -- Model
        if metadata.model and metadata.model ~= "" then
            table.insert(result, "Model: " .. metadata.model)
        end

        -- Coverage
        if metadata.progress_decimal then
            local coverage = math.floor(metadata.progress_decimal * 100 + 0.5)
            table.insert(result, "Coverage: " .. coverage .. "%")
        end

        -- Includes highlights (X-Ray only, when true)
        if metadata.used_highlights == true or metadata.used_annotations == true then
            table.insert(result, "Includes highlights: Yes")
        end

        table.insert(result, "")
        table.insert(result, string.rep("-", 40))
        table.insert(result, "")
    end

    -- Content
    table.insert(result, content or "")

    return table.concat(result, "\n")
end

--- Generate filename for cache export
-- @param book_title string|nil Book title
-- @param cache_type string Cache type: "xray", "summary", "analyze"
-- @param cache_timestamp number|nil Unix timestamp (optional, uses current time if nil)
-- @return string Safe filename with timestamp
function Export.getCacheFilename(book_title, cache_type, cache_timestamp)
    -- Cache type display names for filename
    local type_names = {
        xray = "X-Ray",
        section_xray = "Section-X-Ray",
        summary = "Summary",
        analyze = "Analysis",
        pinned = "Pinned Artifact",
        wiki = "AI-Wiki",
    }
    local type_name = type_names[cache_type] or cache_type or "Cache"

    -- Sanitize book title (reuse existing logic)
    local safe_title = ""
    if book_title and book_title ~= "" then
        -- Remove/replace problematic characters for filenames
        safe_title = book_title:gsub('[<>:"/\\|?*]', "_")
        safe_title = safe_title:gsub("%s+", "_")
        -- Limit length
        if #safe_title > 30 then
            safe_title = cutUtf8(safe_title, 30)
        end
        safe_title = safe_title .. "_"
    end

    -- Timestamp
    local timestamp = os.date("%Y%m%d_%H%M%S", cache_timestamp)

    return safe_title .. type_name .. "_" .. timestamp .. ".md"
end

return Export
