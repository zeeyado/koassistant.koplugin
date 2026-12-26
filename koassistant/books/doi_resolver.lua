--- DOI (Digital Object Identifier) extraction and resolution.
--- Extracts DOIs from document metadata, the file's name, its first page, and the
--- plugin's per-book file, where what the first page says is kept (the DOI, and
--- whether it is a paper's page: koassistant/books/type_signs.lua).
--- Used by buildBookMetadata() for {doi_clause}, and by ofText() for whoever asks
--- what a text is (BookSettings.resolveType).

local TypeSigns = require("koassistant.books.type_signs")

local DOIResolver = {}

-- How many pages of a text that flows are its first page: about what a page of
-- print holds, the cover's one before it
local FIRST_PAGES = 3

--- Match a DOI pattern in text.
--- @param text string|nil Text to search
--- @return string|nil The matched DOI, or nil
function DOIResolver.matchDOI(text)
    if not text or text == "" then return nil end
    local doi = text:match("10%.%d%d%d%d%d?%d?%d?%d?%d?/[^%s,;\"'%)%]>]+")
    if doi then
        -- Strip what follows a question mark: no DOI has one, a web address it
        -- stands in does (JSTOR's covers print "10.2307/123?seq=1&cid=...")
        doi = doi:gsub("%?.*$", "")
        -- Strip trailing punctuation that's likely not part of the DOI
        doi = doi:gsub("[%.%)%]};,]+$", "")
        return doi
    end
    return nil
end

--- Extract DOI from document properties.
--- Checks identifiers (EPUB), description (PDF), and keywords fields.
--- @param doc_props table|nil Document properties table
--- @return string|nil The extracted DOI, or nil
function DOIResolver.extractDOI(doc_props)
    if not doc_props then return nil end
    return DOIResolver.matchDOI(doc_props.identifiers)
        or DOIResolver.matchDOI(doc_props.description)
        or DOIResolver.matchDOI(doc_props.keywords)
end

-- The first page of the open text: its words, and its lines one by one
local function firstPage(document)
    if document.info and document.info.has_pages == false then
        local last = math.min(FIRST_PAGES, tonumber(document.info.number_of_pages) or FIRST_PAGES)
        local text = require("koassistant.request.context_extractor").rangeText(document, 1, last)
        local lines = {}
        for line in text:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
        return text, lines
    end
    return require("koassistant.request.fixed_page").textAndLines(document, 1)
end

--- What the first page of the open text says: the DOI printed there, or arXiv's
--- number as one, and whether it is a paper's first page.
--- Text is extracted locally and discarded, only these two are returned.
--- @param document table KOReader document object
--- @return string|nil The extracted DOI, or nil
--- @return boolean
function DOIResolver.readFirstPage(document)
    local ok, text, lines = pcall(firstPage, document)
    if not ok then return nil, false end
    -- (arXiv's first: the number down the side is this paper's, a DOI in the text
    -- of one can be another's)
    return TypeSigns.arxivDOI(text) or DOIResolver.matchDOI(text), TypeSigns.isPapersPage(lines)
end

-- What a text's metadata and its file's name say
local function fromFile(file, doc_props)
    return DOIResolver.extractDOI(doc_props) or TypeSigns.arxivDOIOfName(file)
end

--- Resolve DOI for a document using all available sources.
--- Check order: what is kept with the book → metadata fields → the file's name →
--- the first page. The page is looked at once for a book, by the first version that
--- knows its signs (key koassistant_first_page: "paper", or false).
--- @param file string|nil Document file path (for caching via standalone DocSettings)
--- @param doc_props table|nil Document properties (raw preferred)
--- @param document table|nil KOReader document object (for the first page; nil when book not open)
--- @param live_doc_settings table|nil Shared KOReader doc_settings (use when book is open to
---   avoid race with KOReader's own save; nil triggers standalone DocSettings:open)
--- @return string|nil The resolved DOI, or nil
function DOIResolver.resolveDOI(file, doc_props, document, live_doc_settings)
    -- Get or open doc_settings for cache read/write
    -- When book is open: use the live doc_settings (persists with KOReader's save)
    -- When book not open: standalone instance (safe since KOReader isn't using it).
    -- SafeDocSettings resolves the live instance even when the caller passed nil
    -- while the book is open — a standalone instance would then clobber
    -- metadata.lua on flush (issue #72)
    -- Track 37: the DOI cache key lives in the plugin's own per-book file, so
    -- the DocSettings is wrapped (BookStore facade) and flushing it never
    -- rewrites metadata.lua.
    local settings = live_doc_settings and require("koassistant.storage.book_store").wrap(live_doc_settings, file)
    local settings_is_live = live_doc_settings ~= nil
    if not settings and file then
        local ok, ds, is_live = pcall(function()
            return require("koassistant.storage.doc_settings").resolve(file)
        end)
        if ok then
            settings, settings_is_live = ds, is_live
        end
    end
    local function keep(values)
        if not settings then return end
        for key, value in pairs(values) do settings:saveSetting(key, value) end
        -- A facade flush touches only our file; a raw live instance (no
        -- sidecar path resolvable) still persists with KOReader's save
        if not settings_is_live or settings._koa_facade then settings:flush() end
    end

    -- 1. What is kept (instant, avoids re-scanning); false = looked for, none found
    local kept = settings and settings:readSetting("koassistant_doi")
    if kept then return kept end

    -- 2. The metadata (identifiers → description → keywords) and the file's name.
    -- Read again each time where none was found: it is cheap, and a DOI added to
    -- the book's identifiers or description later is found (B421)
    local doi = fromFile(file, doc_props)
    if doi then
        keep({ koassistant_doi = doi })
        return doi
    end

    -- 3. The first page (only when the document is open: from the file browser
    -- nothing is kept, so that a later action on the open book can still find one)
    if document and not (settings and settings:readSetting("koassistant_first_page") ~= nil) then
        local of_paper = false
        -- (of a page saved from the web only a PDF's is read: what is printed on
        -- another's is as likely the DOI of a work it writes about)
        if not (TypeSigns.fromTheWeb(doc_props, file) and document.info and document.info.has_pages == false) then
            doi, of_paper = DOIResolver.readFirstPage(document)
        end
        keep({ koassistant_doi = doi or false, koassistant_first_page = of_paper and "paper" or false })
    end
    return doi
end

--- The DOI of a text as far as its file says it, for whoever has its settings alone:
--- the one kept with it, else what its metadata and its name say. Where it is the
--- open text its first page is read too, the first time anybody asks (what it said
--- is kept); for no other text is anything opened or written.
--- @param settings table|nil the text's settings (a group's and a folder's have none)
--- @return string|nil
function DOIResolver.ofText(settings)
    if not settings then return nil end
    local kept = settings:readSetting("koassistant_doi")
    if kept then return kept end
    local file, props = settings:readSetting("doc_path"), settings:readSetting("doc_props") -- raw-props: identifiers
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local ui = ok and type(ReaderUI) == "table" and ReaderUI.instance
    local document = ui and ui.document
    if not document or not file or document.file ~= file or not ui.doc_settings
            or settings:readSetting("koassistant_first_page") ~= nil
            -- (a text that flows has no pages before it is laid out)
            or not document.info or (tonumber(document.info.number_of_pages) or 0) < 1 then
        return fromFile(file, props)
    end
    local doi = DOIResolver.resolveDOI(file, props, document, ui.doc_settings)
    -- Reading the words of a text that flows takes the reader's selection off the
    -- page: it is drawn again
    local held = document.info.has_pages == false and ui.highlight and ui.highlight.selected_text
    if held and type(held.pos0) == "string" and type(held.pos1) == "string" then
        pcall(document.getTextFromXPointers, document, held.pos0, held.pos1, true)
    end
    return doi
end

--- Build standardized book metadata table for template substitution.
--- Resolves DOI from cache, metadata, or first-page text scan.
--- @param title string Book title
--- @param authors string Author name(s)
--- @param file string|nil File path for chat saving
--- @param doc_props table|nil Document properties (raw preferred, for identifiers)
--- @param document table|nil KOReader document object (for first-page DOI scan)
--- @param doc_settings table|nil Shared KOReader doc_settings (for persistent DOI caching)
--- @return table Book metadata with title, author, author_clause, file, doi, doi_clause
function DOIResolver.buildBookMetadata(title, authors, file, doc_props, document, doc_settings)
    authors = authors or ""
    local doi = DOIResolver.resolveDOI(file, doc_props, document, doc_settings)
    return {
        title = title or "Unknown",
        author = authors,
        author_clause = authors ~= "" and (" by " .. authors) or "",
        file = file,
        doi = doi,
        doi_clause = doi and ("\nDOI: " .. doi) or "",
    }
end

return DOIResolver
