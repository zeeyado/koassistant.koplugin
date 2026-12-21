--[[
A story guide lined up with a book in KOReader's own engine (B840).

A story guide file dates everything by places counted in the book's LETTERS. To follow a
reader, the plugin must know how many letters stand before every page of the copy that is
open, and that needs the real page engine: the unit suite's stand-in has no pages.

The book is made here from the invented text tests/fixtures/story_guide/novel.txt, twice: with
a file per chapter (every chapter starts a page) and as ONE file (chapters run on, as in most
MOBI and AZW3 books, so a chapter ends in the middle of a page). Its guide is
novel_guide.json beside it, written by tests/tools/make_story_guide_fixture.py, a second
reading of the format in Python: none of the numbers held here were made by the plugin.

Checked on both books:
- the book read page by page has exactly the text's letters, the same as one read of the whole;
- every landmark of the guide is found and the guide "fits";
- each chapter's end lands on the first page that starts at or after it, never a page early,
  and that page opens with the next chapter's heading where chapters start a page;
- the place kept for a chapter's end finds its page again;
- after a change of font size (other pages) the kept places still give the first page that
  starts at or after each end.

Then the guide is IMPORTED into the first book with the plugin's own instance, and the book is
read: nothing is shown before the first chapter's end, a chapter's view appears on the page the
next chapter opens and not a page before, the names of the chapter being read are underlined
as upcoming ones while the people already met are underlined as known, the checkpoint engine
leaves a guide alone, spoiler protection off shows the whole guide and on again the reader's
place, a jump over chapters is not followed, and Remove takes all of it out.

Last, the same through the plugin's own screens: the X-Ray button's row, KOReader's file picker,
the check of a picked file in a subprocess, the one message, the guide's titled page and its
menu, the X-Ray button's short menu for a book that shows a guide, and Remove's question.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")

-- A run's scenarios share one home, and the settings walk before this one taps every row of
-- the Settings menu (the interface language and the privacy choices among them). This scenario
-- reads the X-Ray button's own popup in English: the plugin's settings are a new install's
-- again, and its words are resolved anew (the harness has loaded them by now).
do
    local LuaSettings = require("luasettings")
    local store = LuaSettings:open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua")
    store:saveSetting("features", { auto_check_updates = false })
    -- the import is turned on through the plugin's Settings menu below, and a reader who changes
    -- a setting has been through the Setup Wizard (unfinished, its welcome opens over the page)
    store:saveSetting("setup_wizard_completed", true)
    store:flush()
    require("koassistant.core.gettext").reload()
end

local StoryGuide = require("koassistant.xray.story_guide")
local Import = require("koassistant.xray.story_guide_import")
local ContextExtractor = require("koassistant.request.context_extractor")
local util = require("ffi/util")

local FIXTURES = S.PLUGIN .. "/tests/fixtures/story_guide/"
local OUT = S.BOOKS .. "/Story Guide"

local function readFile(path)
    local f = assert(io.open(path, "rb"), "cannot read " .. path)
    local data = f:read("*a")
    f:close()
    return data
end
local function writeFile(path, content)
    local f = assert(io.open(path, "wb"), "cannot write " .. path)
    f:write(content)
    f:close()
end
local function run(cmd)
    local ok = os.execute(cmd)
    assert(ok == 0 or ok == true, "command failed: " .. cmd)
end
local function now()
    local s, us = util.gettime()
    return s + us / 1e6
end

-- ── The invented text, as chapters of paragraphs ────────────────────────────
local chapters = {}
for line in (readFile(FIXTURES .. "novel.txt") .. "\n"):gmatch("([^\n]*)\n") do
    if line:sub(1, 3) == "## " then
        chapters[#chapters + 1] = { title = line:sub(4), paragraphs = {} }
    elseif line ~= "" then
        local paragraphs = chapters[#chapters].paragraphs
        paragraphs[#paragraphs + 1] = line
    end
end
local plain = {}
for _i, chapter in ipairs(chapters) do
    plain[#plain + 1] = chapter.title
    for _j, paragraph in ipairs(chapter.paragraphs) do plain[#plain + 1] = paragraph end
end
local expected = StoryGuide.letters(table.concat(plain, "\n"))

local guide, why = StoryGuide.read(readFile(FIXTURES .. "novel_guide.json"))
assert(guide, "the fixture guide could not be read: " .. tostring(why))
S.check(StoryGuide.foldsUnicode(), "this runtime folds letters beyond ASCII (utf8proc is loaded)")
S.check(#expected == guide.book.letters,
    "the text's letters as counted here are the fixture's own count (" .. #expected .. " and " .. guide.book.letters .. ")")

-- ── The two books ───────────────────────────────────────────────────────────
local function xml(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end
local function body(chapter)
    local parts = { "    <h2>" .. xml(chapter.title) .. "</h2>" }
    for _i, paragraph in ipairs(chapter.paragraphs) do parts[#parts + 1] = "    <p>" .. xml(paragraph) .. "</p>" end
    return table.concat(parts, "\n")
end
local function writeEpub(name, title, files)
    local build = S.RUN .. "/.story_guide_build"
    run(string.format("rm -rf %q && mkdir -p %q %q %q", build, build .. "/META-INF", build .. "/OEBPS", OUT))
    writeFile(build .. "/mimetype", "application/epub+zip")
    writeFile(build .. "/META-INF/container.xml", [[<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
]])
    local manifest, spine = {}, {}
    for i, html in ipairs(files) do
        local id = string.format("part%02d", i)
        writeFile(build .. "/OEBPS/" .. id .. ".xhtml", table.concat({
            '<?xml version="1.0" encoding="UTF-8"?>',
            '<html xmlns="http://www.w3.org/1999/xhtml">',
            "  <head><title>" .. xml(title) .. "</title></head>",
            "  <body>",
            html,
            "  </body>",
            "</html>",
            "",
        }, "\n"))
        manifest[#manifest + 1] = string.format('    <item id="%s" href="%s.xhtml" media-type="application/xhtml+xml"/>', id, id)
        spine[#spine + 1] = string.format('    <itemref idref="%s"/>', id)
    end
    writeFile(build .. "/OEBPS/content.opf", table.concat({
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="2.0">',
        '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">',
        "    <dc:title>" .. xml(title) .. "</dc:title>",
        "    <dc:creator>A. Fixture</dc:creator>",
        '    <dc:identifier id="uid">koa-story-guide-' .. name .. "</dc:identifier>",
        "    <dc:language>en</dc:language>",
        "  </metadata>",
        "  <manifest>",
        table.concat(manifest, "\n"),
        "  </manifest>",
        "  <spine>",
        table.concat(spine, "\n"),
        "  </spine>",
        "</package>",
        "",
    }, "\n"))
    local epub = OUT .. "/" .. name .. ".epub"
    run(string.format("cd %q && zip -X -q -0 %q mimetype && zip -X -q -9 -r %q META-INF OEBPS", build, epub, epub))
    return epub
end

local per_chapter, one_file = {}, {}
for i, chapter in ipairs(chapters) do
    per_chapter[i] = body(chapter)
    one_file[#one_file + 1] = body(chapter)
end
local book_a = writeEpub("by_chapter", guide.book.title, per_chapter)
local book_b = writeEpub("one_file", guide.book.title .. " (one file)", { table.concat(one_file, "\n") })

-- ── Reading a book page by page ─────────────────────────────────────────────
-- the letters of the open book by page, and the letters before every page
local function walk(doc)
    local text_of, starts, total = ContextExtractor.pageTexts(doc)
    local letters, before = {}, { 0 }
    local scan = StoryGuide.newScan(nil)
    scan.each = function(l) letters[#letters + 1] = l end
    for page = 1, total do before[page + 1] = scan:feed(text_of(page)) end
    return letters, before, total, starts, text_of
end
local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end
local function startsWith(letters, head)
    if #letters < #head then return false end
    for i = 1, #head do
        if letters[i] ~= head[i] then return false end
    end
    return true
end

local function setFontSize(ui, size)
    ui.font:onSetFontSize(size)
    S.settle()
    require("ui/uimanager"):forceRePaint()
    S.settle()
end

local function checkBook(path, label, chapters_start_pages)
    local ui = S.open(path)
    local doc = ui.document
    local letters, before, total, starts, text_of = walk(doc)
    S.note(label .. ": " .. total .. " pages")
    S.check(total >= 12, label .. ": the book has pages enough to end chapters on (" .. total .. ")")
    S.check(same(letters, expected), label .. ": read page by page, the book has exactly the text's letters ("
        .. #letters .. " of " .. #expected .. ")")
    local end_xp = ContextExtractor.documentEndXPointer(doc, total)
    local whole = end_xp and doc:getTextFromXPointers(starts[1], end_xp) or ""
    S.check(same(StoryGuide.letters(whole), letters), label .. ": the same letters as one read of the whole book")

    local t0 = now()
    local result, refused = Import.readBook(doc, guide)
    local took = now() - t0
    if not S.check(result ~= nil, label .. ": the book is read and the guide lined up (" .. tostring(refused) .. ")") then
        S.close()
        return
    end
    local fit = result.fit
    S.note(("%s: %d of %d landmarks, %d of %d chapters, fit %s, %.3f s"):format(label, fit.found, fit.marks,
        fit.chapters_found, fit.chapters, fit.fit, took))
    S.check(fit.fit == "fits" and fit.found == fit.marks and fit.chapters_found == fit.chapters
        and fit.letters == #expected, label .. ": every landmark of the guide is found, and it fits")
    S.check(#result.chapters == #guide.chapters and result.pages == total, label .. ": every chapter's end has a place")

    -- each end on the first page that starts at or after it
    local strict, exact, heading, found_again = 0, 0, 0, 0
    for i, chapter in ipairs(result.chapters) do
        local page = chapter.page
        if page and before[page] >= chapter.pos and (page == 1 or before[page - 1] < chapter.pos) then
            strict = strict + 1
        end
        if chapter.exact and page and before[page] == chapter.pos then exact = exact + 1 end
        -- the part after story chapter i is chapters[i + 2] (the first part is the edition's own pages)
        local next_title = chapters[i + 2] and chapters[i + 2].title
        if page and next_title and startsWith(StoryGuide.letters(text_of(page)), StoryGuide.letters(next_title)) then
            heading = heading + 1
        end
        if page and chapter.xp and doc:getPageFromXPointer(chapter.xp) == page then found_again = found_again + 1 end
    end
    local n = #result.chapters
    S.check(strict == n, label .. ": each chapter's end is passed from the first page that starts at or after it ("
        .. strict .. " of " .. n .. ")")
    S.check(found_again == n, label .. ": the place kept for each end is on that page (" .. found_again .. " of " .. n .. ")")
    if chapters_start_pages then
        S.check(exact == n and heading == n, label .. ": every such page starts exactly there, with the next chapter's heading ("
            .. exact .. " and " .. heading .. " of " .. n .. ")")
    else
        S.check(exact < n, label .. ": chapters end in the middle of a page here (" .. (n - exact) .. " of " .. n .. ")")
    end

    local pages, stale = Import.pagesNow(doc, result.chapters)
    local agree = 0
    for i, chapter in ipairs(result.chapters) do
        if pages[i] == chapter.page then agree = agree + 1 end
    end
    S.check(agree == n and not stale, label .. ": asked again in the same layout, the kept places give the same pages")
    local third = result.chapters[3]
    S.check(Import.lastPassed(pages, third.page - 1) == 2 and Import.lastPassed(pages, third.page) == 3
        and Import.lastPassed(pages, 1) == 0 and Import.lastPassed(pages, total) == n,
        label .. ": a reader has finished a chapter from that page on, not a page before")

    -- another layout: other pages, the same places
    local size = doc.configurable.font_size
    setFontSize(ui, size + 8)
    local letters2, before2, total2 = walk(doc)
    S.note(label .. ": " .. total2 .. " pages at the larger font size")
    S.check(total2 ~= total and doc.info.number_of_pages == doc:getPageCount(),
        label .. ": a larger font size gives other pages (" .. total .. " then " .. total2 .. ")")
    S.check(same(letters2, expected), label .. ": and the same letters page by page")
    local pages2, stale2 = Import.pagesNow(doc, result.chapters)
    local right, early = 0, 0
    for i, chapter in ipairs(result.chapters) do
        -- the kept place is the start of the import layout's page: `before[chapter.page]` letters in
        local kept = before[chapter.page]
        if pages2[i] == StoryGuide.pageOf(before2, kept) then right = right + 1 end
        if pages2[i] and before2[pages2[i]] < chapter.pos then early = early + 1 end
    end
    S.check(right == n and not stale2, label .. ": the kept places give the first page that starts at or after each ("
        .. right .. " of " .. n .. ")")
    S.check(early == 0, label .. ": no chapter's end is passed a page early in the new layout")
    local again = Import.readBook(doc, guide)
    local fresh = 0
    for i, chapter in ipairs(again.chapters) do
        if chapters_start_pages then
            if pages2[i] == chapter.page then fresh = fresh + 1 end
        elseif pages2[i] and chapter.page and pages2[i] >= chapter.page then
            fresh = fresh + 1
        end
    end
    S.check(fresh == n and again.fit.fit == "fits", chapters_start_pages
        and (label .. ": lined up anew in that layout, the pages are the same")
        or (label .. ": lined up anew in that layout, no kept place is earlier than the new one"))
    setFontSize(ui, size)
    S.close()
end

checkBook(book_a, "a file per chapter", true)
checkBook(book_b, "one file", false)

-- ── The guide imported, and the book read ───────────────────────────────────
do
    local ActionCache = require("koassistant.artifacts.action_cache")
    local XrayParser = require("koassistant.xray.xray_parser")
    local XrayMarks = require("koassistant.xray.xray_marks")
    local BookSettings = require("koassistant.books.book_settings")
    local Event = require("ui/event")
    local bytes = readFile(FIXTURES .. "novel_guide.json")

    local ui = S.open(book_a)
    local doc = ui.document
    local plugin = S.plugin
    local file = doc.file
    local function goTo(page)
        ui:handleEvent(Event:new("GotoPage", page))
        S.settle()
    end
    -- the people an X-Ray entry lists, by name
    local function cast(entry)
        local data = entry and XrayParser.parse(entry.result)
        local names = {}
        for i, person in ipairs(type(data) == "table" and data.characters or {}) do names[i] = person.name end
        table.sort(names)
        return table.concat(names, ", "), data
    end
    local function shown()
        local record = Import.record(file, ui)
        return record and record.shown
    end

    goTo(1)
    local read = Import.readBook(doc, guide)
    S.check(Import.canImport(file), "a book with no X-Ray of its own takes a guide")
    local kept, not_kept = Import.keep({ plugin = plugin, file = file, bytes = bytes, guide = guide, read = read,
        mode = "follow", source = "novel_guide.json" })
    S.check(kept, "the guide is kept with the book (" .. tostring(not_kept) .. ")")
    local record = Import.record(file, ui)
    local live = ActionCache.getXrayCache(file)
    local names, data = cast(live)
    S.check(record and record.shown == 0 and ActionCache.isStoryGuide(live) and type(data) == "table"
        and not data.error and names == "",
        "on the first page the book has its guide's X-Ray, and nobody is in it yet")

    -- reading on: a page before the first chapter's end, then the page the second chapter opens
    local pages = Import.pagesNow(doc, record.chapters)
    for page = 2, pages[1] - 1 do goTo(page) end
    S.check(shown() == 0, "on the last page of the first chapter nothing is shown yet")
    goTo(pages[1])
    S.check(shown() == 1, "on the page the second chapter opens, the first chapter's view is there")
    live = ActionCache.getXrayCache(file)
    names, data = cast(live)
    S.check(names == "Ilse Dorn, Mara Venn" and #data.timeline == 1,
        "it holds the two people of the first chapter and one chapter summary (" .. names .. ")")
    local ladder = ActionCache.getXrayLadder(file)
    S.check(#ladder == 1 and ActionCache.isStoryGuide(ladder[1])
        and cast(ladder[1]) == "Ilse Dorn, Mara Venn, Zoë Marlowe",
        "the second chapter's view waits as the one rung ahead (" .. cast(ladder[1]) .. ")")

    -- the underlines on a page of the second chapter: known people, and the one still to be met
    local known, upcoming = {}, {}
    for page = pages[1], pages[2] - 1 do
        goTo(page)
        S.marks()
        for _i, mark in ipairs(XrayMarks._pageMarks() or {}) do
            if mark.ahead then upcoming[mark.name] = true else known[mark.name] = true end
        end
    end
    S.check(known["Mara Venn"] and not upcoming["Mara Venn"], "in the second chapter Mara Venn is underlined as known")
    S.check(upcoming["Zoë Marlowe"] and not known["Zoë Marlowe"],
        "and Zoë Marlowe, who comes in there, as a name still ahead")

    -- the checkpoint engine leaves a guide alone
    plugin:_refreshXrayAutoState()
    local state = plugin._xray_auto_state
    local before_text = ActionCache.getXrayCache(file).result
    S.check(state and state.live_progress == nil and plugin:_fireXrayLadderPromotion() == false
        and ActionCache.getXrayCache(file).result == before_text,
        "the checkpoint engine installs nothing over a guide, on a page turn or when asked")

    -- Spoiler protection off for the book: everything; on again: the reader's place. As a
    -- reader meets it: the setting changes, and a page is turned INSIDE the chapter. (Until
    -- 2026-12-08 this part called the guide's own step after each change, and so passed while
    -- nothing in the app called it: a guide that showed everything stayed so.)
    S.check(pages[2] - pages[1] >= 3, "the second chapter is three pages or more (" .. (pages[2] - pages[1]) .. ")")
    local ds = plugin:_openBookDS()
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, false)
    goTo(pages[2] - 2)
    live = ActionCache.getXrayCache(file)
    S.check(shown() == "all" and live.posture_promoted == true and #ActionCache.getXrayLadder(file) == 0
        and select(2, cast(live)).characters and #select(2, cast(live)).characters == 6,
        "protection turned off for the book and one page turned inside the chapter: the whole guide, all six people")
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, true)
    goTo(pages[2] - 1)
    S.check(shown() == 1 and ActionCache.getXrayCache(file).posture_promoted == nil,
        "protection on again and one page turned: back at the reader's place")
    -- with no page turned at all: what the settings' own lists call after a pick
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, false)
    plugin:_scheduleXrayLadderPromotion()
    S.check(shown() == "all", "a pick in a settings list brings the guide along at once, with no page turned")
    -- and a tapped name on the page asks first too (protection back on, nothing else told)
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, true)
    plugin:openXrayCard("Mara Venn")
    S.settle()
    S.check(shown() == 1, "a name tapped on the page is answered from the guide as it should be shown now")
    S.closeAll()

    -- a jump over chapters is not followed; the reader's own word is
    goTo(pages[4])
    S.check(shown() == 1, "after a jump over three chapters the guide stays where it was")
    goTo(pages[4] + 1)
    S.check(shown() == 1, "and a page turn there still does not follow")
    Import.follow(plugin, { manual = true })
    S.check(shown() == 4 and cast(ActionCache.getXrayCache(file)) == "Ilse Dorn, Mara Venn, Señor Ibáñez, Teodor Brask, Zoë Marlowe",
        "asked for, it shows up to the reader's page: four chapters, five people")

    -- closed and opened again: the guide is still the book's X-Ray and follows on
    S.close()
    ui = S.open(book_a)
    doc, plugin, file = ui.document, S.plugin, ui.document.file
    S.check(Import.inUse(file, ui) and shown() == 4 and ActionCache.isStoryGuide(ActionCache.getXrayCache(file)),
        "after the book is closed and opened again the guide is still its X-Ray")
    local lfs = require("libs/libkoreader-lfs")
    S.check(lfs.attributes(Import.guidePath(file), "mode") == "file", "and the guide's file is beside the book")
    -- and it goes on following in the new session: the last chapter's end, page by page
    local function turnTo(page)
        ui:handleEvent(Event:new("GotoPage", page))
        S.settle()
    end
    local now_pages = Import.pagesNow(doc, Import.record(file, ui).chapters)
    for page = now_pages[4] + 2, now_pages[5] - 1 do turnTo(page) end
    S.check(shown() == 4, "in the new session, on the last page of the fifth chapter, still four chapters")
    turnTo(now_pages[5])
    S.check(shown() == 5, "and on the page after its end, all five: the guide follows after a restart too")

    Import.remove(file, ui)
    S.check(not Import.inUse(file, ui) and ActionCache.getXrayCache(file) == nil
        and #ActionCache.getXrayLadder(file) == 0 and lfs.attributes(Import.guidePath(file), "mode") == nil,
        "Remove takes the views, the record and the file out")
    S.close()
end

-- ── The import through the plugin's own screens ─────────────────────────────
do
    local UI = require("koassistant.xray.story_guide_ui")
    local XrayBrowser = require("koassistant.xray.xray_browser")
    local Event = require("ui/event")
    local guide_file = OUT .. "/low-water-at-oslet.storyguide"
    writeFile(guide_file, readFile(FIXTURES .. "novel_guide.json"))

    local ui = S.open(book_a)
    local doc, plugin, file = ui.document, S.plugin, ui.document.file
    local function goTo(page)
        ui:handleEvent(Event:new("GotoPage", page))
        S.settle()
    end
    local function rows()
        local out = {}
        for _i, b in ipairs(S.buttons(S.top())) do out[#out + 1] = b.text end
        return table.concat(out, " | ")
    end
    local function has(text)
        return rows():find(text, 1, true) ~= nil
    end

    -- the X-Ray button on a book with no X-Ray: as shipped, no import (BookOrbit stopped sharing
    -- guide files), until the reader turns it on in Settings, Advanced
    goTo(3)
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.check(has("Create X-Ray…") and not has("Import a story guide…"),
        "as shipped, the X-Ray button of a book with no X-Ray offers Create X-Ray… and no import")
    S.closeAll()
    do
        local function on() return (plugin.settings:readSetting("features") or {}).story_guide_import == true end
        S.check(not on(), "the switch is off as shipped")
        S.menuPath({ "KOAssistant", "Advanced" })
        local rows = table.concat(S.menuRows(), " | ")
        S.check(rows:find("Import Story Guides (BookOrbit)", 1, true) ~= nil,
            "Settings, Advanced lists Import Story Guides (BookOrbit) (" .. rows .. ")")
        local item = S.menuTap("Import Story Guides (BookOrbit)")
        S.check(on() and item.checked_func and item.checked_func() == true, "a tap on it turns the import on, ticked")
        S.closeMenu()
    end
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.check(has("Create X-Ray…") and has("Import a story guide…"),
        "turned on, the X-Ray button of a book with no X-Ray offers Create X-Ray… and Import a story guide… ("
            .. rows() .. ")")
    S.tap("Import a story guide…")
    S.settle()
    local picker = S.top()
    S.check(picker and picker.title == "Long-press a story guide file to import it" and picker.select_file == true
        and picker.file_filter("low-water-at-oslet.storyguide") and not picker.file_filter("by_chapter.epub"),
        "the row opens KOReader's file picker on story guide files alone")
    S.closeAll()

    -- a picked file: checked against the book off the screen's thread, then ONE message
    S.allowForks()
    UI.check(plugin, file, guide_file)
    S.check(S.waitFor(function() return has("Show story guide") end, 20),
        "the picked file is checked against the book and the message comes")
    local message = S.top()
    S.check(rows() == "Cancel | Show story guide" and type(message.title) == "string"
        and message.title:find("It describes 6 people and has 5 chapter summaries.", 1, true) ~= nil
        and message.title:find("It fits your copy.", 1, true) ~= nil,
        "it says what the guide holds and that it fits, with Cancel and Show story guide")
    S.check(not Import.inUse(file, ui), "nothing is kept before the reader's tap")
    S.tap("Show story guide")
    S.settle()
    S.check(Import.inUse(file, ui) and XrayBrowser.current_title == "Story guide (0 of 5 chapters)",
        "Show story guide keeps it and opens it: the page is titled Story guide (0 of 5 chapters)")
    S.check(S.find("Nothing to show yet (tap to see why)") ~= nil, "and its first page says there is nothing to show yet")
    XrayBrowser:showOptions()
    S.settle()
    S.check(rows() == "Spoiler protection: On ▾ | About this story guide | Remove story guide… | X-Ray Settings… | Quick Settings",
        "its menu has the protection row, About and Remove, none of an X-Ray's own rows, and the settings last (" .. rows() .. ")")
    S.closeAll()

    -- read two chapters; the X-Ray button now opens the guide's own short menu
    local record = Import.record(file, ui)
    local pages = Import.pagesNow(doc, record.chapters)
    for page = 4, pages[2] do goTo(page) end
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.check(rows() == "Open story guide | Spoiler protection: On ▾ | About this story guide | Remove story guide… | Close"
        and S.top().title:find('Showing what it says through "Two: The Ledger".', 1, true) ~= nil,
        "the X-Ray button of a book that shows a guide: Open, the protection row, About, Remove, and what is shown now")
    S.tap("Open story guide")
    S.settle()
    S.check(XrayBrowser.current_title == "Story guide (2 of 5 chapters)", "Open shows the guide two chapters in")
    S.closeAll()

    -- The protection row, through the setting's real list: Off there shows the whole guide in
    -- the menu that comes back, with no page turned
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.tap("Spoiler protection: On ▾")
    S.settle()
    S.check(has("Off") and has("On"), "the row opens the Spoiler Protection list (" .. rows() .. ")")
    S.tap({ " Off$" }) -- the list marks the row in use: "○ Off"
    S.settle()
    S.check(Import.record(file, ui).shown == "all" and has("Spoiler protection: Off ▾")
        and S.top().title:find("Showing everything: spoiler protection is off for this book.", 1, true) ~= nil,
        "Off picked there: the whole guide at once, and the menu is back and says so (" .. rows() .. ")")
    S.check(not has("Show it up to my page"), "with everything shown there is nothing to bring to the page")
    S.tap("Open story guide")
    S.settle()
    S.check(XrayBrowser.current_title == "Story guide (everything)", "the page is titled Story guide (everything)")
    S.shot("story_guide_everything")
    -- from the page's own menu, protection on again: the open page takes the view where it stands
    XrayBrowser:showOptions()
    S.settle()
    S.check(has("Spoiler protection: Off ▾"), "the page's menu has the row too (" .. rows() .. ")")
    S.tap("Spoiler protection: Off ▾")
    S.settle()
    S.tap({ " On$" })
    S.settle()
    S.check(Import.record(file, ui).shown == 2 and XrayBrowser.menu ~= nil
        and XrayBrowser.current_title == "Story guide (2 of 5 chapters)"
        -- (a Menu's title is drawn by its title bar's text widget: that is what the screen
        -- shows; the bar's and the menu's own title fields keep the first title)
        and XrayBrowser.menu.title_bar.title_widget.text == "Story guide (2 of 5 chapters)",
        "On picked from the open page: back at the reader's place, and the page itself says 2 of 5 chapters ("
            .. tostring(XrayBrowser.menu and XrayBrowser.menu.title_bar.title_widget.text) .. ")")
    S.shot("story_guide_back_at_place")
    XrayBrowser:showOptions()
    S.settle()
    S.check(has("Spoiler protection: On ▾") and has("About this story guide"),
        "and its menu is still the guide's own (" .. rows() .. ")")
    S.closeAll()

    -- a setting changed on another screen and no page turned: every door shows what holds now
    local BookSettings = require("koassistant.books.book_settings")
    local ds = plugin:_openBookDS()
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, false)
    plugin:_showLiveXray(file) -- the Book Hub's row, a result's own window: the page, opened
    S.settle()
    S.check(XrayBrowser.current_title == "Story guide (everything)",
        "protection turned off elsewhere, the guide's page opened: everything, as the setting says")
    S.closeAll()
    ds:delSetting(BookSettings.KEY_SPOILER_FREE)
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.check(S.top().title:find('Showing what it says through "Two: The Ledger".', 1, true) ~= nil,
        "protection back on elsewhere, the X-Ray button tapped: the reader's place")
    S.closeAll()

    -- a jump: the menu offers to bring the guide to the page, and does
    goTo(pages[4])
    plugin:executeBookLevelAction("xray")
    S.settle()
    local follow = 'Show it up to my page (through "Four: Low Water")'
    S.check(has(follow), "after a jump over two chapters the menu offers to show it up to the page")
    S.tap(follow)
    S.settle()
    S.check(Import.record(file, ui).shown == 4 and XrayBrowser.current_title == "Story guide (4 of 5 chapters)",
        "and that row shows it there")
    S.closeAll()

    -- Remove, after its question
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.tap("Remove story guide…")
    S.settle()
    S.tap("Remove")
    S.settle()
    S.check(not Import.inUse(file, ui), "Remove asks, then takes the guide out")
    S.closeAll()
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.check(has("Create X-Ray…") and has("Import a story guide…"), "and the X-Ray button offers both again")
    S.closeAll()

    -- With spoiler protection off for the book, the import says the whole guide and shows it
    local lfs = require("libs/libkoreader-lfs")
    local ActionCache = require("koassistant.artifacts.action_cache")
    ds:saveSetting(BookSettings.KEY_SPOILER_FREE, false)
    UI.check(plugin, file, guide_file)
    S.check(S.waitFor(function() return has("Show the whole guide") end, 20),
        "protection off for the book: the message's button reads Show the whole guide")
    S.check(S.top().title:find("so the whole guide is shown at once, spoilers included", 1, true) ~= nil,
        "and the message says so in a paragraph of its own")
    S.shot("story_guide_message_whole")
    S.tap("Show the whole guide")
    S.settle()
    S.check(Import.record(file, ui).shown == "all" and XrayBrowser.current_title == "Story guide (everything)",
        "it opens titled Story guide (everything)")
    S.closeAll()
    ds:delSetting(BookSettings.KEY_SPOILER_FREE)

    -- "Delete all" for the book (the Book Hub's menu, the list of saved results): the guide goes
    -- with its view, and the X-Ray button is a book's with no X-Ray again
    goTo(pages[2] + 1)
    S.check(Import.record(file, ui).shown == 2, "(protection on again and a page turned: the reader's place)")
    ActionCache.clearAll(file)
    S.settle()
    S.check(not Import.active(plugin) and not Import.inUse(file, ui)
        and lfs.attributes(Import.guidePath(file), "mode") == nil,
        "after Delete all the guide is taken out with its view: no record, no file")
    S.check(plugin:_fireXrayLadderPromotion() == false and ActionCache.getXrayCache(file) == nil,
        "and nothing writes a view back")
    plugin:executeBookLevelAction("xray")
    S.settle()
    S.check(has("Create X-Ray…") and has("Import a story guide…"), "the X-Ray button offers Create and Import again")
    S.closeAll()
    S.close()
end

-- ── What a reader may see at two of those ends ──────────────────────────────
local ends = StoryGuide.chapterEnds(guide)
local first, first_counts = StoryGuide.viewAt(guide, ends[1].to)
local last, last_counts = StoryGuide.viewAt(guide, ends[#ends].to)
S.check(first.characters and #first.characters == 2 and #first.timeline == 1 and first_counts.people == 2,
    "after the first chapter the guide shows the two people met so far and one chapter summary")
S.check(last.characters and #last.characters == 6 and #last.timeline == #ends and last_counts.people == 6,
    "after the last chapter it shows all six and every chapter's summary")

S.finish()
