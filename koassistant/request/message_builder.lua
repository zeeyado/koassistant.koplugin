--[[--
Shared message builder for KOAssistant.

This module is used by both the plugin (dialogs.lua) and the test framework (inspect.lua)
to ensure consistent message formatting.

@module koassistant.request.message_builder
]]

local Constants = require("koassistant.core.constants")

local MessageBuilder = {}

-- Try to load logger, but make it optional for standalone testing
local logger
pcall(function()
    logger = require("koassistant.core.logger")
end)

-- Try to load Templates for utility placeholder constants
local Templates
pcall(function()
    Templates = require("koassistant.prompts.templates")
end)

local function log_warn(msg)
    if logger then
        logger.warn(msg)
    end
end

-- Escape % characters in replacement strings for gsub
-- In Lua gsub, % has special meaning in the replacement string
local function escape_replacement(str)
    if not str then return str end
    return str:gsub("%%", "%%%%")
end

-- Replace a placeholder using plain string operations (find+sub)
-- This avoids gsub escaping issues with long content or special characters
-- @param text string the text containing the placeholder
-- @param placeholder string the placeholder to find (e.g., "{book_text_section}")
-- @param replacement string the value to substitute
-- @return string the text with placeholder replaced
-- The raw data placeholders resolved above only when their data is present;
-- any still in the prompt afterwards is dropped (B464).
local RAW_DATA_PLACEHOLDERS = {
    "{surrounding_context}", "{highlights}", "{annotations}", "{book_text}", "{full_document}",
    "{page_text}", "{notebook}", "{library}", "{xray_cache}", "{analyze_cache}", "{summary_cache}",
    "{previous_results}", "{chapter_title}", "{chapters_read}", "{page_number}", "{reading_progress}",
    "{progress_decimal}", "{time_since_last_read}", "{time_since_last_read_section}", "{cached_result}",
    "{cached_progress}",
    "{incremental_book_text}", "{entity_index}",
}

-- A "{" inside the reader's or the book's text (U+E000, a private-use mark):
-- data is never scanned for placeholders again (the sweep of 2026-11-06): a
-- "{title}" inside a selection or the book's text stayed a placeholder for
-- every later substitution. The mark goes back to "{" once, at the end of build.
local DATA_BRACE = "\238\128\128"

local function replace_placeholder(text, placeholder, replacement, is_data)
    if not text or not placeholder then return text end
    replacement = replacement or ""
    if is_data and type(replacement) == "string" and replacement:find("{", 1, true) then
        replacement = replacement:gsub("{", DATA_BRACE)
    end
    -- Replace ALL occurrences (plain text search, no pattern interpretation)
    -- search_start advances past each replacement to avoid infinite loops
    -- when the replacement text itself contains the placeholder pattern
    -- (e.g., summarizing a document that documents placeholder syntax)
    local search_start = 1
    while true do
        local start_pos, end_pos = text:find(placeholder, search_start, true)
        if not start_pos then break end
        text = text:sub(1, start_pos - 1) .. replacement .. text:sub(end_pos + 1)
        search_start = start_pos + #replacement
    end
    return text
end

-- Stats engagement group definitions for placeholder resolution
-- Each group has: data key in message_data.stats_groups, section label
local STATS_GROUP_PLACEHOLDERS = {
    { id = "deep_reads", label = "Books I read extensively:" },
    { id = "recently_finished", label = "Books I recently finished:" },
    { id = "stalled", label = "Books I started but haven't returned to:" },
    { id = "briefly_started", label = "Books I opened briefly:" },
}

--- Resolve all stats engagement group placeholders (raw + section variants)
--- @param text string Text containing placeholders
--- @param data table Message data with optional stats_groups table
--- @return string Text with placeholders resolved
local function resolveStatsGroupPlaceholders(text, data)
    local groups = data.stats_groups or {}
    for _idx, def in ipairs(STATS_GROUP_PLACEHOLDERS) do
        local content = groups[def.id] or ""

        -- Section variant: auto-labeled, disappears when empty
        local section = ""
        if content ~= "" then
            section = def.label .. "\n" .. content
        end
        text = replace_placeholder(text, "{" .. def.id .. "_section}", section)

        -- Raw variant: just the list, no label
        text = replace_placeholder(text, "{" .. def.id .. "}", content)
    end
    return text
end

--- Build the complete user message from action prompt and context data.
-- @param params table with fields:
--   prompt: action object with prompt/template field
--   context: string ("highlight", "book", "general", "library", etc.)
--   data: table with context data (highlighted_text, book_title, book_author, etc.)
--   system_prompt: string (only used when using_new_format is false)
--   domain_context: string (only used when using_new_format is false)
--   using_new_format: boolean (true = system/domain go in system array, not message)
--   templates_getter: function(template_name) returns template string (optional)
-- @return string the consolidated message

-- Append reading-position lines to the book-info block (for book-info level "full").
-- Uses whatever position data is present (populated by the extractor under Basic Stats);
-- silently adds nothing when unavailable, so "full" degrades to "basic" without stats.
local function appendPositionLines(parts, data)
    if data.reading_progress and data.reading_progress ~= "" and data.reading_progress ~= "0%" then
        table.insert(parts, "Reading progress: " .. data.reading_progress)
    end
    if data.chapter_title and data.chapter_title ~= "" and data.chapter_title ~= "(Chapter unavailable)" then
        table.insert(parts, "Current chapter: " .. data.chapter_title)
    end
    if data.page_number and data.page_number ~= "" then
        table.insert(parts, "Page: " .. data.page_number)
    end
end

-- What stands for a title that is held back or missing, in an action's own
-- words: 'About "{title}"' reads 'About this text', or 'About this paper' where
-- the text's Type is known (`word`). Never "this book" by itself: told so of a
-- paper or a manual, a model answers that it knows no such book (B973).
-- The quoted form first.
local function unnamed(text, word)
    local this = "this " .. (word or "text")
    text = replace_placeholder(text, '"{title}"', this, true)
    return replace_placeholder(text, "{title}", this, true)
end

-- Book info None means none (B500): nothing in the prompt names the book
local function neutralBookPlaceholders(text)
    text = unnamed(text)
    text = replace_placeholder(text, "{author_clause}", "")
    text = replace_placeholder(text, "{author}", "")
    text = replace_placeholder(text, "{doi_clause}", "")
    return text
end

--- THE line that names the work in a request's [Context]: every request's that
--- names one (an action's, a typed question's, a saved result's chat). It says
--- what the text is by the word of its Type ('Paper: "..."'), and "Title" where
--- nobody knows: under "Book" a model answered about a paper, an article or a
--- manual that this is no book, or that it knows none of that name (measured,
--- B973: docs/work_kind_plan.md 7). THE one place that says the word, besides
--- "this paper" for a missing title and the reader's own {type}. A work without a
--- title in its metadata is named by its file name, AS a file name: told the file
--- name was the title, the model answered about whatever the name resembled.
--- (koassistant/chat/notebook.lua and koassistant/request/message_history.lua
--- read another line back, main.lua's bookContextString, never this one.)
--- @param work table { title, author, title_from_filename }
--- @param level string the Book info level: "title" leaves the author out (at
---   "none" the caller writes no line)
--- @param about_passage boolean|nil a passage of the work stands below the line
--- @param word string|nil what the text is (BookSettings.typeWord)
--- @return string
function MessageBuilder.nameLine(work, level, about_passage, word)
    local line
    local name = '"' .. (work.title or (work.title_from_filename and "" or "Unknown")) .. '"'
    local heading = word and require("koassistant.books.work_type").heading(word)
    if not work.title_from_filename then
        if about_passage then
            line = word and "From the " .. word .. " " .. name or "From " .. name
        else
            line = (heading or "Title") .. ": " .. name
        end
    elseif about_passage then
        line = "From " .. (word and "the " .. word or "a text") .. " with no title in its metadata (file name " .. name .. ")"
    else
        line = (heading and heading .. ": no title" or "Title: none") .. " in its metadata (file name " .. name .. ", not the title)"
    end
    if level ~= "title" and work.author and work.author ~= "" then
        line = line .. " by " .. work.author
    end
    return line
end

function MessageBuilder.build(params)
    local prompt = params.prompt or {}
    local context = params.context or "general"
    local data = params.data or {}
    local system_prompt = params.system_prompt
    local domain_context = params.domain_context
    local using_new_format = params.using_new_format
    local templates_getter = params.templates_getter

    -- Validate context against known context types
    if context and not Constants.isValidContext(context) then
        log_warn("MessageBuilder: Invalid context '" .. tostring(context) .. "', using 'general' as fallback")
        context = "general"
    end

    if logger then
        logger.dbg("MessageBuilder.build: context=", context, "data.highlighted_text=", data.highlighted_text and #data.highlighted_text or "nil/empty")
        logger.dbg("MessageBuilder.build: data.book_metadata=", data.book_metadata and "present" or "nil", "data.book_title=", data.book_title and #data.book_title or "nil")
        if data.book_metadata then
            logger.dbg("MessageBuilder.build: book_metadata.title=", data.book_metadata.title and #data.book_metadata.title or "nil",
                "author=", data.book_metadata.author and #data.book_metadata.author or "nil")
        end
    end

    local parts = {}

    -- Add domain context if provided (background knowledge about the topic area)
    -- Skip if using new format - domain will go in system array instead
    if not using_new_format and domain_context and domain_context ~= "" then
        table.insert(parts, "[Domain Context]")
        table.insert(parts, domain_context)
        table.insert(parts, "")
    end

    -- Add system prompt if provided
    -- Skip if using new format - system prompt will go in system array instead
    if not using_new_format and system_prompt then
        table.insert(parts, "[Instructions]")
        table.insert(parts, system_prompt)
        table.insert(parts, "")
    end

    -- Get the action prompt template
    -- Actions can have either `prompt` (direct text) or `template` (reference to templates.lua)
    local user_prompt = prompt.prompt
    if not user_prompt and prompt.template then
        -- Resolve template reference
        if templates_getter then
            user_prompt = templates_getter(prompt.template)
        else
            -- Try to load Templates module (works in plugin context)
            local ok, _Templates = pcall(require, "koassistant.prompts.templates")
            if ok and _Templates then
                user_prompt = _Templates.get(prompt.template)
            end
        end
    end
    if not user_prompt then
        log_warn("Action missing prompt field: " .. (prompt.text or "unknown"))
        user_prompt = ""
    end

    -- Substitute utility placeholders (conciseness/hallucination nudges)
    -- These are defined in Templates but used in both template and direct-prompt actions
    -- Hallucination nudge adapts: when web search is active, encourages searching before admitting
    if Templates then
        user_prompt = replace_placeholder(user_prompt, "{conciseness_nudge}", Templates.CONCISENESS_NUDGE or "")
        local hallucination_text = (data.web_search_active and Templates.HALLUCINATION_NUDGE_WEB)
            or Templates.HALLUCINATION_NUDGE or ""
        user_prompt = replace_placeholder(user_prompt, "{hallucination_nudge}", hallucination_text)
    end

    -- Substitute quiz instructions placeholder (built from settings in dialogs)
    if data.quiz_instructions then
        user_prompt = replace_placeholder(user_prompt, "{quiz_instructions}", data.quiz_instructions)
    else
        user_prompt = replace_placeholder(user_prompt, "{quiz_instructions}", "")
    end

    -- {type}: what the text is, by the word of its Type ("paper"); "text" where
    -- nothing is known of it, for a request about no text, and with Book info on None
    user_prompt = replace_placeholder(user_prompt, "{type}", data.work_word or "text", true)

    -- Substitute language placeholders early (applies to all contexts)
    -- Using replace_placeholder (find+sub) to avoid gsub escaping issues
    if data.translation_language then
        user_prompt = replace_placeholder(user_prompt, "{translation_language}", data.translation_language)
    end
    if data.dictionary_language then
        user_prompt = replace_placeholder(user_prompt, "{dictionary_language}", data.dictionary_language)
    end
    -- Effective PRIMARY response language (X-Ray JSON tails name it locally —
    -- the schema default English is the honest fallback for callers that
    -- don't thread it)
    user_prompt = replace_placeholder(user_prompt, "{response_language}",
        data.response_language or "English")
    -- Strip when context is switched off OR simply unavailable. The empty/nil case
    -- matters since the dictionary default became "sentence" (D1): the substitute
    -- branch below would otherwise leave a dangling "In context:" label with nothing
    -- after it, and a nil context would leave the raw {context} placeholder in the
    -- prompt. The {context_section} form is already guarded the same way.
    if data.dictionary_context_mode == "none" or not data.context or data.context == "" then
        -- Context explicitly disabled: strip the lines holding {context} (the
        -- label sits on the placeholder's line; a prose line that happens to
        -- say "In context" is the action's own words and stays, the sweep of
        -- 2026-11-06)
        local lines = {}
        for line in (user_prompt .. "\n"):gmatch("([^\n]*)\n") do
            if not line:find("{context}", 1, true) then
                table.insert(lines, line)
            end
        end
        -- Remove trailing blank lines from stripped content
        while #lines > 0 and lines[#lines]:match("^%s*$") do
            table.remove(lines)
        end
        user_prompt = table.concat(lines, "\n")
    else
        user_prompt = replace_placeholder(user_prompt, "{context}", data.context, true)
    end

    -- {user_input}: the typed text rides INSIDE the prompt instead of the
    -- "[Additional user input]" tail (2026-09-07; the placeholder was recognized by
    -- the action manager but never substituted, so the braces went to the model).
    -- After the context strip above: the typed text is the reader's, never a
    -- line to strip (the sweep of 2026-11-06)
    local input_consumed = false
    if data.additional_input and data.additional_input ~= ""
            and user_prompt:find("{user_input}", 1, true) then
        user_prompt = replace_placeholder(user_prompt, "{user_input}", data.additional_input, true)
        input_consumed = true
    end

    -- Substitute context extraction placeholders (applies to all contexts)
    -- Using replace_placeholder to avoid issues with % in reading_progress
    if data.reading_progress then
        user_prompt = replace_placeholder(user_prompt, "{reading_progress}", data.reading_progress, true)
    end
    if data.progress_decimal then
        user_prompt = replace_placeholder(user_prompt, "{progress_decimal}", data.progress_decimal, true)
    end

    -- Section-aware placeholders: include label when content exists, empty string when not
    -- Use replace_placeholder (find+sub) instead of gsub to avoid escaping issues with long content

    -- {book_text_section} - includes "The text so far:\n" label
    local book_text_section = ""
    if data.book_text and data.book_text ~= "" then
        book_text_section = "The text so far:\n" .. data.book_text
    end
    if logger then
        logger.dbg("MessageBuilder: book_text_section len=", #book_text_section)
    end
    user_prompt = replace_placeholder(user_prompt, "{book_text_section}", book_text_section, true)

    -- {highlights_section} - includes "My highlights so far:\n" label
    local highlights_section = ""
    if data.highlights and data.highlights ~= "" then
        highlights_section = "My highlights so far:\n" .. data.highlights
    end
    if logger then
        logger.dbg("MessageBuilder: highlights_section len=", #highlights_section)
    end
    user_prompt = replace_placeholder(user_prompt, "{highlights_section}", highlights_section, true)

    -- {annotations_section} - adaptive label based on degradation state
    -- Full annotations: "My annotations:" / Degraded to highlights: "My highlights so far:"
    local annotations_section = ""
    if data.annotations and data.annotations ~= "" then
        if data._annotations_degraded then
            annotations_section = "My highlights so far:\n" .. data.annotations
        else
            annotations_section = "My annotations:\n" .. data.annotations
        end
    end
    user_prompt = replace_placeholder(user_prompt, "{annotations_section}", annotations_section, true)

    -- {notebook_section} - includes "My notebook entries:\n" label
    local notebook_section = ""
    if data.notebook_content and data.notebook_content ~= "" then
        notebook_section = "My notebook entries:\n" .. data.notebook_content
    end
    user_prompt = replace_placeholder(user_prompt, "{notebook_section}", notebook_section, true)

    -- {library_section} - includes "My library:\n" label, disappears when empty
    local library_section = ""
    if data.library_content and data.library_content ~= "" then
        library_section = "My library:\n" .. data.library_content
    end
    user_prompt = replace_placeholder(user_prompt, "{library_section}", library_section, true)

    -- {previous_results_section} - action-scoped history stopgap
    -- (action_history_plan.md v0.5): data.previous_results is populated in
    -- handlePredefinedPrompt for general-context actions whose prompt
    -- references {previous_results. Disappears when empty.
    local previous_results_section = ""
    if data.previous_results and data.previous_results ~= "" then
        previous_results_section = "Previous results from earlier runs of this action"
            .. " (reference only; avoid repeating the same items unless there is"
            .. " a significant new development):\n" .. data.previous_results
    end
    user_prompt = replace_placeholder(user_prompt, "{previous_results_section}", previous_results_section, true)
    user_prompt = replace_placeholder(user_prompt, "{previous_results}", data.previous_results or "", true)

    -- {full_document_section} - includes "Full document:\n" label, or the section's own
    -- when the text is one section (data.full_document_label, set by the extractor; B391)
    local full_document_section = ""
    if data.full_document and data.full_document ~= "" then
        full_document_section = (data.full_document_label or "Full document:") .. "\n" .. data.full_document
    end
    user_prompt = replace_placeholder(user_prompt, "{full_document_section}", full_document_section, true)

    -- {document_context_section} - unified placeholder that resolves based on _source_mode
    -- Replaces separate {full_document_section} / {summary_cache_section} in unified actions
    local document_context_section = ""
    local source_mode = data._source_mode
    if source_mode == "full_text" and data.full_document and data.full_document ~= "" then
        document_context_section = (data.full_document_label or "Full document:") .. "\n" .. data.full_document
    elseif source_mode == "summary" and data.summary_cache and data.summary_cache ~= "" then
        document_context_section = "Document summary:\n" .. data.summary_cache
            .. "\n\nNote: The summary may be in a different language than your response language. Translate or adapt as needed."
    elseif source_mode == "smart_retrieval" and data.full_document and data.full_document ~= "" then
        -- D3 smart retrieval (tools_ux_plan.md §4): data.full_document carries the gather
        -- bundle injected by handlePredefinedPrompt, not extracted text. Label it honestly
        -- so the model knows it has targeted excerpts, not the whole document.
        document_context_section = (data.full_document_label
            or "Passages retrieved from the text (targeted lookups, not the whole of it):") .. "\n" .. data.full_document
    end
    -- "ai_knowledge" or missing data (incl. a zero-gather smart retrieval): remains empty
    -- (text_fallback_nudge will fill in)
    user_prompt = replace_placeholder(user_prompt, "{document_context_section}", document_context_section, true)

    -- {text_fallback_nudge} - conditional: appears only when document text is empty
    -- Helps actions degrade gracefully by telling AI to use training knowledge
    -- (a request that looks things up in the text itself has the text: data._tool_task)
    local has_document_text = (book_text_section ~= "") or (full_document_section ~= "")
        or (document_context_section ~= "") or data._tool_task ~= nil
    local text_fallback_nudge = ""
    if not has_document_text and Templates and Templates.TEXT_FALLBACK_NUDGE then
        text_fallback_nudge = Templates.TEXT_FALLBACK_NUDGE
    end
    user_prompt = replace_placeholder(user_prompt, "{text_fallback_nudge}", text_fallback_nudge)

    -- {highlight_analysis_nudge} - conditional: appears only when highlights are provided
    -- Adds reader_engagement section instruction to X-Ray prompts
    local highlight_analysis_nudge = ""
    if highlights_section ~= "" and Templates and Templates.HIGHLIGHT_ANALYSIS_NUDGE then
        highlight_analysis_nudge = Templates.HIGHLIGHT_ANALYSIS_NUDGE
    end
    user_prompt = replace_placeholder(user_prompt, "{highlight_analysis_nudge}", highlight_analysis_nudge)

    -- {spoiler_free_nudge} - conditional: the reminder while spoiler protection
    -- holds, a short line for a text that has nothing to spoil, else nothing.
    -- Available for custom action prompts; freeform chat injects via system prompt instead
    local spoiler_free_nudge = ""
    if (data.spoiler_free or data.nothing_to_spoil) and Templates then
        spoiler_free_nudge = Templates.spoilerLine(data.spoiler_free, data.reading_progress)
    end
    user_prompt = replace_placeholder(user_prompt, "{spoiler_free_nudge}", spoiler_free_nudge)

    -- {context_section} - the text a word stands in, with its label (dictionary
    -- actions): in the prompt's own place, or after the prompt of one that names
    -- none (Actions.takesWordContext). Nothing where there is none, or where it
    -- is switched off, and nothing for a picture, which shows the lines itself: with
    -- "[the lines in the attached picture]" after the label models filled them in, and
    -- the entry ended with the reader's own sentence (B1149)
    local context_section = ""
    if data.context and data.context ~= "" and data.dictionary_context_mode ~= "none" and not data.picture then
        context_section = "Word appears in this context: " .. data.context
    end
    user_prompt = replace_placeholder(user_prompt, "{context_section}", context_section, true)
    local _takes, after_prompt = require("koassistant.prompts.actions").takesWordContext(prompt)
    if after_prompt and context_section ~= "" then
        user_prompt = user_prompt .. "\n\n" .. context_section
    end

    -- {surrounding_context_section} - text around highlight, for any highlight action
    -- Placeholder present → resolve in place; absent (ambient inclusion) → the labeled
    -- section is appended after the prompt below. Never both (surrounding_context_plan.md §6).
    -- (data.surrounding_context_label: the text is a window's, not the
    -- document's, and the label says which window: B877)
    local sc_label = data.surrounding_context_label
        or (Templates and Templates.SURROUNDING_CONTEXT_LABEL) or "Surrounding text:"
    local surrounding_context_section = ""
    if data.surrounding_context and data.surrounding_context ~= "" then
        surrounding_context_section = sc_label .. "\n" .. data.surrounding_context
    end
    local had_sc_placeholder = user_prompt:find("{surrounding_context", 1, true) ~= nil
    user_prompt = replace_placeholder(user_prompt, "{surrounding_context_section}", surrounding_context_section, true)
    -- Raw placeholder
    if data.surrounding_context then
        user_prompt = replace_placeholder(user_prompt, "{surrounding_context}", data.surrounding_context, true)
    end
    if surrounding_context_section ~= "" and not had_sc_placeholder then
        user_prompt = user_prompt .. "\n\n" .. surrounding_context_section
    end

    -- {page_text_section} - current visible page text, with label
    local page_text_section = ""
    if data.page_text and data.page_text ~= "" then
        page_text_section = "Current page text:\n" .. data.page_text
    end
    user_prompt = replace_placeholder(user_prompt, "{page_text_section}", page_text_section, true)
    -- Raw placeholder
    if data.page_text then
        user_prompt = replace_placeholder(user_prompt, "{page_text}", data.page_text, true)
    end

    -- Raw placeholders (for custom prompts that want their own labels)
    if data.highlights ~= nil then
        user_prompt = replace_placeholder(user_prompt, "{highlights}", data.highlights, true)
    end
    if data.annotations ~= nil then
        user_prompt = replace_placeholder(user_prompt, "{annotations}", data.annotations, true)
    end
    if data.book_text then
        user_prompt = replace_placeholder(user_prompt, "{book_text}", data.book_text, true)
    end
    if data.chapter_title then
        user_prompt = replace_placeholder(user_prompt, "{chapter_title}", data.chapter_title, true)
    end
    if data.chapters_read then
        user_prompt = replace_placeholder(user_prompt, "{chapters_read}", data.chapters_read, true)
    end
    if data.page_number then
        user_prompt = replace_placeholder(user_prompt, "{page_number}", data.page_number, true)
    end
    if data.time_since_last_read then
        logger.dbg("MessageBuilder: last read clause", data.time_since_last_read ~= "" and data.time_since_last_read or "none")
        user_prompt = replace_placeholder(user_prompt, "{time_since_last_read}", data.time_since_last_read, true)
        -- {time_since_last_read_section}: "Last read: 3 days ago", nothing when
        -- the statistics hold no record (Recap's clause, B466)
        user_prompt = replace_placeholder(user_prompt, "{time_since_last_read_section}",
            data.time_since_last_read ~= "" and ("Last read: " .. data.time_since_last_read) or "", true)
    end
    if data.notebook_content ~= nil then
        user_prompt = replace_placeholder(user_prompt, "{notebook}", data.notebook_content, true)
    end
    if data.library_content ~= nil then
        user_prompt = replace_placeholder(user_prompt, "{library}", data.library_content, true)
    end

    -- Stats engagement group placeholders
    -- Raw: {deep_reads}, {recently_finished}, {stalled}, {briefly_started}
    -- Section: {deep_reads_section}, etc. — auto-labeled, disappear when empty
    user_prompt = resolveStatsGroupPlaceholders(user_prompt, data)

    if data.full_document then
        user_prompt = replace_placeholder(user_prompt, "{full_document}", data.full_document, true)
    end

    -- Cache-related placeholders (for X-Ray/Recap incremental updates)
    -- {cached_result} - the previous AI response
    if data.cached_result then
        user_prompt = replace_placeholder(user_prompt, "{cached_result}", data.cached_result, true)
    end
    -- {cached_progress} - formatted progress when cached (e.g., "30%")
    if data.cached_progress then
        user_prompt = replace_placeholder(user_prompt, "{cached_progress}", data.cached_progress, true)
    end
    -- {incremental_book_text_section} - text from cached position to current, with label
    local incremental_section = ""
    if data.incremental_book_text and data.incremental_book_text ~= "" then
        incremental_section = "New content since your last analysis:\n" .. data.incremental_book_text
    end
    user_prompt = replace_placeholder(user_prompt, "{incremental_book_text_section}", incremental_section, true)
    -- Raw placeholder (for custom prompts that want their own labels)
    if data.incremental_book_text then
        user_prompt = replace_placeholder(user_prompt, "{incremental_book_text}", data.incremental_book_text, true)
    end
    -- {entity_index} - compact listing of existing entity names for merge-based updates
    local entity_index_section = ""
    if data.entity_index and data.entity_index ~= "" then
        entity_index_section = "Existing entities in previous analysis:\n" .. data.entity_index
    end
    user_prompt = replace_placeholder(user_prompt, "{entity_index}", entity_index_section, true)

    -- Document cache placeholders (cached AI responses from previous X-Ray/Summary)
    -- {xray_cache_section} - previous X-Ray with progress label
    -- If the cache is structured JSON, render to markdown so other actions receive readable text
    local xray_cache_section = ""
    if data.xray_cache and data.xray_cache ~= "" then
        local cache_text = data.xray_cache
        local XrayParser = require("koassistant.xray.xray_parser")
        if XrayParser.isJSON(cache_text) then
            local parsed = XrayParser.parse(cache_text)
            if parsed then
                cache_text = XrayParser.renderToMarkdown(parsed, "", "")
            end
        end
        local label = "Previous X-Ray"
        if data.xray_cache_progress then
            label = label .. " (as of " .. data.xray_cache_progress .. ")"
        end
        xray_cache_section = label .. ":\n" .. cache_text
    end
    user_prompt = replace_placeholder(user_prompt, "{xray_cache_section}", xray_cache_section, true)
    -- Raw placeholder (preserves original format - JSON or markdown)
    if data.xray_cache then
        user_prompt = replace_placeholder(user_prompt, "{xray_cache}", data.xray_cache, true)
    end

    -- {analyze_cache_section} - previous full document analysis
    local analyze_cache_section = ""
    if data.analyze_cache and data.analyze_cache ~= "" then
        analyze_cache_section = "Document analysis:\n" .. data.analyze_cache
    end
    user_prompt = replace_placeholder(user_prompt, "{analyze_cache_section}", analyze_cache_section, true)
    -- Raw placeholder
    if data.analyze_cache then
        user_prompt = replace_placeholder(user_prompt, "{analyze_cache}", data.analyze_cache, true)
    end

    -- {summary_cache_section} - previous full document summary
    local summary_cache_section = ""
    if data.summary_cache and data.summary_cache ~= "" then
        summary_cache_section = "Document summary:\n" .. data.summary_cache
    end
    user_prompt = replace_placeholder(user_prompt, "{summary_cache_section}", summary_cache_section, true)
    -- Raw placeholder
    if data.summary_cache then
        user_prompt = replace_placeholder(user_prompt, "{summary_cache}", data.summary_cache, true)
    end

    -- A raw data placeholder whose data was never fetched (a flag off, a cache
    -- gate that failed, nothing stored) is dropped instead of reaching the
    -- model as written (B464); the section forms already vanish when empty.
    for _idx, raw in ipairs(RAW_DATA_PLACEHOLDERS) do
        user_prompt = replace_placeholder(user_prompt, raw, "")
    end

    -- {highlighted_text} applies to all contexts (resolve before the context switch).
    -- A viewer selection inherits the originating chat's context (e.g. a Summarize
    -- chat is is_book_context), so the placeholder must resolve in the library/book/
    -- general branches too, not only the highlight else-branch below.
    -- Capture whether the ORIGINAL prompt carried the placeholder first: the highlight
    -- branch below uses this to avoid duplicating the selection into its [Context] block.
    local prompt_had_highlight_var = user_prompt:find("{highlighted_text}", 1, true) ~= nil
    if data.picture then
        -- A picture is the passage (B085, data.picture = its record): the prompt
        -- names it where it quotes the words, without the quote marks. What the
        -- picture is stands in the [Context] block (data.request_prefix)
        local stand_in, headword = require("koassistant.request.pictures").standIn(data.picture)
        -- (a dictionary's prompt shows with it, in bold, how its answer begins)
        if headword then
            user_prompt = replace_placeholder(user_prompt, "**{highlighted_text}**", "**" .. headword .. "**")
        end
        user_prompt = replace_placeholder(user_prompt, '"{highlighted_text}"', stand_in)
        user_prompt = replace_placeholder(user_prompt, "{highlighted_text}", stand_in)
    elseif data.highlighted_text then
        user_prompt = replace_placeholder(user_prompt, "{highlighted_text}", data.highlighted_text, true)
    end

    -- Handle different contexts
    if logger then
        logger.dbg("MessageBuilder: Entering context switch, context=", context)
    end
    if context == "library" or context == "multi_file_browser" then
        -- Library (multi-book) context with {count} and {books_list} substitution
        if data.books_info then
            local count = #data.books_info
            local books_list = {}
            for i, book in ipairs(data.books_info) do
                local has_sidecar = book._highlights or book._annotations or book._notebook
                if has_sidecar then
                    -- Rich per-book section with sidecar data
                    local section = {}
                    local header = string.format('=== "%s"', book.title or "Unknown Title")
                    if book.authors and book.authors ~= "" then
                        header = header .. " by " .. book.authors
                    end
                    if book._progress then
                        header = header .. " (" .. book._progress .. ")"
                    end
                    header = header .. " ==="
                    table.insert(section, header)

                    if book._highlights and not book._annotations then
                        local label = string.format("My highlights (%d):", book._highlights_count or 0)
                        table.insert(section, "")
                        table.insert(section, label)
                        table.insert(section, book._highlights)
                    end

                    if book._annotations then
                        local label
                        if book._annotations_degraded then
                            label = string.format("My highlights so far (%d):", book._annotations_count or 0)
                        else
                            label = string.format("My annotations (%d):", book._annotations_count or 0)
                        end
                        table.insert(section, "")
                        table.insert(section, label)
                        table.insert(section, book._annotations)
                    end

                    if book._notebook then
                        table.insert(section, "")
                        table.insert(section, "My notes:")
                        table.insert(section, book._notebook)
                    end

                    table.insert(books_list, table.concat(section, "\n"))
                else
                    -- Simple title+author line (no sidecar data)
                    local book_str = string.format('%d. "%s"', i, book.title or "Unknown Title")
                    if book.authors and book.authors ~= "" then
                        book_str = book_str .. " by " .. book.authors
                    end
                    table.insert(books_list, book_str)
                end
            end
            user_prompt = replace_placeholder(user_prompt, "{count}", tostring(count), true)
            user_prompt = replace_placeholder(user_prompt, "{books_list}", table.concat(books_list, "\n\n"), true)
        elseif data.book_context then
            -- Fallback: use pre-formatted book context if books_info not available
            table.insert(parts, "[Context]")
            table.insert(parts, data.book_context)
            table.insert(parts, "")
        end
        table.insert(parts, "[Request]")
        table.insert(parts, user_prompt)

    elseif context == "book" or context == "file_browser" then
        -- Book context: add book info and substitute template variables
        -- Book-info level gates the generic auto-block (per-book "Book info" setting); "none"
        -- skips it, and the action's own {title}/{author} placeholders read "this text" then.
        local book_info_level = data._book_info_level or "basic"
        if data.book_metadata then
            local metadata = data.book_metadata
            if book_info_level ~= "none" then
                -- Add book context so AI knows which book we're discussing
                table.insert(parts, "[Context]")
                table.insert(parts, MessageBuilder.nameLine(metadata, book_info_level, false, data.work_word))
                if book_info_level == "full" then appendPositionLines(parts, data) end
                table.insert(parts, "")
            end
            -- Replace template variables in user prompt using replace_placeholder (avoids gsub escaping issues)
            if logger then
                logger.dbg("MessageBuilder: BOOK CONTEXT - substituting {title}, book info level", book_info_level)
            end
            if book_info_level == "none" then user_prompt = neutralBookPlaceholders(user_prompt) end
            -- A file name standing in for the title reads "this text" (or "this
            -- paper") in the action's own words (the context line above names the file)
            if metadata.title_from_filename then user_prompt = unnamed(user_prompt, data.work_word) end
            -- Title only (B500): the author stays out of the prompt as it stays
            -- out of the context line above (the sweep of 2026-11-06)
            local author = book_info_level ~= "title" and metadata.author or ""
            local author_clause = book_info_level ~= "title" and metadata.author_clause or ""
            user_prompt = replace_placeholder(user_prompt, "{title}", metadata.title or "Unknown", true)
            user_prompt = replace_placeholder(user_prompt, "{author}", author, true)
            user_prompt = replace_placeholder(user_prompt, "{author_clause}", author_clause, true)
            user_prompt = replace_placeholder(user_prompt, "{doi_clause}", metadata.doi_clause or "", true)
        elseif data.book_context and book_info_level ~= "none" then
            -- Fallback: use pre-formatted book context string if metadata not available
            table.insert(parts, "[Context]")
            table.insert(parts, data.book_context)
            table.insert(parts, "")
        elseif book_info_level == "none" then
            user_prompt = neutralBookPlaceholders(user_prompt)
        end
        table.insert(parts, "[Request]")
        table.insert(parts, user_prompt)

    elseif context == "general" then
        -- General context - just the prompt
        table.insert(parts, "[Request]")
        table.insert(parts, user_prompt)

    else  -- highlight context
        -- Check if prompt already includes {highlighted_text} - if so, don't duplicate in context.
        -- Read from the pre-substitution capture: the placeholder was already resolved above.
        local prompt_has_highlight_var = prompt_had_highlight_var

        -- Build context section
        -- Only include highlighted_text in context if the prompt doesn't already have the variable
        -- (or a note about the selection: with no book named and a prompt that
        -- quotes the selection itself, the note had no block to stand in)
        -- (with a picture as the passage, data.highlighted_text is only the
        -- reader's name for it: the note says what the picture is)
        local quote_selection = data.highlighted_text and not prompt_has_highlight_var and not data.picture
        local has_context = data.book_title or data.request_prefix or quote_selection

        -- Book-info level gates the generic "From ..." line (per-book "Book info" setting);
        -- the selected text + explicit {title} placeholders are unaffected.
        local show_book_line = data.book_title and (data._book_info_level or "basic") ~= "none"
        logger.dbg("MessageBuilder: book info level", data._book_info_level or "basic",
            show_book_line and "book line" or "no book line")

        if has_context then
            table.insert(parts, "[Context]")

            -- Add book info if available (controlled by include_book_context flag + book-info level)
            if show_book_line then
                table.insert(parts, MessageBuilder.nameLine({
                    title = data.book_title, author = data.book_author,
                    title_from_filename = data.book_title_from_filename,
                }, data._book_info_level or "basic", true, data.work_word))
                if (data._book_info_level or "basic") == "full" then appendPositionLines(parts, data) end
            end

            -- Inject request prefix before selected text (e.g., X-Ray source framing)
            if data.request_prefix then
                if show_book_line then
                    table.insert(parts, "")  -- Spacing after book info
                end
                table.insert(parts, data.request_prefix)
            end

            -- Add highlighted text only if not already in prompt template
            if quote_selection then
                if show_book_line or data.request_prefix then
                    table.insert(parts, "")  -- Add spacing if book info or prefix was shown
                end
                -- selection_label: X-Ray chat labels the entry body for what it
                -- is ("From the X-Ray entry:", recon 2e) — everyone else keeps
                -- the generic label
                table.insert(parts, data.selection_label or "Selected text:")
                table.insert(parts, '"' .. data.highlighted_text .. '"')
            end
            table.insert(parts, "")
        end

        -- Support template variables using replace_placeholder (avoids gsub escaping issues)
        -- Resolved whether or not a title is known: a prompt carrying {doi_clause}
        -- without a title placeholder, or a selection made in a chat window, used
        -- to send these as written (B465). Book info None: "this text" (B500).
        if (data._book_info_level or "basic") == "none" then
            user_prompt = neutralBookPlaceholders(user_prompt)
        end
        if data.book_title_from_filename then user_prompt = unnamed(user_prompt, data.work_word) end
        -- Title only: no author (the context line above has none either)
        local hl_author = (data._book_info_level or "basic") ~= "title" and data.book_author or nil
        user_prompt = replace_placeholder(user_prompt, "{title}", data.book_title or "", true)
        user_prompt = replace_placeholder(user_prompt, "{author}", hl_author or "", true)
        user_prompt = replace_placeholder(user_prompt, "{author_clause}",
            (hl_author and hl_author ~= "") and (" by " .. hl_author) or "", true)
        user_prompt = replace_placeholder(user_prompt, "{doi_clause}", data.doi_clause or "", true)
        if data.highlighted_text then
            user_prompt = replace_placeholder(user_prompt, "{highlighted_text}", data.highlighted_text, true)
        end

        table.insert(parts, "[Request]")
        table.insert(parts, user_prompt)
    end

    -- Add additional user input if provided (unless the prompt placed it itself)
    if not input_consumed and data.additional_input and data.additional_input ~= "" then
        table.insert(parts, "")
        table.insert(parts, "[Additional user input]")
        table.insert(parts, data.additional_input)
    end

    -- the data's own braces back (DATA_BRACE), once
    return (table.concat(parts, "\n"):gsub(DATA_BRACE, "{"))
end

--- Substitute template variables in a prompt string.
-- Uses replace_placeholder (find+sub) to avoid gsub escaping issues
-- @param prompt_text string the prompt with placeholders
-- @param data table with values for substitution
-- @return string the prompt with placeholders replaced
function MessageBuilder.substituteVariables(prompt_text, data)
    local result = prompt_text

    -- Utility placeholders (conciseness/hallucination nudges)
    if Templates then
        result = replace_placeholder(result, "{conciseness_nudge}", Templates.CONCISENESS_NUDGE or "")
        local hallucination_text = (data.web_search_active and Templates.HALLUCINATION_NUDGE_WEB)
            or Templates.HALLUCINATION_NUDGE or ""
        result = replace_placeholder(result, "{hallucination_nudge}", hallucination_text)
        -- Text fallback nudge (always empty in preview since we don't have extraction data)
        result = replace_placeholder(result, "{text_fallback_nudge}", "")
        -- Highlight analysis nudge (always empty in preview since we don't have extraction data)
        result = replace_placeholder(result, "{highlight_analysis_nudge}", "")
        -- Spoiler-free nudge (always empty in preview)
        result = replace_placeholder(result, "{spoiler_free_nudge}", "")
        -- Document context (always empty in preview since we don't have extraction/source data)
        result = replace_placeholder(result, "{document_context_section}", "")
    end

    -- Common substitutions
    result = replace_placeholder(result, "{type}", data.work_word or "text")
    if data.translation_language then
        result = replace_placeholder(result, "{translation_language}", data.translation_language)
    end
    if data.dictionary_language then
        result = replace_placeholder(result, "{dictionary_language}", data.dictionary_language)
    end
    result = replace_placeholder(result, "{response_language}",
        data.response_language or "English")
    if data.context then
        result = replace_placeholder(result, "{context}", data.context)
    end
    if data.title then
        result = replace_placeholder(result, "{title}", data.title)
    end
    if data.author then
        result = replace_placeholder(result, "{author}", data.author)
    end
    if data.author_clause then
        result = replace_placeholder(result, "{author_clause}", data.author_clause)
    end
    if data.doi_clause then
        result = replace_placeholder(result, "{doi_clause}", data.doi_clause)
    end
    if data.highlighted_text then
        result = replace_placeholder(result, "{highlighted_text}", data.highlighted_text)
    end
    if data.count then
        result = replace_placeholder(result, "{count}", tostring(data.count))
    end
    if data.books_list then
        result = replace_placeholder(result, "{books_list}", data.books_list)
    end

    -- Context extraction placeholders (from koassistant_context_extractor)
    if data.reading_progress then
        result = replace_placeholder(result, "{reading_progress}", data.reading_progress)
    end
    if data.progress_decimal then
        result = replace_placeholder(result, "{progress_decimal}", data.progress_decimal)
    end

    -- Section-aware placeholders: include label when content exists, empty string when not
    local book_text_section = ""
    if data.book_text and data.book_text ~= "" then
        book_text_section = "The text so far:\n" .. data.book_text
    end
    result = replace_placeholder(result, "{book_text_section}", book_text_section)

    local highlights_section = ""
    if data.highlights and data.highlights ~= "" then
        highlights_section = "My highlights so far:\n" .. data.highlights
    end
    result = replace_placeholder(result, "{highlights_section}", highlights_section)

    local annotations_section = ""
    if data.annotations and data.annotations ~= "" then
        annotations_section = "My annotations:\n" .. data.annotations
    end
    result = replace_placeholder(result, "{annotations_section}", annotations_section)

    local notebook_section = ""
    if data.notebook_content and data.notebook_content ~= "" then
        notebook_section = "My notebook entries:\n" .. data.notebook_content
    end
    result = replace_placeholder(result, "{notebook_section}", notebook_section)

    -- {library_section}
    local library_section = ""
    if data.library_content and data.library_content ~= "" then
        library_section = "My library:\n" .. data.library_content
    end
    result = replace_placeholder(result, "{library_section}", library_section)

    -- {full_document_section} (a section's own label when there is one, B391)
    local full_document_section = ""
    if data.full_document and data.full_document ~= "" then
        full_document_section = (data.full_document_label or "Full document:") .. "\n" .. data.full_document
    end
    result = replace_placeholder(result, "{full_document_section}", full_document_section)

    -- {document_context_section} - unified placeholder based on _source_mode
    local document_context_section = ""
    local source_mode = data._source_mode
    if source_mode == "full_text" and data.full_document and data.full_document ~= "" then
        document_context_section = (data.full_document_label or "Full document:") .. "\n" .. data.full_document
    elseif source_mode == "summary" and data.summary_cache and data.summary_cache ~= "" then
        document_context_section = "Document summary:\n" .. data.summary_cache
            .. "\n\nNote: The summary may be in a different language than your response language. Translate or adapt as needed."
    end
    result = replace_placeholder(result, "{document_context_section}", document_context_section)

    -- {surrounding_context_section}
    local surrounding_context_section = ""
    if data.surrounding_context and data.surrounding_context ~= "" then
        local sc_label = data.surrounding_context_label
            or (Templates and Templates.SURROUNDING_CONTEXT_LABEL) or "Surrounding text:"
        surrounding_context_section = sc_label .. "\n" .. data.surrounding_context
    end
    result = replace_placeholder(result, "{surrounding_context_section}", surrounding_context_section)
    if data.surrounding_context then
        result = replace_placeholder(result, "{surrounding_context}", data.surrounding_context)
    end

    -- Raw placeholders (for custom prompts that want their own labels)
    if data.highlights ~= nil then
        result = replace_placeholder(result, "{highlights}", data.highlights)
    end
    if data.annotations ~= nil then
        result = replace_placeholder(result, "{annotations}", data.annotations)
    end
    if data.book_text then
        result = replace_placeholder(result, "{book_text}", data.book_text)
    end
    -- Reading stats (with fallbacks per hybrid approach)
    if data.chapter_title then
        result = replace_placeholder(result, "{chapter_title}", data.chapter_title)
    end
    if data.chapters_read then
        result = replace_placeholder(result, "{chapters_read}", data.chapters_read)
    end
    if data.page_number then
        result = replace_placeholder(result, "{page_number}", data.page_number)
    end
    if data.time_since_last_read then
        result = replace_placeholder(result, "{time_since_last_read}", data.time_since_last_read)
        result = replace_placeholder(result, "{time_since_last_read_section}",
            data.time_since_last_read ~= "" and ("Last read: " .. data.time_since_last_read) or "")
    end
    if data.notebook_content ~= nil then
        result = replace_placeholder(result, "{notebook}", data.notebook_content)
    end
    if data.library_content ~= nil then
        result = replace_placeholder(result, "{library}", data.library_content)
    end

    -- Stats engagement group placeholders
    result = resolveStatsGroupPlaceholders(result, data)

    if data.full_document then
        result = replace_placeholder(result, "{full_document}", data.full_document)
    end

    -- Cache-related placeholders (for X-Ray/Recap incremental updates)
    if data.cached_result then
        result = replace_placeholder(result, "{cached_result}", data.cached_result)
    end
    if data.cached_progress then
        result = replace_placeholder(result, "{cached_progress}", data.cached_progress)
    end
    local incremental_section = ""
    if data.incremental_book_text and data.incremental_book_text ~= "" then
        incremental_section = "New content since your last analysis:\n" .. data.incremental_book_text
    end
    result = replace_placeholder(result, "{incremental_book_text_section}", incremental_section)
    if data.incremental_book_text then
        result = replace_placeholder(result, "{incremental_book_text}", data.incremental_book_text)
    end
    local entity_index_section = ""
    if data.entity_index and data.entity_index ~= "" then
        entity_index_section = "Existing entities in previous analysis:\n" .. data.entity_index
    end
    result = replace_placeholder(result, "{entity_index}", entity_index_section)

    -- Document cache placeholders
    local xray_cache_section = ""
    if data.xray_cache and data.xray_cache ~= "" then
        local label = "Previous X-Ray"
        if data.xray_cache_progress then
            label = label .. " (as of " .. data.xray_cache_progress .. ")"
        end
        xray_cache_section = label .. ":\n" .. data.xray_cache
    end
    result = replace_placeholder(result, "{xray_cache_section}", xray_cache_section)
    if data.xray_cache then
        result = replace_placeholder(result, "{xray_cache}", data.xray_cache)
    end

    local analyze_cache_section = ""
    if data.analyze_cache and data.analyze_cache ~= "" then
        analyze_cache_section = "Document analysis:\n" .. data.analyze_cache
    end
    result = replace_placeholder(result, "{analyze_cache_section}", analyze_cache_section)
    if data.analyze_cache then
        result = replace_placeholder(result, "{analyze_cache}", data.analyze_cache)
    end

    local summary_cache_section = ""
    if data.summary_cache and data.summary_cache ~= "" then
        summary_cache_section = "Document summary:\n" .. data.summary_cache
    end
    result = replace_placeholder(result, "{summary_cache_section}", summary_cache_section)
    if data.summary_cache then
        result = replace_placeholder(result, "{summary_cache}", data.summary_cache)
    end

    return result
end

return MessageBuilder
