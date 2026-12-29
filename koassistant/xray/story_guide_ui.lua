--[[--
What a reader sees of a story guide (B840): the row that starts an import, the message that
says how a guide fits their copy, the short menu of a book that shows one, and the words.
Keeping a guide with its book and bringing it along is koassistant/xray/story_guide_import.lua.

  importRow(plugin, file, close)   "Import a story guide…", for a book with no X-Ray of its own,
                                   once the reader turned the import on (Settings, Advanced)
  start(plugin, file)              the file picker
  check(plugin, file, path)        the file read and checked, the book read page by page behind a
                                   moving message, then the fit message and its buttons
  menu(plugin, file, opts)         the popup of a book that shows a guide (the X-Ray button)
  rows(ctx)                        that popup's rows, built once for it and the X-Ray browser's menu
  remove(plugin, file, after)      Remove, after its question

The words are pure functions (refusal, fitText, titleFor, statusLine, protectionLabel, aboutText),
held by tests/unit/test_story_guide_ui.lua: a message says what the reader will see next, in
their words.

Whether a guide follows its reader or is shown whole is the book's spoiler protection (the rule
every X-Ray follows; Import.showsWhole is its one read). So every screen here that shows a guide
says which it is and why, and the guide's menu has the row that changes it: nobody has to guess
why a guide shows everything.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local logger = require("koassistant.core.logger")
local StoryGuide = require("koassistant.xray.story_guide")
local Import = require("koassistant.xray.story_guide_import")

local UI = {}

UI.EXTENSION = "storyguide"

-- ------------------------------------------------------------------ the words

--- Why a file was not taken, in a reader's words.
function UI.refusal(why)
    if why == "damaged" then
        return _("This story guide file is damaged. Download it again and import that copy.")
    elseif why == "newer" then
        return _("This story guide was made for a newer KOAssistant. Update the plugin, then import it again.")
    elseif why == "too_large" then
        return _("This file is too large to be a story guide.")
    elseif why == "no_zlib" then
        return _("This story guide is packed, and it cannot be unpacked on this device.")
    elseif why == "own" then
        return _("This book has an X-Ray of its own. A story guide can be imported for a book without one.")
    elseif why == "write" then
        return _("The story guide could not be saved with this book.")
    end
    return _("This file is not a story guide.")
end

-- a guide's authors as one text (a file lists them)
local function authorsText(authors)
    if type(authors) == "table" then return table.concat(authors, ", ") end
    return type(authors) == "string" and authors or ""
end

local function people(n)
    return n == 1 and _("1 person") or T(_("%1 people"), n)
end
local function summaries(n)
    return n == 1 and _("1 chapter summary") or T(_("%1 chapter summaries"), n)
end

--- What a guide holds, in one or two sentences.
--- @param d table StoryGuide.describe's (or a record's counts)
function UI.holdsText(d)
    local parts = {}
    local n_people, n_sum = tonumber(d.people) or 0, tonumber(d.summaries) or 0
    if n_people > 0 and n_sum > 0 then
        parts[#parts + 1] = T(_("It describes %1 and has %2."), people(n_people), summaries(n_sum))
    elseif n_people > 0 then
        parts[#parts + 1] = T(_("It describes %1."), people(n_people))
    elseif n_sum > 0 then
        parts[#parts + 1] = T(_("It has %1."), summaries(n_sum))
    end
    local more = (tonumber(d.places) or 0) + (tonumber(d.terms) or 0)
    if more > 0 then
        parts[#parts + 1] = T(_("It also describes %1 places and things."), more)
    end
    local bare = (tonumber(d.named) or 0) - (tonumber(d.listed) or (n_people + more))
    if bare > 0 then
        parts[#parts + 1] = T(_("%1 names it only lists, with nothing written about them, are left out."), bare)
    end
    return table.concat(parts, " ")
end

local function sameTitle(a, b)
    local function key(s)
        return table.concat(StoryGuide.letters(tostring(s or "")), ",")
    end
    return key(a) == key(b)
end

--- The message a reader gets before a guide is shown: whose guide it is, what it holds, how well
--- it fits their copy, and what that means for spoilers.
--- @param spec table { described (StoryGuide.describe's), fit ("fits" | "partly" | "apart" |
---   "paged"), book_title, protected (spoiler protection is on for this book) }
--- @return string text, string case ("follow": it is shown following the reader; "whole": it
---   fits, and the book's settings show it whole at once; "choose": the reader picks between
---   following roughly and everything)
function UI.fitText(spec)
    local d = spec.described or {}
    local lines = {}
    local by = authorsText(d.authors)
    local head = by ~= "" and T(_("A story guide for \"%1\" by %2."), d.title or "", by)
        or T(_("A story guide for \"%1\"."), d.title or "")
    if spec.book_title and spec.book_title ~= "" and not sameTitle(spec.book_title, d.title) then
        head = head .. " " .. T(_("Your book is \"%1\"."), spec.book_title)
    end
    lines[#lines + 1] = head
    local holds = UI.holdsText(d)
    if holds ~= "" then lines[#lines + 1] = holds end

    local case = "follow"
    if spec.fit == "fits" or spec.fit == "partly" then
        local text = spec.fit == "fits" and _("It fits your copy.")
            or _("It fits most of your copy. Where your copy differs the place is estimated, so a line may show a little early or late.")
        if spec.protected == false then
            -- what nobody may miss stands alone, and the button says it too
            case = "whole"
            lines[#lines + 1] = text
            lines[#lines + 1] = _("Spoiler protection is off for this book, so the whole guide is shown at once, spoilers included. Turn protection on (in the guide's menu) and it follows your reading.")
        else
            lines[#lines + 1] = text .. " " .. _("You will see what it says up to the last chapter you finished.")
        end
    else
        case = "choose"
        lines[#lines + 1] = spec.fit == "paged"
            and _("This book has fixed pages, so the guide cannot be lined up with its text.")
            or _("It was made from a different text than your copy, so its lines cannot be placed exactly.")
        lines[#lines + 1] = _("Follow my position roughly: by how far you are in the book, one chapter behind. A line may still show early.")
            .. "\n" .. _("Show everything: the whole guide at once, spoilers included.")
    end
    return table.concat(lines, "\n\n"), case
end

--- The title of a book's guide on the X-Ray screens.
function UI.titleFor(record)
    if not record then return _("Story guide") end
    local count = #(record.chapters or {})
    if record.shown == "all" then return _("Story guide (everything)") end
    if type(record.shown) == "number" and count > 0 then
        return T(_("Story guide (%1 of %2 chapters)"), record.shown, count)
    end
    return _("Story guide")
end

local function chapterName(record, index)
    local chapter = record.chapters and record.chapters[index]
    local title = chapter and chapter.title
    if type(title) == "string" and title ~= "" then return "\"" .. title .. "\"" end
    return T(_("chapter %1"), index)
end

--- One line: what the guide shows now.
function UI.statusLine(record)
    if not record then return "" end
    if record.shown == "all" then
        return record.by_posture
            and _("Showing everything: spoiler protection is off for this book.")
            or _("Showing everything.")
    end
    local shown = tonumber(record.shown) or 0
    if shown < 1 then
        return T(_("Nothing to show yet: its first lines come at the end of %1."), chapterName(record, 1))
    end
    local line = T(_("Showing what it says through %1."), chapterName(record, shown))
    if record.mode == "rough" then
        line = line .. " " .. _("It follows your position roughly, one chapter behind.")
    end
    return line
end

--- The row of a guide's menu that says whether spoiler protection holds for the book, which is
--- what decides between following the reader and showing everything. The state in effect, with
--- its cause where the stored switch is not the cause.
--- @param state table { protected, reason ("type" | "finished" | "book" | "global"), type = the
---   text's Type where that is the cause, hold (protection off, the book's X-Ray kept at the
---   reader's position all the same) }
function UI.protectionLabel(state)
    local value
    if state.protected then
        value = _("On")
    elseif state.reason == "type" then
        value = T(_("Off (Type: %1)"), require("koassistant.books.work_type").label(state.type))
    elseif state.reason == "finished" then
        value = _("Off (book finished)")
    elseif state.hold then
        value = _("Off (X-Ray updates follow your position)")
    else
        value = _("Off")
    end
    return T(_("Spoiler protection: %1 ▾"), value)
end

--- What a guide is and how it lies in this copy, for "About this story guide".
function UI.aboutText(record)
    if not record then return "" end
    local lines = {}
    local by = authorsText(record.authors)
    local head = by ~= "" and T(_("\"%1\" by %2"), record.title or "", by) or ("\"" .. (record.title or "") .. "\"")
    lines[#lines + 1] = T(_("Story guide for %1."), head)
    local built = {}
    if record.app and record.app ~= "" then built[#built + 1] = T(_("Made with %1"), record.app) end
    if record.built_on and record.built_on ~= "" then built[#built + 1] = record.built_on end
    if #built > 0 then lines[#lines + 1] = table.concat(built, ", ") .. "." end
    if record.source and record.source ~= "" then
        lines[#lines + 1] = T(_("Imported from %1 on %2."), record.source, os.date("%Y-%m-%d", record.imported or os.time()))
    end
    local holds = UI.holdsText(record.counts or {})
    if holds ~= "" then lines[#lines + 1] = holds end
    local fit = record.fit and record.fit.fit
    if fit == "fits" then
        lines[#lines + 1] = _("It fits your copy.")
    elseif fit == "partly" then
        lines[#lines + 1] = T(_("It fits most of your copy (%1 of %2 landmarks found)."), record.fit.found or 0, record.fit.marks or 0)
    elseif record.mode ~= "follow" then
        lines[#lines + 1] = _("It was made from a different text than your copy.")
    end
    lines[#lines + 1] = UI.statusLine(record)
    lines[#lines + 1] = _("Nothing in it was written by your AI provider, and reading it costs nothing. A chat about an entry or an AI Wiki page still asks your provider.")
    return table.concat(lines, "\n\n")
end

-- ------------------------------------------------------------------ the import

local function show(widget)
    require("ui/uimanager"):show(widget)
    return widget
end

local function say(text)
    return show(require("ui/widget/infomessage"):new{ text = text })
end

local function readWhole(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local attr_size = f:seek("end")
    if attr_size and attr_size > StoryGuide.MAX_PACKED then
        f:close()
        return nil, "too_large"
    end
    f:seek("set", 0)
    local bytes = f:read("*a")
    f:close()
    return bytes
end

-- The book read page by page off the screen's thread, behind a moving message a tap cancels
-- (seconds on a device). A seam: a test hands its own.
-- @return table|nil read, string|nil why ("paged", "cancelled")
UI._lineUp = function(document, guide)
    local info_or_paged = require("koassistant.request.context_extractor").pageTexts(document)
    if not info_or_paged then return nil, "paged" end
    local completed, read = require("koassistant.ui.waiting").runInSubprocess(
        _("Checking the guide against your copy… (tap to cancel)"),
        function() return Import.readBook(document, guide) end)
    if not completed then return nil, "cancelled" end
    if type(read) ~= "table" then return nil, "paged" end
    return read
end

local function protectedFor(plugin)
    return not Import.showsWhole(plugin)
end

-- the open book's spoiler protection as the guide's row names it, from the read every X-Ray
-- of the book follows (nil with no open book)
local function protectionState(plugin)
    if not (plugin and plugin._xrayPosture and plugin.ui and plugin.ui.document) then return nil end
    local posture, reason, work_type = plugin:_xrayPosture()
    local protected = posture ~= "full"
    return {
        protected = protected, reason = reason, type = work_type,
        hold = not protected and not Import.showsWhole(plugin),
    }
end

-- the guide's page, from the book's files as they are now (names = the book's title and
-- author for a book that is not the open one)
local function openGuide(plugin, file, names)
    if plugin and plugin._showLiveXray then plugin:_showLiveXray(file, names) end
end

local function keepAndOpen(plugin, file, spec, mode)
    local ok, why = Import.keep({
        plugin = plugin, file = file, bytes = spec.bytes, guide = spec.guide, read = spec.read,
        mode = mode, source = spec.source,
    })
    if not ok then
        say(UI.refusal(why))
        return false
    end
    openGuide(plugin, file)
    return true
end

--- The message about a read guide, with its buttons.
--- @param spec table { bytes, guide, read (nil for a book with fixed pages), source }
function UI.confirm(plugin, file, spec)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local ui = plugin and plugin.ui
    local props = ui and ui.doc_props
    local fit = spec.read and spec.read.fit and spec.read.fit.fit or "paged"
    local text, case = UI.fitText({
        described = StoryGuide.describe(spec.guide), fit = fit,
        book_title = props and (props.display_title or props.title),
        protected = protectedFor(plugin),
    })
    local dialog
    local function close() UIManager:close(dialog) end
    local buttons = {}
    if case == "follow" or case == "whole" then
        buttons[#buttons + 1] = {
            { text = _("Cancel"), callback = close },
            { text = case == "whole" and _("Show the whole guide") or _("Show story guide"), callback = function()
                close()
                keepAndOpen(plugin, file, spec, "follow")
            end },
        }
    else
        buttons[#buttons + 1] = {{ text = _("Follow my position roughly"), callback = function()
            close()
            keepAndOpen(plugin, file, spec, "rough")
        end }}
        buttons[#buttons + 1] = {{ text = _("Show everything"), callback = function()
            close()
            keepAndOpen(plugin, file, spec, "all")
        end }}
        buttons[#buttons + 1] = {{ text = _("Cancel"), callback = close }}
    end
    dialog = ButtonDialog:new{ title = text, title_align = "left", buttons = buttons }
    return show(dialog)
end

--- A picked file read and checked, the book read, then the message.
function UI.check(plugin, file, path)
    local ui = plugin and plugin.ui
    local document = ui and ui.document
    if not (document and document.file == file) then return false end
    local allowed, why = Import.canImport(file)
    if not allowed then
        say(UI.refusal(why))
        return false
    end
    local bytes, size_why = readWhole(path)
    if not bytes then
        say(UI.refusal(size_why))
        return false
    end
    local guide, refused = StoryGuide.read(bytes)
    if not guide then
        logger.dbg("KOAssistant story guide: file refused:", tostring(refused))
        say(UI.refusal(refused))
        return false
    end
    local function go()
        local read, not_read = UI._lineUp(document, guide)
        if not read and not_read == "cancelled" then return end
        UI.confirm(plugin, file, { bytes = bytes, guide = guide, read = read, source = path:match("([^/]+)$") })
    end
    local ok_trapper, Trapper = pcall(require, "ui/trapper")
    if ok_trapper and Trapper and Trapper.wrap then
        Trapper:wrap(go)
    else
        go()
    end
    return true
end

--- The file picker: KOReader's own, on the book's folder, story guide files only.
function UI.start(plugin, file)
    local PathChooser = require("ui/widget/pathchooser")
    local start = file and file:match("^(.*)/[^/]+$")
    if not start or start == "" then
        start = G_reader_settings:readSetting("home_dir") or require("device").home_dir
            or require("datastorage"):getDataDir()
    end
    return show(PathChooser:new{
        title = _("Long-press a story guide file to import it"),
        path = start,
        select_file = true,
        select_directory = false,
        file_filter = function(filename)
            return filename:lower():match("%." .. UI.EXTENSION .. "$") ~= nil
        end,
        onConfirm = function(path)
            UI.check(plugin, file, path)
        end,
    })
end

--- The row that starts an import, or nil where none can start: the reader turned the import on
--- (Settings, Advanced: off as shipped, since BookOrbit stopped sharing guide files), and the
--- book is the open one (its pages are read) with no X-Ray of its own. Only this door follows
--- the switch: a guide already imported keeps its menu, its following and Remove.
--- @param close function closes the surface the row stands on
function UI.importRow(plugin, file, close)
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    if features.story_guide_import ~= true then return nil end
    local document = plugin and plugin.ui and plugin.ui.document
    if not (file and document and document.file == file) then return nil end
    if not Import.canImport(file) then return nil end
    return {{
        text = _("Import a story guide…"),
        callback = function()
            if close then close() end
            UI.start(plugin, file)
        end,
    }}
end

-- ------------------------------------------------------------------ a book that shows one

--- Where the reader's page is against what is shown: the chapter a manual follow would show,
--- or nil when that is what is shown (or the guide shows everything, or the book is not open).
function UI.pageChapter(plugin, file, record)
    local ui = plugin and plugin.ui
    local document = ui and ui.document
    if not (document and document.file == file) then return nil end
    if record.mode == "all" or record.shown == "all" then return nil end
    local stamp_ok = document.info and document.info.has_pages
        or require("koassistant.xray.xray_index").stamp(ui)
    if not stamp_ok then return nil end
    local pages = Import.pagesNow(document, record.chapters)
    local page = (ui.getCurrentPage and ui:getCurrentPage()) or document:getCurrentPage()
    local passed = Import.lastPassed(pages, tonumber(page) or 1)
    if record.mode == "rough" then passed = math.max(0, passed - 1) end
    if passed == record.shown then return nil end
    return passed
end

--- Remove, after its question.
function UI.remove(plugin, file, after)
    local ConfirmBox = require("ui/widget/confirmbox")
    return show(ConfirmBox:new{
        text = _("Remove this story guide from the book?\n\nIts entries leave the X-Ray. Nothing you made is deleted, and the file can be imported again."),
        ok_text = _("Remove"),
        ok_callback = function()
            Import.remove(file, plugin and plugin.ui)
            if plugin then
                if plugin._refreshXrayAutoState then plugin:_refreshXrayAutoState() end
                plugin._file_dialog_row_cache = { file = nil, rows = nil }
            end
            require("ui/uimanager"):show(require("koassistant.ui.notice"):new{ text = _("Story guide removed.") })
            if after then after() end
        end,
    })
end

--- The rows of a book that shows a guide, for the X-Ray button's popup and the X-Ray browser's
--- menu: built once, each surface places them.
--- @param ctx table { plugin, file, pre (fn: closes the surface), align ("left" on a list-style
---   surface), after_change (fn: what the surface does once the view or the guide changed),
---   after_setting (fn: what it does when the Spoiler Protection list closes), after_remove }
--- @return table { follow (nil when the page's chapter is shown), protection (nil for a guide
---   the reader chose to see whole, and for a book that is not open), about, remove }
function UI.rows(ctx)
    local plugin, file = ctx.plugin, ctx.file
    local record = Import.record(file, plugin and plugin.ui)
    if not record then return {} end
    local rows = {}
    local function pre() if ctx.pre then ctx.pre() end end
    local to = UI.pageChapter(plugin, file, record)
    if to then
        local text
        if to < 1 then
            text = _("Show it only up to my position (nothing yet)")
        elseif type(record.shown) == "number" and to < record.shown then
            text = T(_("Show it only up to my position (through %1)"), chapterName(record, to))
        else
            text = T(_("Show it up to my position (through %1)"), chapterName(record, to))
        end
        rows.follow = {{
            text = text, align = ctx.align,
            callback = function()
                pre()
                Import.follow(plugin, { manual = true })
                if ctx.after_change then ctx.after_change() end
            end,
        }}
    end
    -- what decides between following and everything, named and changed from here (its own
    -- list, for this book or for all; the guide is brought along when a pick is made there)
    local state = record.mode ~= "all" and plugin and plugin.ui and plugin.ui.document
        and plugin.ui.document.file == file and protectionState(plugin)
    if state then
        rows.protection = {{
            text = UI.protectionLabel(state), align = ctx.align,
            callback = function()
                pre()
                require("koassistant.books.book_settings").showSpoilerFree({
                    plugin = plugin, ui = plugin.ui, target_override = "book",
                    on_close = function()
                        -- a pick made there brought the guide along already; this is for
                        -- whatever else changed meanwhile
                        Import.settle(plugin, file)
                        if ctx.after_setting then ctx.after_setting() end
                    end,
                })
            end,
        }}
    end
    rows.about = {{
        text = _("About this story guide"), align = ctx.align,
        callback = function()
            pre()
            show(require("ui/widget/infomessage"):new{ text = UI.aboutText(Import.record(file, plugin and plugin.ui)) })
        end,
    }}
    rows.remove = {{
        text = _("Remove story guide…"), align = ctx.align,
        callback = function()
            pre()
            UI.remove(plugin, file, ctx.after_remove)
        end,
    }}
    return rows
end

--- The popup of a book that shows a guide (what the X-Ray button opens): no row of an X-Ray a
--- model built applies to it.
--- @param opts table|nil { book_title, book_author } for a book that is not the open one (the
---   guide is opened from the book's files as they are at the tap, never from an entry read
---   before)
function UI.menu(plugin, file, opts)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    -- what the menu says is what holds now: the guide is brought to its reader's place and
    -- settings before it is read (a setting may have changed with no page turned since)
    Import.settle(plugin, file)
    local record = Import.record(file, plugin and plugin.ui)
    if not record then return nil end
    local dialog
    local function close() UIManager:close(dialog) end
    local rows = UI.rows({
        plugin = plugin, file = file, pre = close,
        after_change = function() openGuide(plugin, file, opts) end,
        after_setting = function() UI.menu(plugin, file, opts) end,
    })
    local buttons = {
        {{ text = _("Open story guide"), callback = function()
            close()
            openGuide(plugin, file, opts)
        end }},
    }
    if rows.follow then buttons[#buttons + 1] = rows.follow end
    if rows.protection then buttons[#buttons + 1] = rows.protection end
    buttons[#buttons + 1] = rows.about
    buttons[#buttons + 1] = rows.remove
    buttons[#buttons + 1] = {{ text = _("Close"), callback = close }}
    local title = (record.title and record.title ~= "")
        and T(_("Story guide for \"%1\""), record.title) or _("Story guide")
    dialog = ButtonDialog:new{
        title = title .. "\n\n" .. UI.statusLine(record),
        title_align = "left",
        buttons = buttons,
    }
    return show(dialog)
end

return UI
