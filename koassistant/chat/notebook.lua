--[[--
Notebook module for KOAssistant - Per-book markdown notebooks

Handles:
- Notebook file path resolution (sidecar or vault/central folder)
- Page/chapter info extraction
- Entry formatting (Q+A with highlighted text)
- Appending entries to notebook files
- File stats for indexing
- YAML frontmatter for vault mode (Obsidian integration)

@module koassistant.chat.notebook
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local DocSettings = require("docsettings")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")

local Notebook = {}

--- The name of a notebook kept beside its book (the "Alongside book" location)
Notebook.SIDECAR_FILE = "koassistant_notebook.md"

-- Plugin settings reference (set via Notebook.init)
local _settings = nil

-- Read features from plugin settings (with G_reader_settings fallback for safety)
local function getFeatures()
    if _settings then
        return _settings:readSetting("features") or {}
    end
    return G_reader_settings:readSetting("features") or {}
end

--- Initialize with plugin settings reference
--- Must be called from main.lua during plugin init
--- @param settings table LuaSettings instance (self.settings)
function Notebook.init(settings)
    _settings = settings
end

--- Check alternate storage mode locations for a sidecar file (lazy migration on mode switch)
--- @param document_path string The document file path
--- @param current_path string The expected path in current storage mode
--- @param filename string The sidecar filename
--- @return boolean migrated Whether a file was migrated to current_path
local function migrateSidecarIfNeeded(document_path, current_path, filename)
    -- the shared registry recipe (storage sweep 2026-09-03)
    return require("koassistant.storage.storage_registry").migrateSidecarFile(document_path, current_path, filename)
end

-- Sanitize a string for use as a filename
-- Strips filesystem-unsafe characters, control chars, collapses whitespace
-- @param name string Raw name string
-- @return string|nil Sanitized name, or nil if empty
local function sanitizeFilename(name)
    if not name or name == "" then return nil end
    -- Strip filesystem-unsafe characters: <>:"/\|?* and control chars
    local safe = name:gsub('[<>:"/\\|%?%*]', "")
    safe = safe:gsub("%c", "")
    -- Collapse whitespace
    safe = safe:gsub("%s+", " ")
    -- Trim
    safe = safe:match("^%s*(.-)%s*$")
    if not safe or safe == "" then return nil end
    return safe
end

-- Quote a string for YAML value (handles colons, special chars)
-- @param str string Raw string
-- @return string Quoted YAML value
local function yamlQuote(str)
    return '"' .. str:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

-- ── The lines at a notebook's top ────────────────────────────────────────────

local function isBlank(line) return not line:find("%S") end

-- (as YAML has them: "tags: one", "- one", what is set in belongs to the line above, a comment)
local function isProperty(line)
    return line:find("^[^%s%-#][^:\n]*:") ~= nil or line:find("^%- ") ~= nil or line:find("^[ \t]+%S") ~= nil
        or line:find("^# ") ~= nil
end

-- The properties that begin with a line, up to the rule that ends them.
-- @param has_rule boolean whether there is one above them, too: only then blank lines can be among them
-- @return number their last line; number|nil the line with the rule; boolean whether the book's
--   path is among them
local function propertiesAt(lines, from, has_rule)
    local at, path_at, whole = from, nil, nil  -- (whole = the last one before a blank line)
    while lines[at] and not lines[at]:find("^%-%-%-") do
        local line = lines[at]
        if isBlank(line) then
            whole = whole or at - 1
        elseif isProperty(line) and (has_rule or not whole) then
            if line:find("^book_path:") then path_at = at end
            -- (a quoted value can go over several lines: KOReader has one for each author)
            if line:gsub("\\.", ""):find(':%s*"[^"]*$') then
                for i = at + 1, math.min(at + 20, #lines) do
                    if lines[i]:gsub("\\.", ""):find('"', 1, true) then
                        at = i
                        break
                    end
                end
            end
        else
            break
        end
        at = at + 1
    end
    if lines[at] and lines[at]:find("^%-%-%-") then return at - 1, at, path_at ~= nil end
    return math.max(whole or at - 1, path_at or 0), nil, path_at ~= nil
end

-- A notebook's front matter ("" where it has none), and the rest of its text. The plugin's own has
-- the book's path in it and must not pass for the reader's words: it is found also where somebody
-- typed above it, in front of its first rule or behind its last, where another program wrote it in
-- its own way, and where a rule of it is gone. What they typed is part of the rest. It can only
-- stand above the line that names the book and above the first entry. A rule with a blank line
-- under it opens none: a notebook whose first lines the reader took out begins with an entry's.
local function splitFront(text)
    local mark = text:match("^\239\187\191") or ""  -- (what some programs put before a text)
    if not text:find("^%s*%-%-%-", #mark + 1) and not text:find("book_path:", 1, true) then return "", text end
    local dateOf = require("koassistant.chat.notebook_join").dateOf
    local lines, starts, path_at = {}, { #mark + 1 }, 0
    while starts[#lines + 1] <= #text do
        local from = starts[#lines + 1]
        local stop = text:find("\n", from, true) or #text
        local line = text:sub(from, stop)
        if line:find("^# Notebook: ") or dateOf(line) then break end
        lines[#lines + 1], starts[#lines + 2] = line, stop + 1
        if line:find("^book_path:") then path_at = #lines end
    end
    local front, rest, at, is_top = {}, {}, 1, true
    while lines[at] and (is_top or at <= path_at) do
        local line = lines[at]
        local is_named = line:find("^title:") or line:find("^author:") or line:find("^book_path:")
        local typed = not is_named and line:match("^(.-)%-%-%-[ \t\r]*\n?$") or nil
        local last, close, has_path
        if typed or is_named then last, close, has_path = propertiesAt(lines, typed and at + 1 or at, typed ~= nil) end
        -- (the reader's own properties count at the very top alone)
        if has_path or is_top and typed == "" and close and last > at and not isBlank(lines[at + 1]) then
            front[#front + 1] = typed == "" and line or "---\n"
            if typed and typed ~= "" then rest[#rest + 1] = typed .. "\n" end
            for i = typed and at + 1 or at, (close or last + 1) - 1 do front[#front + 1] = lines[i] end
            if close and lines[close]:find("^%-%-%-[ \t\r]*\n?$") then
                front[#front + 1], at = lines[close], close + 1
            else
                front[#front + 1] = (front[#front]:sub(-1) == "\n" and "" or "\n") .. "---\n"
                if close then lines[close], starts[close] = lines[close]:sub(4), starts[close] + 3 end
                at = close or last + 1
            end
        else
            rest[#rest + 1], at = line, at + 1
        end
        is_top = is_top and isBlank(line)
    end
    if #front == 0 then return "", text end
    return mark .. table.concat(front), table.concat(rest) .. text:sub(starts[at])
end

-- One value of a front matter, or nil
local function valueOf(front, key)
    local at = select(2, ("\n" .. front):find("\n" .. key .. ":[ \t]*"))
    local value = at and front:sub(at)
    if not value then return nil end
    if value:sub(1, 1) == '"' then
        value = value:match('^"(.-)"[ \t\r]*\n')
        value = value and value:gsub("\\(.)", "%1")
    elseif value:sub(1, 1) == "'" then
        value = value:match("^'(.-)'[ \t\r]*\n")
        value = value and value:gsub("''", "'")
    else
        value = value:match("^([^\n]-)[ \t\r]*\n")
    end
    return value ~= "" and value or nil
end

-- A front matter with the path the book has now
local function withBook(front, document_path)
    local line = "book_path: " .. yamlQuote(document_path)
    local out, n = ("\n" .. front):gsub("\nbook_path:[^\r\n]*", function() return "\n" .. line end)
    if n == 0 then
        -- (properties of the reader's alone)
        out = out:gsub("\n(%-%-%-[ \t\r]*\n?)$", function(rule) return "\n" .. line .. "\n" .. rule end)
    end
    return out:sub(2)
end

-- What has to go between a text and what comes behind it: that begins on a line of its own, and
-- under words there is a blank one between
local function gapBefore(text, above)
    if above == "" then return "" end
    local gap = above:sub(-1) == "\n" and "" or "\n"
    above = "\n" .. above .. gap
    if text:find("^[ \t\r]*\n") or above:find("\n[ \t\r]*\n$") or above:find("\n%-%-%-[ \t\r]*\n$") then return gap end
    return gap .. "\n"
end

--- Get the base directory for vault/central notebook storage
--- @param features table|nil Plugin features settings (reads from G_reader_settings if nil)
--- @return string|nil base_dir The base directory path, or nil for sidecar mode
function Notebook.getBaseDir(features)
    if not features then
        features = getFeatures()
    end
    local location = features.notebook_save_location or "sidecar"
    if location == "sidecar" then return nil end
    if location == "central" then
        local DataStorage = require("datastorage")
        return DataStorage:getDataDir() .. "/koassistant_notebooks"
    end
    -- custom
    return features.notebook_custom_path
end

--- Generate a filename for a notebook in vault/central mode
--- Pattern: Author — Title.md (em dash separator)
--- @param document_path string The document file path
--- @param doc_props table|nil Pre-loaded doc_props (avoids re-opening DocSettings)
--- @return string filename The generated filename (e.g. "Dostoevsky — Crime and Punishment.md")
function Notebook.generateFilename(document_path, doc_props)
    if not doc_props then
        -- (of the open book what KOReader has in memory: at its first opening the disk has no title yet)
        local doc_settings = SafeDocSettings.resolve(document_path)
        doc_props = SafeDocSettings.overlayCustomProps(doc_settings:readSetting("doc_props"), document_path)
    end

    local title = doc_props and (doc_props.display_title or doc_props.title) or nil
    local author = doc_props and doc_props.authors or nil

    local safe_title = sanitizeFilename(title)
    local safe_author = sanitizeFilename(author)

    local stem
    if safe_author and safe_title then
        stem = safe_author .. " \u{2014} " .. safe_title  -- em dash
    elseif safe_title then
        stem = safe_title
    else
        -- Fallback to filename without extension
        stem = document_path:match("([^/]+)%.[^%.]+$") or "Notebook"
    end

    -- Length cap, in bytes, on a whole character: a cut inside a CJK character
    -- made a name the filesystem refuses
    if #stem > 100 then
        stem = (require("koassistant.request.scope_resolver").utf8Head(stem, 100):gsub("%s+$", ""))
    end

    return stem .. ".md"
end

--- The book a vault/central notebook was created for: its front matter's
--- book_path (nil for a file without one: made by hand, or before front matter)
--- @param text string the file, or its beginning
function Notebook.bookIn(text)
    return valueOf((splitFront(text)), "book_path")
end

-- As much of a file as its front matter takes
local function headOf(notebook_path)
    local f = io.open(notebook_path, "r")
    if not f then return "" end
    local head = f:read(4096) or ""
    f:close()
    return head
end

local function recordedBookPath(notebook_path) return Notebook.bookIn(headOf(notebook_path)) end

--- Whether the file at a generated name may serve this book: created for it,
--- for a book no longer at its recorded place (moved or re-added, its link
--- lost with the sidecar), or made by hand. Another book keeps its file: one that
--- is still at that path, and one that was moved since and is linked to it. Two
--- editions with one author and title used to share one notebook, and Delete
--- Notebook on either removed both.
local function fileServes(notebook_path, document_path)
    local recorded = recordedBookPath(notebook_path)
    if recorded == document_path then return true end
    local filename = notebook_path:match("[^/]+$")
    for path, entry in pairs(G_reader_settings:readSetting("koassistant_notebook_index", {})) do
        -- (the path in the file can be another device's, where devices share a folder of notebooks)
        if path ~= document_path and path ~= recorded and type(entry) == "table" and entry.filename == filename
                and (lfs.attributes(path, "mode") ~= nil
                    or require("koassistant.books.folder_settings").mayBeOut(path)) then
            return false
        end
    end
    return not recorded or lfs.attributes(recorded, "mode") == nil
end

--- The next free name beside a taken one: "stem (2).md", "stem (3).md", ...
local function freeName(base_dir, filename)
    local stem, ext = filename:match("^(.*)(%.md)$")
    if not stem then stem, ext = filename, "" end
    for n = 2, 99 do
        local candidate = string.format("%s (%d)%s", stem, n, ext)
        if lfs.attributes(base_dir .. "/" .. candidate, "mode") == nil then return candidate end
    end
    return string.format("%s (%d)%s", stem, os.time(), ext)
end

--- The vault/central file name this book is linked to (the index, then the
--- per-book ref), or nil for a book without a notebook yet
-- @param settings table|nil the book's, for a caller who has them
local function linkedFilename(document_path, settings)
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    local entry = index[document_path]
    if entry and entry.filename then return entry.filename end
    local doc_settings = settings or SafeDocSettings.resolve(document_path)
    local ref = doc_settings:readSetting("koassistant_notebook_ref")
    if ref and ref.filename then return ref.filename end
    return nil
end

-- Link a book to its file in the folder: with the book, whose settings travel with it, and in the
-- list of notebooks (the caller writes KOReader's settings, which have that, to the disk).
-- @return boolean whether one of the two did not say so yet
local function link(document_path, filename)
    local settings, is_new = SafeDocSettings.resolve(document_path), false
    local ref = settings:readSetting("koassistant_notebook_ref")
    if not ref or ref.filename ~= filename then
        settings:saveSetting("koassistant_notebook_ref", { filename = filename, created = os.time() })
        settings:flush()
        is_new = true
    end
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    if not index[document_path] or index[document_path].filename ~= filename then
        local attr = lfs.attributes(Notebook.getBaseDir() .. "/" .. filename) or {}
        index[document_path] = { filename = filename, size = attr.size, modified = attr.modification }
        G_reader_settings:saveSetting("koassistant_notebook_index", index)
        is_new = true
    end
    return is_new
end

-- Where a book's notebook is in a folder of notebooks: the file it is linked to. A book without a
-- link has the one with the name it would get now, and so has a book whose file is not there any
-- more, where the reader gave it that name (after a title was corrected)
-- @param linked string|nil the name of the file it is linked to
local function fileIn(base_dir, document_path, linked)
    if linked and (lfs.attributes(base_dir .. "/" .. linked, "mode") == "file"
            or lfs.attributes(base_dir, "mode") ~= "directory") then
        return base_dir .. "/" .. linked
    end
    local path = base_dir .. "/" .. Notebook.generateFilename(document_path)
    if linked and not (lfs.attributes(path, "mode") == "file" and fileServes(path, document_path)) then
        return base_dir .. "/" .. linked
    end
    return path
end

--- Whether the file getPath names is this book's: always in sidecar mode and
--- for a linked book; a book without a link owns the file at its generated
--- name only when that file serves it (see fileServes)
function Notebook.ownsPath(document_path, path)
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") == "sidecar" then return true end
    if linkedFilename(document_path) then return true end
    return fileServes(path, document_path)
end

--- Generate YAML frontmatter for a notebook file (vault/central mode only)
--- Minimal fields for Obsidian compatibility and relinking
--- @param document_path string The document file path
--- @param doc_props table|nil Pre-loaded doc_props (avoids re-opening DocSettings)
--- @return string frontmatter The YAML frontmatter block including trailing newline
function Notebook.generateFrontmatter(document_path, doc_props)
    if not doc_props then
        local doc_settings = SafeDocSettings.resolve(document_path)
        doc_props = SafeDocSettings.overlayCustomProps(doc_settings:readSetting("doc_props"), document_path)
    end

    local parts = {"---"}

    local title = doc_props and (doc_props.display_title or doc_props.title) or nil
    if title and title ~= "" then
        table.insert(parts, "title: " .. yamlQuote(title))
    end

    local author = doc_props and doc_props.authors or nil
    if author and author ~= "" then
        table.insert(parts, "author: " .. yamlQuote(author))
    end

    table.insert(parts, "book_path: " .. yamlQuote(document_path))
    table.insert(parts, "created: " .. os.date("%Y-%m-%d"))
    table.insert(parts, "---")
    table.insert(parts, "")

    return table.concat(parts, "\n")
end

-- Helper to strip message_builder labels from content
-- Removes [Context], [Request], [Additional user input] structural labels
-- @param content string Raw message content
-- @return string Cleaned content without labels
local function cleanMessageContent(content)
    if not content then return nil end
    -- Remove [Context], [Request], [Additional user input] labels
    local cleaned = content:gsub("%[Context%]%s*", "")
    cleaned = cleaned:gsub("%[Request%]%s*", "")
    cleaned = cleaned:gsub("%[Additional user input%]%s*", "")
    -- Trim leading/trailing whitespace
    return cleaned:match("^%s*(.-)%s*$")
end

-- Helper to extract just the user's additional input (follow-up question)
-- Returns nil if no additional input was provided
-- Handles both predefined actions ([Additional user input]) and Ask action ([User Question])
-- @param content string Raw user message content
-- @return string|nil The additional input text, or nil if none
local function extractAdditionalInput(content)
    if not content then return nil end
    -- Try both label formats:
    -- - [Additional user input] - used by predefined actions (ELI5, Explain, etc.)
    -- - [User Question] - used by Ask action
    local labels = {"%[Additional user input%]", "%[User Question%]"}
    for _idx, label in ipairs(labels) do
        local label_start, label_end = content:find(label)
        if label_start then
            local after_label = content:sub(label_end + 1)
            -- Trim leading/trailing whitespace (including newlines)
            local trimmed = after_label:match("^%s*(.-)%s*$")
            if trimmed and trimmed ~= "" then
                return trimmed
            end
        end
    end
    return nil
end

-- Helper to extract selected text from context message
-- Handles format: Selected text:\n"the actual text"
-- @param content string Raw context message content
-- @return string|nil The selected text, or nil if not found
local function extractSelectedText(content)
    if not content then return nil end
    -- Look for 'Selected text:' followed by quoted text on next line
    -- Pattern: Selected text:\n"..."
    local start_pos = content:find("Selected text:")
    if start_pos then
        local after_label = content:sub(start_pos + 14)  -- 14 = length of "Selected text:"
        -- Look for quoted text (handles both single line and multi-line)
        local quoted = after_label:match('^%s*"(.-)"')
        if quoted and quoted ~= "" then
            return quoted
        end
    end
    return nil
end

--- Get notebook file path for a document
--- Location-aware: resolves to sidecar, central, or custom folder based on settings
--- Returns nil for general/multi-book chats (no per-book context)
--- @param document_path string|nil The document file path
--- @return string|nil notebook_path The full path to the notebook file
function Notebook.getPath(document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return nil
    end

    local features = getFeatures()
    local location = features.notebook_save_location or "sidecar"

    if location == "sidecar" then
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/koassistant_notebook.md"
    end

    -- Vault/central mode
    local base_dir = Notebook.getBaseDir(features)
    if not base_dir then return nil end

    -- (whether the file may be taken is asked where it is: exists, read, create)
    return fileIn(base_dir, document_path, linkedFilename(document_path))
end

-- In a folder of notebooks: a file that is the book's by its name alone is linked to it.
-- @return boolean whether that was to be done
local function settle(document_path)
    return Notebook.getBaseDir() ~= nil and Notebook.exists(document_path)
        and link(document_path, Notebook.getPath(document_path):match("[^/]+$"))
end

--- Get a user-facing error message explaining why getPath() returned nil
--- Centralizes error messaging so callers don't need to duplicate checks
--- @param document_path string|nil The document file path
--- @return string error_message Localized error message for display
function Notebook.getPathError(document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return _("Notebooks are only available for single-book chats")
    end
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") == "custom" and not features.notebook_custom_path then
        return T(_("Custom notebook folder not set.\n\nPlease set a folder in %1."),
            require("koassistant.ui.settings_schema").pathOf("notebook_save_location_dropdown"))
    end
    return _("No notebook available for this document")
end

--- Check if notebook exists for a document
--- @param document_path string The document file path
--- @return boolean exists Whether the notebook file exists
function Notebook.exists(document_path)
    local path = Notebook.getPath(document_path)
    if not path then return false end
    local attr = lfs.attributes(path)
    -- A book without a link whose generated name is another book's file has
    -- no notebook yet: create() gives it the next free name
    if attr and attr.mode == "file" then return Notebook.ownsPath(document_path, path) end
    -- Lazy sidecar migration only applies in sidecar mode
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") == "sidecar" then
        return migrateSidecarIfNeeded(document_path, path, "koassistant_notebook.md")
    end
    return false
end

--- Get current page info from ReaderUI
--- Extracts page number, progress percentage, and chapter title
--- @param ui table|nil ReaderUI instance (optional, will use ReaderUI.instance if not provided)
--- @param expected_file string|nil the book the entry is for: a reader open on another file lends no page
--- @return table page_info Table with page, progress, chapter, timestamp fields
function Notebook.getPageInfo(ui, expected_file)
    local info = {
        page = nil,
        total_pages = nil,
        progress = nil,
        chapter = nil,
        timestamp = os.date("%Y-%m-%d %H:%M:%S"),
    }

    -- Use passed ui or try to get from ReaderUI.instance
    local reader_ui = ui
    if not reader_ui then
        local ReaderUI = require("apps/reader/readerui")
        reader_ui = ReaderUI.instance
    end
    -- A chat about a closed book beside an open one used to record the open
    -- book's page, progress and chapter in the other book's notebook (B445)
    if expected_file and reader_ui and reader_ui.document and reader_ui.document.file ~= expected_file then
        reader_ui = nil
    end

    if reader_ui and reader_ui.document then
        -- Get total pages
        info.total_pages = reader_ui.document.info and reader_ui.document.info.number_of_pages

        info.page = require("koassistant.request.context_extractor").currentPage(reader_ui)

        -- Get progress percentage
        if info.page and info.total_pages and info.total_pages > 0 then
            info.progress = math.floor((info.page / info.total_pages) * 100)
        end

        -- Get chapter title from TOC
        if reader_ui.toc and info.page then
            info.chapter = reader_ui.toc:getTocTitleByPage(info.page)
        end
    end

    return info
end

--- Format a notebook entry
--- Creates a clean, readable markdown entry optimized for external editors (Obsidian, etc.)
---
--- Entry format (each section separated by blank line for markdown paragraph breaks):
---   **[2026-01-31 14:30:00]**
---
---   Page 42 (15%) • Chapter Title
---
---   **Explain** • claude-sonnet-4-20250514
---
---   **Highlighted:**
---   > The selected passage as blockquote
---
---   **User:** additional input (only if user typed something)
---
---   **KOAssistant:**
---   AI's response here
---
---   ---
---
--- Content tiers:
---   - response: Just the AI response
---   - qa: Highlighted text + user input (if any) + response
---   - full_qa: qa plus anything the reader attached via the Attach chip
---     (no book info — notebooks are book-specific)
---
--- @param data table Entry data: action_name, highlighted_text, follow_up, response,
---   model_name, attachments
--- @param page_info table Page info from getPageInfo()
--- @param content_format string "response" | "qa" | "full_qa" (default: "full_qa", the schema default)
--- @return string entry The formatted markdown entry
function Notebook.formatEntry(data, page_info, content_format)
    content_format = content_format or "full_qa"
    local parts = {}

    -- Line 1: Date and time (bold)
    table.insert(parts, "**[" .. page_info.timestamp .. "]**")
    table.insert(parts, "")  -- Blank line for markdown paragraph break

    -- Line 2: Page info and chapter (if available)
    local location_parts = {}
    if page_info.page then
        local page_str = "Page " .. page_info.page
        if page_info.progress then
            page_str = page_str .. " (" .. page_info.progress .. "%)"
        end
        table.insert(location_parts, page_str)
    end
    if page_info.chapter then
        table.insert(location_parts, page_info.chapter)
    end
    if #location_parts > 0 then
        table.insert(parts, table.concat(location_parts, " • "))
        table.insert(parts, "")  -- Blank line for markdown paragraph break
    end

    -- Line 3: Action name (bold) with optional model name
    local action_line = "**" .. (data.action_name or "KOAssistant Chat") .. "**"
    if data.model_name and data.model_name ~= "" then
        action_line = action_line .. " • " .. data.model_name
    end
    table.insert(parts, action_line)
    table.insert(parts, "")  -- Blank line before content

    -- Highlighted text as blockquote (qa and full_qa only)
    if content_format ~= "response" and data.highlighted_text and data.highlighted_text ~= "" then
        table.insert(parts, "**Highlighted:**")
        -- Convert newlines in highlighted text to blockquote continuation
        local quoted_text = "> " .. data.highlighted_text:gsub("\n", "\n> ")
        table.insert(parts, quoted_text)
        table.insert(parts, "")
    end

    -- Anything the reader attached via the Attach chip (full_qa only — this is the
    -- one thing that makes full_qa differ from qa)
    if content_format == "full_qa" and data.attachments and #data.attachments > 0 then
        table.insert(parts, "**Attached:**")
        for _idx, attachment in ipairs(data.attachments) do
            table.insert(parts, attachment)
            table.insert(parts, "")
        end
    end

    -- User's additional input (only if provided)
    if content_format ~= "response" and data.follow_up and data.follow_up ~= "" then
        table.insert(parts, "**User:** " .. data.follow_up)
        table.insert(parts, "")
    end

    -- AI Response with label
    if data.response and data.response ~= "" then
        table.insert(parts, "**KOAssistant:**")
        table.insert(parts, data.response)
        table.insert(parts, "")
    end

    -- Entry separator
    table.insert(parts, "---")
    table.insert(parts, "")

    return table.concat(parts, "\n")
end

-- The last characters of a file ("" where there is none)
local function endOf(path)
    local file = io.open(path, "rb")
    if not file then return "" end
    file:seek("set", math.max(0, (file:seek("end") or 0) - 200))
    local text = file:read("*all") or ""
    file:close()
    return text
end

--- Append entry to notebook file, on a line of its own whatever stands above it
--- Creates sidecar directory if needed
--- @param notebook_path string Full path to the notebook file
--- @param entry string Formatted entry text to append
--- @return boolean success Whether the append succeeded
--- @return string|nil error Error message if failed
function Notebook.append(notebook_path, entry)
    if not notebook_path then
        return false, "No notebook path"
    end

    -- Ensure sidecar directory exists
    local util = require("util")
    local dir = notebook_path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end

    local file, err = io.open(notebook_path, "a")
    if not file then
        logger.err("KOAssistant Notebook: Failed to open file:", err)
        return false, "Failed to open: " .. (err or "unknown")
    end

    local wrote = file:write(gapBefore(entry, endOf(notebook_path)) .. entry)
    local closed = file:close()
    if not wrote or not closed then
        logger.err("KOAssistant Notebook: Failed to write the entry (full card?)")
        return false, "Failed to write the entry"
    end
    return true, nil
end

--- Format a raw text snippet as a notebook entry (no AI involvement)
--- Pure function (unit-tested). Reader-origin snippets (page_info with a page) get a
--- position-carrying header; other origins keep the legacy "*Note (timestamp):*" one.
--- Raw English labels match formatEntry's style (notebook content is not localized).
--- @param text string The snippet text
--- @param page_info table|nil Page info from getPageInfo() (page/progress/chapter)
--- @param timestamp string|nil Timestamp override (defaults to now; injectable for tests)
--- @return string entry The formatted markdown entry (leading separator included)
function Notebook.formatSnippet(text, page_info, timestamp)
    local ts = timestamp or os.date("%Y-%m-%d %H:%M")
    local header
    if page_info and page_info.page then
        local parts = { "Page " .. page_info.page }
        if page_info.progress then
            table.insert(parts, page_info.progress .. "%")
        end
        if page_info.chapter and page_info.chapter ~= "" then
            table.insert(parts, page_info.chapter)
        end
        table.insert(parts, ts)
        header = "*Highlight (" .. table.concat(parts, " • ") .. "):*"
    else
        header = "*Note (" .. ts .. "):*"
    end
    return "\n---\n\n" .. header .. "\n\n" .. text .. "\n"
end

-- Tell the sync between devices that a notebook was changed here
-- @param what see BookSync.touched
local function touched(document_path, what)
    require("koassistant.storage.book_sync").touched(document_path, "notebooks", what)
end

-- Keep the notebook index fresh (same bookkeeping as the chat-save path)
local function noteStats(document_path)
    local stats = Notebook.getStats(document_path)
    if stats then
        local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
        index[document_path] = stats
        G_reader_settings:saveSetting("koassistant_notebook_index", index)
    end
end

--- Add a finished entry to a book's notebook: THE way a passage or a quiz's
--- results get there (never Notebook.append on a path of the caller's own:
--- in vault mode that name can be another book's file). A book without a
--- notebook gets one first, and the list of notebooks is kept fresh.
--- @param document_path string|nil The document file path (nil/general/library → error)
--- @param entry string The formatted entry
--- @return boolean success
--- @return string|nil error User-displayable error message if failed
function Notebook.addEntry(document_path, entry)
    local notebook_path = Notebook.getPath(document_path)
    if not notebook_path then
        return false, Notebook.getPathError(document_path)
    end
    -- Auto-create notebook if needed (writes proper header/frontmatter).
    -- create/append return raw internal error strings — wrap them in a localized
    -- frame here so every error is user-displayable (getPathError messages
    -- above are already localized).
    if not Notebook.exists(document_path) then
        local ok, err = Notebook.create(document_path)
        if not ok then
            return false, T(_("Failed to create notebook: %1"), err or "unknown")
        end
        -- Re-resolve path after creation (vault mode may generate filename)
        notebook_path = Notebook.getPath(document_path)
        if not notebook_path then return false, Notebook.getPathError(document_path) end
    end
    local ok, err = Notebook.append(notebook_path, entry)
    if not ok then
        return false, T(_("Failed to save to notebook: %1"), err or "unknown")
    end
    touched(document_path)
    noteStats(document_path)
    G_reader_settings:flush()
    return true, nil
end

--- Append a raw text snippet to a book's notebook (auto-creates the notebook)
--- Storage-layer entry shared by the highlight-menu button and all selection popups;
--- UI feedback belongs to callers (ChatGPTViewer.appendSnippetToNotebook).
--- @param document_path string|nil The document file path (nil/general/library → error)
--- @param text string The snippet text
--- @param opts table|nil Options: page_info (reader origin), timestamp (tests)
--- @return boolean success
--- @return string|nil error User-displayable error message if failed
function Notebook.appendSnippet(document_path, text, opts)
    if not text or text == "" then
        return false, _("No text selected")
    end
    return Notebook.addEntry(document_path,
        Notebook.formatSnippet(text, opts and opts.page_info, opts and opts.timestamp))
end

--- Save chat to notebook (convenience function)
--- Extracts Q+A from history and formats as notebook entry
--- Only includes follow-up if user typed additional input (not the full structured message)
--- @param document_path string The document file path
--- @param history table MessageHistory object
--- @param highlighted_text string|nil Selected text (if any)
--- @param ui table|nil ReaderUI instance
--- @param content_format string|nil "response" | "qa" | "full_qa" (default: "full_qa", the schema default)
--- @param model_name string|nil Model name to include in entry (e.g. "claude-sonnet-4-20250514")
--- @return boolean success Whether save succeeded
--- @return string|nil error Error message if failed
function Notebook.saveChat(document_path, history, highlighted_text, ui, content_format, model_name)
    local notebook_path = Notebook.getPath(document_path)
    if not notebook_path then
        return false, "Notebook folder not configured"
    end

    -- Auto-create notebook if it doesn't exist (ensures proper header/frontmatter)
    if not Notebook.exists(document_path) then
        local ok, err = Notebook.create(document_path)
        if not ok then return false, err end
        -- Re-resolve path (vault mode may have generated collision-safe name)
        notebook_path = Notebook.getPath(document_path)
        if not notebook_path then return false, "Failed to resolve notebook path" end
    end

    local page_info = Notebook.getPageInfo(ui, document_path)
    content_format = content_format or "full_qa"

    -- Extract messages from history
    -- The message structure is:
    --   1. Context user message (is_context=true): Contains [Context], [Request], and [Additional user input] sections
    --   2. Display user message (is_context=false, optional): Just the raw additional input (if any)
    --   3. Assistant message: The AI response
    -- We need to get [Additional user input] from the FIRST (context) user message
    -- Attachments (Attach chip) ride as their OWN is_context messages after the
    -- context message — those are the "context messages" (plural) the full_qa
    -- setting promises, and they used to be dropped on the floor here.
    -- Scoped to the FIRST exchange, matching where context_user_message (and so the
    -- rendered follow_up) comes from. A multi-turn chat saves as first-question +
    -- last-answer, so pooling attachments from every round would print a later
    -- round's attachment next to the first round's question.
    local messages = history:getMessages() or {}
    local context_user_message, response = nil, nil
    local attachments = {}

    for _idx, msg in ipairs(messages) do
        if msg.role == "user" then
            -- Get the FIRST user message (context one) which contains [Additional user input]
            if not context_user_message then
                context_user_message = msg.content
            elseif msg.is_context and msg.content and msg.content ~= ""
                and not response then
                table.insert(attachments, msg.content)
            end
        elseif msg.role == "assistant" then
            -- Get the last assistant response
            response = msg.content
        end
    end

    -- Extract only the user's additional input (follow-up question)
    -- This strips the [Context], [Request] labels that are meant for the AI
    local follow_up = extractAdditionalInput(context_user_message)

    -- Determine the actual highlighted text to use
    -- The passed highlighted_text might be:
    --   1. Actual selected text (good)
    --   2. The line that names the work, which a run about the whole book holds
    --      in its place ("Title: ... Author: ...", main.lua's bookContextString)
    --   3. nil (no selection)
    -- For case 2, try to extract actual selected text from context message
    local actual_highlighted = highlighted_text
    if highlighted_text then
        -- A passage that begins like that line stands in the request itself
        local request = context_user_message or ""
        local names_the_work = highlighted_text:match("^Title:")
            and (not request:find(highlighted_text, 1, true)
                or request:find("[Context]\n" .. highlighted_text, 1, true))
        -- Check if it looks like book metadata rather than actual highlighted text
        local looks_like_metadata = names_the_work or
                                    highlighted_text:match("^Book:%s*\"") or
                                    highlighted_text:match("^From%s*\"")
        if looks_like_metadata then
            -- Try to extract actual selected text from context message
            local extracted = extractSelectedText(context_user_message)
            if extracted then
                actual_highlighted = extracted
            else
                -- It's just metadata with no selection, don't show as highlighted
                actual_highlighted = nil
            end
        end
    end

    local entry = Notebook.formatEntry({
        follow_up = follow_up,
        response = response or "",
        action_name = history.prompt_action,
        highlighted_text = actual_highlighted,
        model_name = model_name,
        attachments = attachments,
    }, page_info, content_format)

    local ok, err = Notebook.append(notebook_path, entry)
    if ok then touched(document_path) end
    return ok, err
end

--- Read notebook content
--- @param document_path string The document file path
--- @return string|nil content The notebook content or nil if not found
function Notebook.read(document_path)
    local path = Notebook.getPath(document_path)
    if not path or not Notebook.ownsPath(document_path, path) then return nil end

    local file = io.open(path, "r")
    if not file then
        -- Lazy sidecar migration only applies in sidecar mode
        local features = getFeatures()
        if (features.notebook_save_location or "sidecar") == "sidecar" then
            if migrateSidecarIfNeeded(document_path, path, "koassistant_notebook.md") then
                file = io.open(path, "r")
            end
        end
        if not file then return nil end
    end

    local content = file:read("*all")
    file:close()
    -- Strip YAML frontmatter (vault mode adds it for Obsidian, not needed for display/context)
    return Notebook.stripFrontmatter(content)
end

--- A notebook's text without the header this plugin writes at its top: the
--- line "# Notebook: <the book's title>" and the rule under it (B727). Only
--- that first line, as create() writes it; a heading the reader wrote further
--- down is theirs.
--- @param content string|nil
--- @return string|nil
function Notebook.stripHeader(content)
    if type(content) ~= "string" then return content end
    local rest = content:match("^%s*# Notebook: [^\n]*\n%s*%-%-%-[ \t\r]*\n(.*)$")
        or content:match("^%s*# Notebook: [^\n]*\n(.*)$")
        or content:match("^%s*# Notebook: [^\n]*$") and ""
    if rest == nil then return content end
    return (rest:gsub("^%s+", ""))
end

--- The notebook as a request carries it (B727): its entries, without the
--- plugin's own header. That header names the book, and with Book info on
--- None nothing the plugin writes may; with any other level the request's
--- book line already names it, and the section's own label says what the
--- text is. A notebook that holds nothing but its header is an empty one.
--- Every path that sends the notebook reads it here; read() is for showing it.
--- @param document_path string The document file path
--- @return string|nil content
function Notebook.readForRequest(document_path)
    return Notebook.stripHeader(Notebook.read(document_path))
end

--- Get file stats for index
--- Includes filename field in vault/central mode for fast index lookups
--- @param document_path string The document file path
--- @return table|nil stats Table with size, modified, and optional filename
function Notebook.getStats(document_path)
    local path = Notebook.getPath(document_path)
    if not path or not Notebook.ownsPath(document_path, path) then return nil end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then return nil end

    local stats = {
        size = attr.size,
        modified = attr.modification,
    }

    -- Include filename for vault mode (enables fast path resolution in getPath)
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") ~= "sidecar" then
        stats.filename = path:match("([^/]+)$")
    end

    return stats
end

--- Refresh the notebook index entry for one document (sidecar mode).
--- Read-driven heal (issue #92): used by heal-on-open and the index rebuilder;
--- writes the index only when the entry changed (the regular index writers are
--- not change-detected and would flush settings on every book open).
--- In a folder of notebooks one book at a time is linked to a file that is its by the name; the
--- rebuilder's look at all of them is scanAndRebuildIndex.
--- @param document_path string The document file path
--- @param opts table|nil { no_flush = true } to skip G_reader_settings:flush()
function Notebook.refreshIndexEntry(document_path, opts)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return
    end
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") ~= "sidecar" then
        if not (opts and opts.no_flush) and settle(document_path) then G_reader_settings:flush() end
        return
    end

    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    local prev = index[document_path]

    -- exists() also performs the lazy cross-mode sidecar migration
    if Notebook.exists(document_path) then
        local stats = Notebook.getStats(document_path)
        if not stats then return end
        if prev and prev.modified == stats.modified and prev.size == stats.size then
            return
        end
        index[document_path] = stats
    else
        if not prev then return end
        index[document_path] = nil
    end

    G_reader_settings:saveSetting("koassistant_notebook_index", index)
    if not (opts and opts.no_flush) then
        G_reader_settings:flush()
    end
end

--- Create empty notebook with header (and frontmatter in vault mode)
--- In vault mode: generates filename with collision handling, links the book to it
--- @param document_path string The document file path
--- @return boolean success Whether creation succeeded
--- @return string|nil error Error message if failed
--- @return boolean|nil whether a file that was there already is its notebook now
function Notebook.create(document_path)
    local features = getFeatures()
    local location = features.notebook_save_location or "sidecar"

    -- Get metadata (shared for frontmatter, header, filename).
    -- Resolved via SafeDocSettings: this instance later WRITES the notebook ref,
    -- and a fresh instance for an open book would clobber metadata.lua (issue #72)
    local doc_settings = SafeDocSettings.resolve(document_path)
    local doc_props = SafeDocSettings.overlayCustomProps(doc_settings:readSetting("doc_props"), document_path)

    local notebook_path, final_filename
    if location == "sidecar" then
        notebook_path = Notebook.getPath(document_path)
    else
        -- Vault mode: generate filename, adopt existing on collision (relink)
        local base_dir = Notebook.getBaseDir(features)
        if not base_dir then return false, "No notebook directory configured" end
        final_filename = Notebook.generateFilename(document_path, doc_props)
        notebook_path = base_dir .. "/" .. final_filename
        -- A file of that name already there: adopt it when it may serve this
        -- book (the same book re-added, or a file made by hand); another book
        -- still at the path the file records keeps it, and this one takes the
        -- next free name
        if lfs.attributes(notebook_path, "mode") == "file" then
            if fileServes(notebook_path, document_path) then
                logger.info("KOAssistant Notebook: Adopting existing notebook")
                link(document_path, final_filename)
                return true, nil, true
            end
            final_filename = freeName(base_dir, final_filename)
            notebook_path = base_dir .. "/" .. final_filename
            logger.info("KOAssistant Notebook: name taken by another book")
        end
    end

    if not notebook_path then
        return false, "Invalid document path"
    end

    -- Build content
    local content_parts = {}

    -- YAML frontmatter (vault mode only)
    if location ~= "sidecar" then
        table.insert(content_parts, Notebook.generateFrontmatter(document_path, doc_props))
    end

    -- Book name for header
    local book_name = doc_props and (doc_props.display_title or doc_props.title) or nil
    if not book_name or book_name == "" then
        book_name = document_path:match("([^/]+)%.[^%.]+$") or "Unknown"
    end
    table.insert(content_parts, "# Notebook: " .. book_name .. "\n\n---\n\n")

    -- Ensure directory exists
    local util = require("util")
    local dir = notebook_path:match("(.*/)") or ""
    if dir ~= "" then
        util.makePath(dir)
    end

    local file, err = io.open(notebook_path, "w")
    if not file then
        logger.err("KOAssistant Notebook: Failed to create file:", err)
        return false, "Failed to create: " .. (err or "unknown")
    end

    local wrote = file:write(table.concat(content_parts, ""))
    local closed = file:close()
    if not wrote or not closed then
        logger.err("KOAssistant Notebook: Failed to write the new notebook (full card?)")
        return false, "Failed to write the new notebook"
    end

    if final_filename then link(document_path, final_filename) end
    touched(document_path, "begun")

    return true, nil
end

--- Strip YAML frontmatter from notebook content
--- @param content string Notebook content (may or may not have frontmatter)
--- @return string content Content with frontmatter removed
function Notebook.stripFrontmatter(content)
    return content and select(2, splitFront(content)) or ""
end

--- Resolve the notebook path for a document using a specific location setting
--- Used by migration to find files at old/new locations without changing the global setting
--- @param document_path string The document file path
--- @param location string "sidecar", "central", or "custom"
--- @param features table Features settings (for custom path)
--- @param index_entry table|nil Index entry with optional filename
--- @return string|nil path The resolved notebook file path
function Notebook.resolvePathForLocation(document_path, location, features, index_entry)
    if location == "sidecar" then
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/koassistant_notebook.md"
    end

    -- Vault/central mode
    local base_dir
    if location == "central" then
        local DataStorage = require("datastorage")
        base_dir = DataStorage:getDataDir() .. "/koassistant_notebooks"
    else
        base_dir = features.notebook_custom_path
    end
    if not base_dir then return nil end

    local linked = index_entry and index_entry.filename
    if not linked then
        -- The per-book ref (BookStore facade via SafeDocSettings)
        local ref = SafeDocSettings.resolve(document_path):readSetting("koassistant_notebook_ref")
        linked = ref and ref.filename
    end
    return fileIn(base_dir, document_path, linked)
end

--- Migrate all notebooks from one location to another
--- Handles frontmatter add/strip, filename generation, DocSettings refs, index updates
--- @param from_location string Old location setting ("sidecar", "central", "custom")
--- @param to_location string New location setting ("sidecar", "central", "custom")
--- @param features table Current features settings (contains paths)
--- @return number moved Count of successfully moved notebooks
--- @return number failed Count of failed moves
-- Writes the whole content and proves it landed (the write and the close
-- succeed and the size on disk matches) before a caller may remove the file
-- it replaces: with buffered io a full card fails at close, and a cut copy
-- replaced the only good notebook while the move reported success (sweep
-- 2026-11-06). A partial file is removed.
local function writeWhole(path, content)
    local file = io.open(path, "w")
    if not file then return false end
    local wrote = file:write(content)
    local closed = file:close()
    if wrote and closed and lfs.attributes(path, "size") == #content then
        return true
    end
    os.remove(path)
    return false
end
Notebook._writeWhole = writeWhole

function Notebook.migrateAll(from_location, to_location, features)
    local util = require("util")
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})

    -- Phase 1: Collect all notebooks and their content from old location
    local notebooks = {}
    for doc_path, entry in pairs(index) do
        local old_path = Notebook.resolvePathForLocation(doc_path, from_location, features, entry)
        -- (a book that is linked to none, as one whose notebook lies beside it: never another book's)
        if old_path and (from_location == "sidecar" or old_path:match("[^/]+$") == entry.filename
                or fileServes(old_path, doc_path)) then
            local file = io.open(old_path, "r")
            if file then
                local content = file:read("*all")
                file:close()
                table.insert(notebooks, {
                    doc_path = doc_path,
                    content = content,
                    old_path = old_path,
                })
            end
        end
    end

    -- Phase 2: Write to new locations
    local moved, failed = 0, 0
    local new_index = {}

    for _idx, nb in ipairs(notebooks) do
        local ok = false
        local new_path

        if to_location == "sidecar" then
            -- Write to sidecar (strip frontmatter)
            new_path = Notebook.resolvePathForLocation(nb.doc_path, "sidecar", features)
            if new_path then
                local dir = new_path:match("(.*/)") or ""
                if dir ~= "" then util.makePath(dir) end
                local clean_content = Notebook.stripFrontmatter(nb.content)
                if writeWhole(new_path, clean_content) then
                    ok = true
                    -- Remove DocSettings ref (no longer needed in sidecar mode)
                    local ds = SafeDocSettings.resolve(nb.doc_path)
                    ds:delSetting("koassistant_notebook_ref")
                    ds:flush()
                end
            end
        else
            -- Write to vault/central (add frontmatter if missing)
            local base_dir
            if to_location == "central" then
                local DataStorage = require("datastorage")
                base_dir = DataStorage:getDataDir() .. "/koassistant_notebooks"
            else
                base_dir = features.notebook_custom_path
            end

            if base_dir then
                util.makePath(base_dir)
                local ds = SafeDocSettings.resolve(nb.doc_path)
                local doc_props = SafeDocSettings.overlayCustomProps(ds:readSetting("doc_props"), nb.doc_path)
                local filename = Notebook.generateFilename(nb.doc_path, doc_props)
                new_path = base_dir .. "/" .. filename

                -- Handle collision
                local stem = filename:match("^(.+)%.md$") or filename
                local counter = 1
                while lfs.attributes(new_path, "mode") == "file" do
                    counter = counter + 1
                    filename = stem .. " (" .. counter .. ").md"
                    new_path = base_dir .. "/" .. filename
                end

                -- Prepare content: add frontmatter if not already present
                local front, rest = splitFront(nb.content)
                front = front ~= "" and withBook(front, nb.doc_path)
                    or Notebook.generateFrontmatter(nb.doc_path, doc_props)

                if writeWhole(new_path, front .. rest) then
                    ok = true
                    -- Store DocSettings ref
                    ds:saveSetting("koassistant_notebook_ref", {
                        filename = filename,
                        created = os.time(),
                    })
                    ds:flush()
                end
            end
        end

        if ok then
            -- Remove old file
            os.remove(nb.old_path)
            moved = moved + 1
            -- Update index entry
            local new_entry = {
                modified = os.time(),
                size = lfs.attributes(new_path, "size") or 0,
            }
            if to_location ~= "sidecar" then
                new_entry.filename = new_path:match("([^/]+)$")
            end
            new_index[nb.doc_path] = new_entry
            -- (the same notebook at another place: what is taken out of it since its last sync still is)
            require("koassistant.storage.book_sync").notebookMoved(nb.doc_path,
                from_location ~= "sidecar" and nb.old_path or nil, to_location ~= "sidecar" and new_path or nil)
        else
            failed = failed + 1
            -- Keep old index entry for failed items
            new_index[nb.doc_path] = index[nb.doc_path]
        end
    end

    -- Phase 3: Save updated index
    G_reader_settings:saveSetting("koassistant_notebook_index", new_index)
    G_reader_settings:flush()

    return moved, failed
end

-- The KOAssistant notebooks folder: the "KOAssistant folder" save location,
-- and where a deleted book's notebook is kept whatever the save location is
local function centralDir()
    return require("datastorage"):getDataDir() .. "/koassistant_notebooks"
end

--- A deleted book's notebook, kept (B756). The notebook is the one file of a
--- book's that can hold the reader's own writing, and KOReader's own per-book
--- notebook file outlives a deletion too: a notebook beside its book is moved
--- into the KOAssistant notebooks folder under the book's name, with the
--- front matter a notebook there carries (title, author, the path the book
--- had). The Notebooks list shows it (keptNotebooks), and a notebook made for
--- the same book in that folder later adopts it (fileServes). Never over
--- another file; the book-side file is removed only once the copy is proven
--- whole; a notebook that holds nothing but the header this plugin writes is
--- not kept.
--- @param document_path string the deleted book's path
--- @param sidecar_file string the notebook file beside it
--- @return string|nil kept_path
--- @return string|nil reason "empty" (nothing to keep), or what failed
function Notebook.keepDeleted(document_path, sidecar_file)
    local file = io.open(sidecar_file, "rb")
    if not file then return nil, "unreadable" end
    local content = file:read("*all") or ""
    file:close()
    if (Notebook.stripHeader(Notebook.stripFrontmatter(content)) or ""):match("^%s*$") then
        return nil, "empty"
    end
    local base_dir = centralDir()
    require("util").makePath(base_dir)
    local filename = Notebook.generateFilename(document_path)
    if lfs.attributes(base_dir .. "/" .. filename, "mode") ~= nil then
        filename = freeName(base_dir, filename)
    end
    local front, rest = splitFront(content)
    front = front ~= "" and withBook(front, document_path) or Notebook.generateFrontmatter(document_path)
    local kept_path = base_dir .. "/" .. filename
    if not writeWhole(kept_path, front .. rest) then return nil, "write failed" end
    os.remove(sidecar_file)
    return kept_path
end

--- The notebooks whose book is not on this device (B756): the files of the
--- KOAssistant notebooks folder, and of the folder in use when that is
--- another one, that record a book no file stands at and that no book of the
--- index is linked to. A deleted book's notebook is one (keepDeleted), and so
--- is the notebook a deleted book left in that folder. For the Notebooks
--- list: it reads the head of each such file, nothing more.
--- @return table list of { path, filename, book_path, title, author, modified, size }
function Notebook.keptNotebooks()
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    local linked = {}
    for _doc, entry in pairs(index) do
        if type(entry) == "table" and entry.filename then linked[entry.filename] = true end
    end
    local list, seen_dir = {}, {}
    local function scan(dir)
        if not dir or seen_dir[dir] or lfs.attributes(dir, "mode") ~= "directory" then return end
        seen_dir[dir] = true
        for filename in lfs.dir(dir) do
            -- a dot file is none of ours (macOS writes "._name.md" beside every copied file)
            if filename:match("%.md$") and filename:sub(1, 1) ~= "." and not linked[filename] then
                local path = dir .. "/" .. filename
                local attr = lfs.attributes(path)
                local front = attr and attr.mode == "file" and splitFront(headOf(path)) or ""
                local recorded = valueOf(front, "book_path")
                if recorded and lfs.attributes(recorded, "mode") == nil then
                    list[#list + 1] = {
                        path = path, filename = filename, book_path = recorded,
                        title = valueOf(front, "title") or (filename:gsub("%.md$", "")),
                        author = valueOf(front, "author"),
                        modified = attr.modification, size = attr.size,
                    }
                end
            end
        end
    end
    scan(centralDir())
    scan(Notebook.getBaseDir())
    table.sort(list, function(a, b) return a.path < b.path end)
    return list
end

--- A kept notebook's text, for showing it: the file by its own path, without
--- the front matter
--- @param path string a path keptNotebooks listed
--- @return string|nil
function Notebook.readKept(path)
    local file = path and io.open(path, "r")
    if not file then return nil end
    local content = file:read("*all")
    file:close()
    return Notebook.stripFrontmatter(content)
end

-- ── In a backup ──────────────────────────────────────────────────────────────

local function wholeText(path)
    local file = path and io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*all")
    file:close()
    return text
end

--- Every notebook there is, as its file is.
--- @param also table|nil { [document_path] = true }: books to look at too. One that is linked to
---   no notebook has the file that would serve it (fileServes), if there is one
--- @return table { books = { [document_path] = text }, kept = { [file name] = text } of
---   the ones whose book is gone }
function Notebook.all(also)
    local out = { books = {}, kept = {} }
    for _idx, list in ipairs({ G_reader_settings:readSetting("koassistant_notebook_index") or {}, also or {} }) do
        for document_path in pairs(list) do
            if not out.books[document_path] and Notebook.exists(document_path) then
                out.books[document_path] = wholeText(Notebook.getPath(document_path))
            end
        end
    end
    for _idx, kept in ipairs(Notebook.keptNotebooks()) do out.kept[kept.filename] = wholeText(kept.path) end
    return out
end

-- A notebook's text in its three parts: the front matter, the line that names the book with the
-- rule under it, what was written into it
local function partsOf(text)
    local front, rest = splitFront(text)
    local body = Notebook.stripHeader(rest)
    return front, rest:sub(1, #rest - #body), body
end

-- The three as one text again
local function compose(front, title, body)
    local top = front .. (title ~= "" and front:sub(-1) == "-" and "\n" or "") .. title
    return body == "" and top or top .. gapBefore(body, top) .. body
end

--- How many characters the lines take that this plugin writes at a notebook's top: what the
--- reader types belongs behind them.
function Notebook.topLength(text)
    local front, title = partsOf(text)
    local top = front .. title
    return text:sub(1, #top) == top and #require("util").splitToChars(top) or 0
end

-- (never half a file, whatever happens; and a symbolic link stays one, to a file that is written)
local function replace(path, text)
    path = require("ffi/util").realpath(path) or path
    return writeWhole(path .. ".tmp", text) and os.rename(path .. ".tmp", path) or false
end

-- What leads from a book to its notebook (vault/central modes keep a pointer with the
-- book; it used to outlive the file: storage sweep 2026-09-03)
local function unlink(document_path)
    SafeDocSettings.resolve(document_path):saveSetting("koassistant_notebook_ref", nil)
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    index[document_path] = nil
    G_reader_settings:saveSetting("koassistant_notebook_index", index)
end

-- The file of a book's notebook, made where there is none.
-- @return string|nil path, boolean whether it was made, boolean whether it is the book's own:
--   one that only has the name of its notebook (made by hand, or for a book that is gone)
--   must lose nothing
local function fileFor(document_path)
    local linked, new = linkedFilename(document_path), not Notebook.exists(document_path)
    if new then
        -- (a link to a file that is gone would be believed before the file that is there)
        if linked then unlink(document_path) end
        local ok, _err, was_there = Notebook.create(document_path)
        if not ok then return nil end
        new = not was_there
    else
        settle(document_path)
    end
    local path = Notebook.getPath(document_path)
    return path, new, not Notebook.getBaseDir() or new or path:match("[^/]+$") == linked
        or recordedBookPath(path) == document_path
end

--- Give a book the notebook a backup holds, in the place and the form notebooks have here
--- (the caller writes KOReader's settings, which have the index, to the disk).
--- @param document_path string the book, on this device
--- @param text string the file as `all` read it
--- @param merge boolean what only this device's notebook has stays (NotebookJoin). So it does
---   in a file that is not the book's own (fileFor)
--- @param before function(file, made) called before the file is written; made = there was
---   none, and there is one now
--- @return boolean whether it was written
function Notebook.bring(document_path, text, merge, before)
    local path, new, is_own = fileFor(document_path)
    if not path then return false end
    before(path, new)
    local here = wholeText(path)
    if not here then return false end
    local front, title, mine = partsOf(here)
    local their_front, their_title, theirs = partsOf(text)
    -- The front matter is this device's, for the path in it. A notebook that is new
    -- here takes the other lines of the backup's: a reader's own properties
    if new and front ~= "" and their_front ~= "" then front = their_front end
    if front ~= "" then front = withBook(front, document_path) end
    if (merge or not is_own) and mine:find("%S") then
        theirs = require("koassistant.chat.notebook_join").join(mine, theirs)
    else
        title = their_title
    end
    local out = compose(front, title, theirs)
    if out ~= here and not replace(path, out) then return false end
    touched(document_path)
    noteStats(document_path)
    return true
end

--- The entries of a copy of a book's notebook that a file sync put aside (BookSync.takeCopies)
--- join the notebook's.
--- @param file string the copy
--- @return boolean whether they are there
function Notebook.take(document_path, file)
    local text = wholeText(file)
    return text ~= nil and Notebook.bring(document_path, text, true, function() end)
end

-- ── In the sync between devices (BookSync: Parts.notebooks) ──────────────────

--- The file of the notebook a book has, found without opening the book's metadata: a sync
--- asks it of every book.
--- @return string|nil whether it is there is not looked at
function Notebook.fileOf(document_path)
    local base_dir = Notebook.getBaseDir()
    if not base_dir then return Notebook.getPath(document_path) end
    local linked = linkedFilename(document_path,
        require("koassistant.storage.book_store").settings(document_path, nil, { no_migrate = true }))
    return linked and base_dir .. "/" .. linked
end

--- What is written into a book's notebook, without what this device has at its top: the front
--- matter, with the book's path in it, and the line that names the book.
--- @return string|nil nil = the book has none; string|nil why it cannot be told
function Notebook.textOf(document_path)
    local features = getFeatures()
    if features.notebook_save_location == "custom"
            and lfs.attributes(features.notebook_custom_path or "", "mode") ~= "directory" then
        return nil, "no_notebook_folder"
    end
    settle(document_path)
    if not Notebook.exists(document_path) then return nil end
    local text = wholeText(Notebook.getPath(document_path))
    if not text then return nil, "unreadable_here" end
    -- (a file with nothing in it, not even those lines, is what a failed write leaves)
    if text == "" then return nil end
    return (select(3, partsOf(text)))
end

--- Write into a book's notebook what `textOf` gave on another device. A book without one gets it.
--- @param seen string|nil what `textOf` gave here before the two became one (nil = there was none).
---   Where the file says something else, that is in neither: it stays too
--- @return boolean whether it is there; boolean whether the file has more than `body` now
function Notebook.setText(document_path, body, seen)
    local path, new = fileFor(document_path)
    local here = path and wholeText(path)
    if not here then return false, false end
    local front, title, mine = partsOf(here)
    local has_more = not new and mine ~= (seen or "")
    if has_more then
        local NotebookJoin = require("koassistant.chat.notebook_join")
        body = NotebookJoin.join(mine, body, seen and NotebookJoin.prints(seen))
    end
    if body ~= mine then
        if front ~= "" then front = withBook(front, document_path) end
        if not replace(path, compose(front, title, body)) then return false, false end
    end
    touched(document_path)
    noteStats(document_path)
    return true, has_more
end

--- Whether a book's notebook is open to be edited, in our editor or in KOReader's: Save writes
--- the whole text as that window has it. (Both have the file's name on top)
function Notebook.isBeingEdited(document_path)
    local path = Notebook.getPath(document_path)
    local name = path and path:match("[^/]+$")
    for _idx, shown in ipairs(require("ui/uimanager")._window_stack or {}) do
        local widget = shown.widget
        if name and type(widget) == "table" and widget.save_callback and widget.title == name then return true end
    end
    return false
end

--- Save what the reader wrote in our editor.
--- @param path string the file it was opened from
--- @return boolean
function Notebook.save(document_path, path, text)
    if not replace(path, text) then return false end
    -- (emptied by the reader, to the last line: as good as deleted)
    touched(document_path, text == "" and "deleted" or nil)
    return true
end

--- Delete a book's notebook and what points to it (the caller writes KOReader's settings,
--- which have the index, to the disk).
function Notebook.remove(document_path)
    local path = Notebook.getPath(document_path)
    if path and Notebook.ownsPath(document_path, path) then
        local ok, err = os.remove(path)
        if not ok then logger.warn("KOAssistant Notebook: Failed to delete:", err) end
    end
    unlink(document_path)
    touched(document_path, "deleted")
end

--- A backup's notebook whose book was gone there: into the KOAssistant notebooks folder,
--- beside another one of its name.
--- @param before function called with the file before it is written
--- @return boolean whether it is there now
function Notebook.bringKept(filename, text, before)
    local base_dir = centralDir()
    filename = filename:match("([^/]+)$")
    if wholeText(base_dir .. "/" .. filename) == text then return true end
    require("util").makePath(base_dir)
    if lfs.attributes(base_dir .. "/" .. filename, "mode") then filename = freeName(base_dir, filename) end
    local path = base_dir .. "/" .. filename
    before(path)
    return writeWhole(path, text)
end

--- Scan vault directory and rebuild missing index entries
--- Recovery mechanism for when index gets wiped/corrupted
--- Only works for vault/central mode (single directory to scan)
--- @param base_dir string|nil Override base directory (for scanning old locations during migration)
--- @return number count Number of entries rebuilt
function Notebook.scanAndRebuildIndex(base_dir)
    if not base_dir then
        base_dir = Notebook.getBaseDir()
    end
    if not base_dir then return 0 end

    local dir_attr = lfs.attributes(base_dir)
    if not dir_attr or dir_attr.mode ~= "directory" then return 0 end

    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    local count, linked = 0, {}
    for _doc, entry in pairs(index) do
        if type(entry) == "table" and entry.filename then linked[entry.filename] = true end
    end

    for filename in lfs.dir(base_dir) do
        -- (a dot file is none of ours; one that a book is linked to is that book's, whatever path is in it)
        if filename:match("%.md$") and filename:sub(1, 1) ~= "." and not linked[filename] then
            local filepath = base_dir .. "/" .. filename
            local attr = lfs.attributes(filepath)
            local book_path = attr and attr.mode == "file" and recordedBookPath(filepath)
            if book_path and not index[book_path] then
                index[book_path] = {
                    modified = attr.modification,
                    size = attr.size,
                    filename = filename,
                }
                count = count + 1
            end
        end
    end

    if count > 0 then
        G_reader_settings:saveSetting("koassistant_notebook_index", index)
        G_reader_settings:flush()
        logger.info("KOAssistant Notebook: Rebuilt", count, "index entries from vault scan")
    end

    return count
end

return Notebook
