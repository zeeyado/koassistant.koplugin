--[[--
A story guide brought into a book and shown as that book's X-Ray (B840): the part that needs
the book itself. The file's own reading, the lining up and the view at a place are
koassistant/xray/story_guide.lua and know nothing of KOReader.

Reading the open book:
  readBook(document, guide)       the book read page by page and the guide lined up with it: how
                                  well it fits, and where each chapter of the guide ends in this copy
  pagesNow(document, chapters)    those chapter ends as pages of the layout the book has NOW
  lastPassed(pages, page)         the last chapter a reader on `page` has finished

What is kept, per book:
  the guide file itself, as it was imported, beside the book (GUIDE_FILE): the source every
  view is made from;
  a record in the book's own settings (RECORD_KEY): where the guide's chapters end in this copy,
  how well it fitted, how it follows the reader, and which view is shown;
  ONE view as the book's live X-Ray, and the next chapter's view as the X-Ray ladder's one rung
  (the dashed underlines and the staged card of names the reader has not finished meeting).
  Both carry the producer ActionCache.STORY_GUIDE, which every path that would write an X-Ray
  with a model refuses on.

  keep(spec)            an imported guide stored with its book, and its first view shown
  remove(file, ui)      the guide taken out again: its views, its record, its file
  follow(plugin, opts)  the open book's guide brought to where its reader is
  onOpen / onPage       the reader's open and page turns: arithmetic only, the work is deferred
  wanted(state)         which view a reader should have now (pure)

A chapter's end is kept as a place in the text (the start of the first page, in the layout the
guide was imported under, that begins at or after it), never as a page number: a page belongs
to one font size and one screen. From that place the rule is the same in every layout: the end
is passed once the reader is on a page that STARTS at or after it.

The guide follows the reader FORWARD, a chapter at a time; it never goes back by itself (what
was read stays shown), and after a jump it waits until pages were turned there, as a checkpoint
X-Ray does (XrayAuto.followPage); the reader's own word (follow with `manual`) moves it at once.
]]

local ContextExtractor = require("koassistant.request.context_extractor")
local StoryGuide = require("koassistant.xray.story_guide")
local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local Import = {}

Import.GUIDE_FILE = "koassistant_story_guide.storyguide"
Import.RECORD_KEY = "koassistant_story_guide"
Import.RECORD_VERSION = 1

-- ------------------------------------------------------------------ reading the open book

--- The open book read page by page (one walk of its text, nothing kept of it) and the guide
--- lined up with it.
--- @param document table KOReader document object
--- @param guide table from StoryGuide.read
--- @return table|nil { fit = { fit = "fits" | "partly" | "apart", letters, guide_letters, marks,
---   found, stretches, located, share, chapters, chapters_found }, pages,
---   chapters = { { index, title, to, share, pos, page, exact, xp }, ... } }
---   (xp nil: no page starts at or after that end, the chapter ends with the book)
--- @return string|nil "paged" for a book whose pages are fixed (a PDF, a DjVu): not read here
function Import.readBook(document, guide)
    local text_of, starts, total = ContextExtractor.pageTexts(document)
    if not text_of then return nil, "paged" end
    local fit = StoryGuide.lineUp(guide, total, text_of)
    local chapters = StoryGuide.chapterPages(guide, fit)
    for _i, chapter in ipairs(chapters) do
        -- a page without a start of its own stands where the next one with a start does
        local page = chapter.page
        while page and page <= total and not starts[page] do page = page + 1 end
        if page and page <= total then
            chapter.page, chapter.xp = page, starts[page]
        else
            chapter.page, chapter.xp, chapter.exact = nil, nil, false
        end
    end
    logger.dbg("KOAssistant story guide: copy of", fit.letters, "letters in", total, "pages,",
        fit.found, "of", fit.marks, "landmarks, fit", fit.fit)
    return {
        pages = total,
        chapters = chapters,
        fit = {
            fit = fit.fit, letters = fit.letters, guide_letters = fit.guide_letters,
            marks = fit.marks, found = fit.found, stretches = fit.stretches, located = fit.located,
            share = fit.share, chapters = fit.chapters, chapters_found = fit.chapters_found,
        },
    }
end

--- The page of the book's layout NOW from which each chapter's end is passed: the page that
--- starts at its kept place, or the page after the one the place lies inside (another layout
--- than the import's cuts its pages elsewhere). A book with fixed pages has no places: a
--- chapter's end is its share of the pages.
--- @param chapters table as kept from `readBook` (each with `xp`, or none)
--- @return table pages (pages[i] = a page, or false: no page of the book passes that end)
--- @return boolean stale (a kept place is not in this document any more: line up again)
function Import.pagesNow(document, chapters)
    local total = document.info and tonumber(document.info.number_of_pages) or 0
    local pages, stale = {}, false
    if document.info and document.info.has_pages then
        for i, chapter in ipairs(chapters) do
            local share = tonumber(chapter.share) or 1
            local page = math.floor(share * total) + 1
            pages[i] = (share < 1 and page <= total) and page or false
        end
        return pages, false
    end
    for i, chapter in ipairs(chapters) do
        local page
        local xp = chapter.xp
        if type(xp) == "string" and xp ~= "" then
            local found = false
            pcall(function()
                if document.isXPointerInDocument and not document:isXPointerInDocument(xp) then return end
                local at = tonumber(document:getPageFromXPointer(xp))
                if not at or at < 1 or at > total then return end
                found = true
                -- raw-place: the page of a position the book holds, so never an empty one
                local start = document:getPageXPointer(at)
                -- compareXPointers: 1 when its second place comes after its first
                if start ~= xp and document:compareXPointers(start, xp) == 1 then at = at + 1 end
                -- inside the last page: no page starts after it
                if at <= total then page = at end
            end)
            if not found then stale = true end
        end
        pages[i] = page or false
    end
    return pages, stale
end

--- The last chapter a reader on `page` has finished (0: none yet).
function Import.lastPassed(pages, page)
    local last = 0
    for i, at in ipairs(pages) do
        if at and at <= page then last = i end
    end
    return last
end

-- ------------------------------------------------------------------ what is kept

-- a book's own settings (a seam: the unit tests hand a table of their own)
Import._settings = function(file, ui)
    return (require("koassistant.storage.doc_settings").resolve(file, ui))
end

--- Where a book's guide file is kept.
function Import.guidePath(file)
    if type(file) ~= "string" or file == "" then return nil end
    local dir = require("docsettings"):getSidecarDir(file)
    return dir and (dir .. "/" .. Import.GUIDE_FILE) or nil
end

--- The record of a book's imported guide, or nil when it has none.
function Import.record(file, ui)
    if type(file) ~= "string" then return nil end
    local ds = Import._settings(file, ui)
    local record = ds and ds:readSetting(Import.RECORD_KEY)
    if type(record) == "table" and type(record.chapters) == "table" then return record end
    return nil
end

local function saveRecord(file, ui, record)
    local ds = Import._settings(file, ui)
    if not ds then return false end
    if record == nil then
        ds:delSetting(Import.RECORD_KEY)
    else
        ds:saveSetting(Import.RECORD_KEY, record)
    end
    if ds.flush then ds:flush() end
    return true
end

--- Whether a book shows an imported guide.
function Import.inUse(file, ui)
    return Import.record(file, ui) ~= nil
end

local parsed = {} -- the last guide file read: { file, stamp, guide }

--- A book's kept guide, read (and kept in memory while its file is the same).
--- @return table|nil guide, string|nil why ("missing", or StoryGuide.read's reason)
function Import.guide(file)
    local path = Import.guidePath(file)
    if not path then return nil, "missing" end
    local lfs = require("libs/libkoreader-lfs")
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        -- kept under KOReader's other place for a book's settings: brought over
        local Registry = require("koassistant.storage.storage_registry")
        if not Registry.migrateSidecarFile(file, path, Import.GUIDE_FILE) then return nil, "missing" end
        attr = lfs.attributes(path)
        if not attr or attr.mode ~= "file" then return nil, "missing" end
    end
    local stamp = tostring(attr.modification) .. ":" .. tostring(attr.size)
    if parsed.file == file and parsed.stamp == stamp and parsed.guide then return parsed.guide end
    local f = io.open(path, "rb")
    if not f then return nil, "missing" end
    local bytes = f:read("*a")
    f:close()
    local guide, why = StoryGuide.read(bytes)
    if not guide then return nil, why end
    parsed = { file = file, stamp = stamp, guide = guide }
    return guide
end

local function writeWhole(path, bytes)
    local dir = path:match("(.*/)")
    if dir then require("util").makePath(dir) end
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    local ok = f:write(bytes)
    local closed = f:close()
    if not (ok and closed and os.rename(tmp, path)) then
        os.remove(tmp)
        return false
    end
    return true
end

-- ------------------------------------------------------------------ which view, and showing it

--- Which view a reader should have now. Pure.
--- @param s table { mode = "follow" | "rough" | "all", shown (a chapter's number, 0 = before the
---   first end, "all", nil = nothing shown yet), count (the guide's chapters), passed (the last
---   chapter finished by the reader's page), whole (protection is off for this book, it is
---   finished, or it is read for research), capped (a page turn or the book's open: a place far
---   past what is shown is not followed), manual (the reader asked: to the page exactly, back too),
---   shares (shares[i] = how far into the book chapter i ends), max_gap }
--- @return number|string|nil the chapter to show up to, "all", or nil = leave it as it is
--- @return string|nil why it is left ("jump": the reader is several chapters past what is shown)
function Import.wanted(s)
    if s.mode == "all" or s.whole then
        if s.shown ~= "all" then return "all" end
        return nil
    end
    local passed = math.max(0, math.min(s.count or 0, s.passed or 0))
    -- a text that could not be lined up is followed by its share of the book, a chapter behind
    if s.mode == "rough" then passed = math.max(0, passed - 1) end
    local shown = s.shown
    if type(shown) ~= "number" then return passed end
    if s.manual then
        if passed ~= shown then return passed end
        return nil
    end
    if passed <= shown then return nil end
    if s.capped and passed - shown > 1 then
        local shares = s.shares or {}
        local swing = (shares[passed] or 1) - (shown >= 1 and (shares[shown] or 0) or 0)
        if swing > (s.max_gap or 0.25) then return nil, "jump" end
    end
    return passed
end

local function viewText(guide, limit)
    local data, counts = StoryGuide.viewAt(guide, limit)
    -- Before the first chapter's end a guide has nothing to show. The book still has its guide's
    -- X-Ray from the import on (an X-Ray with nobody in it), so that everything that asks
    -- "what is this book's X-Ray" gets one answer; the X-Ray's own reader wants a category.
    if not (data.characters or data.locations or data.lexicon or data.timeline) then
        data.characters = {}
    end
    return require("koassistant.xray.xray_parser").serialize(data), counts
end

-- how much of the book a view covers: up to the page before the one its chapter's end is passed from
local function coverage(document, pages, index, count)
    if index == "all" or index > count then return 1 end
    if index < 1 then return 0 end
    local page = pages and pages[index]
    if not page then return 1 end
    local total = document and document.info and tonumber(document.info.number_of_pages) or 0
    if total <= 0 then return 0 end
    return math.max(0, math.min(1, ContextExtractor.flowFraction(document, math.max(0, page - 1))))
end

local function entryMeta(extra)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local meta = {
        model = "",
        producer = ActionCache.STORY_GUIDE,
        -- nothing of the reader's is in it: not the book's text, no highlight, no note
        used_book_text = false, used_highlights = false, used_annotations = false, used_notebook = false,
        -- a guide has no "current state"
        xray_status = "off",
        timestamp = os.time(),
    }
    for k, v in pairs(extra or {}) do meta[k] = v end
    return meta
end

-- true while this module writes or deletes a view itself (the cache tells every change of a
-- book's X-Ray; its own are not news to it)
local busy = false

local function showViews(spec)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local record, guide, want = spec.record, spec.guide, spec.want
    local count = #record.chapters
    local file, document = spec.file, spec.document

    -- never over an X-Ray of the reader's own (the import refuses such a book, and a guide
    -- whose view was replaced is taken out before this: the last line of that rule)
    local live = ActionCache.getXrayCache(file)
    if live and live.result and not ActionCache.isStoryGuide(live) then return false end

    -- the rung first: the live X-Ray's write is what tells the page to draw its underlines again
    local ahead = spec.ahead
    if ahead and (ahead < 1 or ahead > count or ahead == want or want == "all") then ahead = nil end
    if ahead ~= record.ahead or ahead then
        ActionCache.clearXrayLadder(file)
        if ahead then
            local text = viewText(guide, record.chapters[ahead].to)
            if text then
                ActionCache.pushXrayLadderRung(file, entryMeta({
                    result = text, progress_decimal = coverage(document, spec.pages, ahead, count),
                }))
            else
                ahead = nil
            end
        end
    end

    if want ~= nil then
        local limit
        if want ~= "all" then limit = want >= 1 and record.chapters[want].to or 0 end
        local text = viewText(guide, limit)
        if not text then return false end
        local progress = coverage(document, spec.pages, want, count)
        local meta = entryMeta({ posture_promoted = (want == "all" and spec.by_posture) or nil })
        local ok_doc = ActionCache.setXrayCache(file, text, progress, meta)
        local ok_action = ActionCache.set(file, "xray", text, progress, meta)
        if not (ok_doc and ok_action) then return false end
        record.shown = want
        record.by_posture = (want == "all" and spec.by_posture) or nil
        logger.info("KOAssistant story guide: showing", want == "all" and "the whole guide"
            or ("up to chapter " .. tostring(want) .. " of " .. tostring(count)))
    elseif type(ActionCache.on_xray_edited) == "function" then
        -- only the rung changed: the page still has to hear of it
        pcall(ActionCache.on_xray_edited, file)
    end
    record.ahead = ahead
    return saveRecord(file, spec.ui, record)
end

--- Write a view as the book's live X-Ray, and the view a chapter further as the ladder's rung.
--- @param spec table { file, ui, document, record, guide, want (0 .. count, or "all"),
---   ahead (the chapter whose view is the rung, nil for none), pages, by_posture }
--- @return boolean ok
function Import.show(spec)
    busy = true
    local ok, shown = pcall(showViews, spec)
    busy = false
    if not ok then
        logger.warn("KOAssistant story guide: a view could not be written:", tostring(shown))
        return false
    end
    return shown == true
end

-- ------------------------------------------------------------------ the open book

-- The open book, between page turns: nothing here is read from disk on a page turn.
local open = {}

local function forget()
    open = {}
end

-- the record's chapter ends as pages of the layout the open book has now (nil while it settles)
local function pagesFor(ui, record)
    local document = ui.document
    local stamp
    if document.info and document.info.has_pages then
        stamp = "paged:" .. tostring(document.info.number_of_pages)
    else
        stamp = require("koassistant.xray.xray_index").stamp(ui)
    end
    if not stamp then return nil end
    if open.file == document.file and open.stamp == stamp and open.pages then
        return open.pages, false
    end
    local pages, stale = Import.pagesNow(document, record.chapters)
    open.file, open.stamp, open.pages = document.file, stamp, pages
    return pages, stale
end

local function shares(record)
    local out = {}
    for i, chapter in ipairs(record.chapters) do out[i] = tonumber(chapter.share) or 1 end
    return out
end

local function chapterName(record, index)
    local chapter = record.chapters[index]
    local title = chapter and chapter.title
    if type(title) == "string" and title ~= "" then return title end
    return T(_("chapter %1"), index)
end

--- Whether the open book's settings say "show the whole guide" now: spoiler protection is off
--- for it (or it is finished, or read for research) and its X-Ray is not held at the reader's
--- position. THE one read of that rule: the step below, the page turn's check and the words a
--- reader is shown all ask it. In memory, nothing read from disk.
--- @return boolean
function Import.showsWhole(plugin)
    if not (plugin and plugin._xrayPosture) then return false end
    if plugin:_xrayPosture() ~= "full" then return false end
    local ds = plugin.ui and plugin.ui.doc_settings
    return not require("koassistant.books.book_settings").xrayPromotionHold(ds)
end

--- The open book's guide brought to where its reader is: the view of the last chapter
--- finished, the whole guide where spoiler protection is off for the book, and the rung for the
--- chapter being read. Nothing is asked of any model.
--- @param plugin table the plugin instance of the reader
--- @param opts table|nil { capped = true } a page turn or the book's open: by the place the reader
---   reads at, not one they only look at (XrayAuto.followPage), and a place far past what is
---   shown is not followed before pages were turned there; { after_jump = true } they were:
---   followed however far, and told; { manual = true } the reader asked: to the page exactly,
---   back too, and told; { quiet = true } no notice (the caller says it)
--- @return boolean changed
--- @return string|nil why not ("none": no guide here, "settling": the pages are being laid out,
---   "missing": the guide's file is gone, "jump", "own": the book shows an X-Ray of its own)
function Import.follow(plugin, opts)
    opts = opts or {}
    local ui = plugin and plugin.ui
    local document = ui and ui.document
    local file = document and document.file
    if not file then return false, "none" end
    local record = Import.active(plugin) and Import.record(file, ui)
    if not record then return false, "none" end

    local count = #record.chapters
    local whole = record.mode ~= "all" and Import.showsWhole(plugin)
    local everything = record.mode == "all" or whole
    -- what the next page turns hold the settings against (a guide the reader chose to see
    -- whole follows no setting)
    open.whole, open.by_settings = whole, record.mode ~= "all"

    local XrayAuto = require("koassistant.xray.xray_auto")
    if not opts.capped then XrayAuto.readsHere(file) end
    -- they left again before the step came: not yet
    if opts.after_jump and XrayAuto.jumpedFrom(file) then return false, "jump" end

    local pages, passed, here = nil, 0, 0
    if not everything then
        local stale
        pages, stale = pagesFor(ui, record)
        if not pages then return false, "settling" end
        if stale then
            -- a kept place is not in this document: the file was replaced. Lined up again.
            local guide_again = Import.guide(file)
            local read = guide_again and Import.readBook(document, guide_again)
            if not read then return false, "missing" end
            Import.place(record, read)
            saveRecord(file, ui, record)
            open.pages = nil
            pages = pagesFor(ui, record)
            if not pages then return false, "settling" end
        end
        local page = (ui.getCurrentPage and ui:getCurrentPage()) or document:getCurrentPage()
        here = Import.lastPassed(pages, tonumber(page) or 1)
        local from = opts.capped and XrayAuto.jumpedFrom(file)
        passed = from and Import.lastPassed(pages, from) or here
    end

    local features = plugin.settings and plugin.settings:readSetting("features") or {}
    local want, why = Import.wanted({
        mode = record.mode, shown = record.shown, count = count, passed = passed, whole = whole,
        capped = opts.capped and not opts.after_jump, manual = opts.manual, shares = shares(record),
        max_gap = XrayAuto.dialsFromFeatures(features).max_gap,
    })
    if why == "jump" and pages[record.shown + 1] then
        -- the book opened far past what its guide shows: that place counts as a look until
        -- pages are turned there, as after a jump
        XrayAuto.lookFrom(file, math.max(1, pages[record.shown + 1] - 1))
        passed = record.shown
    end
    -- the rung: the chapter on screen now, whatever is shown
    local ahead
    if not everything and here < count then ahead = here + 1 end
    local shown_after = want ~= nil and want or record.shown
    if ahead and ahead == shown_after then ahead = nil end

    -- what the next page turns are held against
    open.file, open.active, open.total = file, true, document.info and document.info.number_of_pages
    open.next_page = (pages and pages[passed + 1]) or false

    if want == nil and ahead == record.ahead then return false, why end
    local guide, missing = Import.guide(file)
    if not guide then
        logger.warn("KOAssistant story guide: the kept guide file cannot be read:", tostring(missing))
        return false, "missing"
    end
    local was = record.shown
    local ok = Import.show({
        file = file, ui = ui, document = document, record = record, guide = guide, want = want,
        ahead = ahead, pages = pages, by_posture = whole,
    })
    if not ok then return false, "missing" end
    if plugin._refreshXrayAutoState then plugin:_refreshXrayAutoState() end
    plugin._file_dialog_row_cache = { file = nil, rows = nil }
    -- An X-Ray page that is open on this book shows the view from before: it takes the new one
    -- (the page's own module, when it was ever loaded: without it no page is open)
    local browser = package.loaded["koassistant.xray.xray_browser"]
    if want ~= nil and type(browser) == "table" and browser.reloadLiveMain then
        pcall(browser.reloadLiveMain, browser, file)
    end
    -- A view that shows more than the reader has read, or takes that back, is never silent
    local reveals = whole and want == "all"
    local returns = was == "all" and want ~= nil and want ~= "all"
    if want ~= nil and not opts.quiet
            and (opts.manual or opts.after_jump or features.xray_auto_notify == true or reveals or returns) then
        -- one line of an e-reader's screen each (a notice is cut at the screen's edge: about
        -- sixty characters); the guide's menu and its page say the rest
        local text
        if want == "all" then
            text = _("Story guide: showing everything (spoiler protection off).")
        elseif was == "all" then
            text = _("Story guide: back at your position (spoiler protection on).")
        elseif want >= 1 then
            text = T(_("Story guide: now through %1."), chapterName(record, want))
        else
            text = _("Story guide: back to the start of the book.")
        end
        require("ui/uimanager"):show(require("ui/widget/notification"):new{ text = text })
    end
    return want ~= nil, why
end

--- A new line-up's places put into a record (the import, and a book whose file was replaced).
function Import.place(record, read)
    local chapters = {}
    for i, chapter in ipairs(read.chapters) do
        chapters[i] = { to = chapter.to, share = chapter.share, title = chapter.title, xp = chapter.xp }
    end
    record.chapters = chapters
    record.fit = read.fit
    return record
end

local function schedule(plugin, opts, delay)
    if open.pending then return end
    local UIManager = require("ui/uimanager")
    local fire
    fire = function()
        if open.pending ~= fire then return end
        open.pending = nil
        local ok, err = pcall(Import.follow, plugin, opts)
        if not ok then logger.warn("KOAssistant story guide: could not follow the reader:", tostring(err)) end
    end
    open.pending = fire
    UIManager:scheduleIn(delay or require("koassistant.xray.xray_auto").SCHEDULE_DELAY_S, fire)
end

-- A book's kept guide taken out: its record, its file, and its rung when the ladder holds one.
local function dropKept(file, ui)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local ladder = ActionCache.getXrayLadder(file)
    if #ladder > 0 and ActionCache.isStoryGuide(ladder[1]) then ActionCache.clearXrayLadder(file) end
    saveRecord(file, ui, nil)
    local path = Import.guidePath(file)
    if path then os.remove(path) end
    parsed = {}
end

-- Whether a book's X-Ray is its guide's. A guide whose views were deleted from another screen
-- (Delete all for the book), or replaced since, is gone with them: its record and its file are
-- taken out, so that nothing goes on following a guide the book no longer shows.
local function stillShown(file, ui)
    local record = Import.record(file, ui)
    if not record then return false end
    if record.shown == nil then return true end -- kept, its first view not written yet
    local ActionCache = require("koassistant.artifacts.action_cache")
    if ActionCache.isStoryGuide(ActionCache.getXrayCache(file)) then return true end
    logger.info("KOAssistant story guide: its views are gone from the book, the guide is taken out")
    dropKept(file, ui)
    return false
end

--- Whether the open book's X-Ray is an imported guide's. From memory (a page turn asks): the
--- book's files are read once, and again after its X-Ray was written or deleted (changed).
--- @return boolean
function Import.active(plugin)
    local document = plugin and plugin.ui and plugin.ui.document
    local file = document and document.file
    if not file then return false end
    if open.file ~= file then
        forget()
        open.file = file
    end
    if open.active == nil then open.active = stillShown(file, plugin.ui) end
    return open.active == true
end

--- A book's X-Ray was written or deleted (the cache's own word, main.lua hands it on): whether
--- the open book still shows its guide is read again when next asked.
function Import.changed(file)
    if busy then return end
    if open.file == file then open.active = nil end
end

--- A guide that is about to be looked at (the X-Ray button, the X-Ray page, a lookup) or whose
--- book's settings were just changed: brought to its reader's place and settings NOW, so that no
--- screen shows a view from before a setting changed (a page turn's step comes seconds after
--- the turn, and a setting may change with no page turned at all). The open book's alone; a
--- jump over chapters is followed no more than on a page turn.
--- @param file string|nil the book that is looked at (nil = the open book)
--- @return boolean changed
function Import.settle(plugin, file)
    local document = plugin and plugin.ui and plugin.ui.document
    if not (document and document.file) then return false end
    if file ~= nil and file ~= document.file then return false end
    if not Import.active(plugin) then return false end
    local ok, changed = pcall(Import.follow, plugin, { capped = true })
    if not ok then
        logger.warn("KOAssistant story guide: could not bring the guide to the reader:", tostring(changed))
        return false
    end
    return changed == true
end

-- how long after a book's open its guide is brought to the reader (a setting may have changed
-- while it was closed): short, the page's underlines are drawn from the view
local OPEN_DELAY_S = 0.5

--- A book was opened: its guide, when it has one, is brought to the reader's place once the
--- pages are there.
function Import.onOpen(plugin)
    forget()
    local document = plugin and plugin.ui and plugin.ui.document
    local file = document and document.file
    if not file then return end
    if Import.active(plugin) then schedule(plugin, { capped = true }, OPEN_DELAY_S) end
end

--- A page was turned. Arithmetic on what is in memory; the work, when a chapter's end was
--- passed, is deferred off the page turn.
--- @param arrived boolean|nil true = this page turn ended a look after a jump (XrayAuto.followPage)
function Import.onPage(plugin, pageno, arrived)
    if open.pending or not Import.active(plugin) then return end
    local document = plugin.ui.document
    local total = document.info and document.info.number_of_pages
    if open.next_page == nil or total ~= open.total then
        -- not placed yet, or the pages were laid out anew
        schedule(plugin, { capped = true })
        return
    end
    if open.by_settings and Import.showsWhole(plugin) ~= open.whole then
        -- spoiler protection was turned on or off for this book (or the book marked finished,
        -- or the text's Type changed) since the view was made: no chapter's end has to be passed
        schedule(plugin, { capped = true }, OPEN_DELAY_S)
        return
    end
    -- the page the reader reads at: a look at another place passes no chapter's end
    local page = require("koassistant.xray.xray_auto").jumpedFrom(document.file) or pageno
    if open.next_page and page >= open.next_page then
        schedule(plugin, { capped = true, after_jump = arrived or nil })
    end
end

-- ------------------------------------------------------------------ bringing one in, taking it out

--- Whether a guide may be brought into a book: not while the book has an X-Ray of the reader's
--- own (that one is never written over or parked).
--- @return boolean ok, string|nil why ("own")
function Import.canImport(file)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local live = ActionCache.getXrayCache(file)
    if live and live.result and not ActionCache.isStoryGuide(live) then return false, "own" end
    if ActionCache.getSectionXrayCount(file) > 0 then return false, "own" end
    if not live then
        for _i, rung in ipairs(ActionCache.getXrayLadder(file)) do
            if not ActionCache.isStoryGuide(rung) then return false, "own" end
        end
    end
    return true
end

--- Keep an imported guide with its book and show its first view.
--- @param spec table { plugin, file, bytes (the file as it was read), guide (StoryGuide.read's),
---   read (readBook's result; nil for a book with fixed pages), mode = "follow" | "rough" | "all",
---   source (the picked file's name) }
--- @return boolean ok, string|nil why ("own", "write")
function Import.keep(spec)
    local plugin, file, guide = spec.plugin, spec.file, spec.guide
    local ui = plugin and plugin.ui
    local allowed, why = Import.canImport(file)
    if not allowed then return false, why end
    local path = Import.guidePath(file)
    if not path or not writeWhole(path, spec.bytes) then return false, "write" end
    parsed = {}

    local described = StoryGuide.describe(guide)
    local record = {
        version = Import.RECORD_VERSION,
        imported = os.time(),
        source = spec.source,
        mode = spec.mode or "follow",
        title = described.title, authors = described.authors,
        app = described.app, built_on = described.built_on,
        counts = {
            people = described.people, places = described.places, terms = described.terms,
            summaries = described.summaries, named = described.named,
        },
    }
    if spec.read then
        Import.place(record, spec.read)
    else
        -- fixed pages: a chapter's end is its share of the pages
        local chapters = {}
        for i, chapter in ipairs(StoryGuide.chapterEnds(guide)) do
            chapters[i] = { to = chapter.to, share = chapter.share, title = chapter.title }
        end
        record.chapters = chapters
    end
    if not saveRecord(file, ui, record) then return false, "write" end
    forget()
    local document = ui and ui.document
    if document and document.file == file then
        open.file, open.active = file, true
        -- the import's own message says what is shown
        local ok, err = pcall(Import.follow, plugin, { quiet = true })
        if not ok then logger.warn("KOAssistant story guide: the first view failed:", tostring(err)) end
    end
    return true
end

--- Take a book's guide out again: its views, its record and its file. Nothing the reader made
--- is touched (archived versions of an X-Ray of their own stay).
function Import.remove(file, ui)
    if type(file) ~= "string" then return false end
    local ActionCache = require("koassistant.artifacts.action_cache")
    if ActionCache.isStoryGuide(ActionCache.getXrayCache(file)) then
        busy = true
        local ok, err = pcall(ActionCache.deleteXray, file, { keep_versions = true })
        busy = false
        if not ok then logger.warn("KOAssistant story guide: its view could not be deleted:", tostring(err)) end
    end
    dropKept(file, ui) -- the record, the file, and a rung that is the guide's
    forget()
    return true
end

Import._forget = forget -- for the unit tests

return Import
