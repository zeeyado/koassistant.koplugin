--[[
B906, the X-Ray browser's lists of entries on KOReader's real list: a line of
description under each name, drawn inside the row KOReader builds for it.

  1. A category page (the third book's Cast): every entry's row shows its
     name in bold, its role beside it and the start of its description
     underneath, both lines painted inside the row's own rectangle; the page
     holds a few rows fewer than a page of names, every row the same height;
     the heading over the carried entries is its words in regular weight,
     low on the line that opens them; a carried row names its book at its end.
  2. The row's own tap (KOReader's handler, flash included) opens the entry.
  3. The search's results are the same rows: an entry's kind at the row's
     end; for an entry found by its text, the sentence that holds the word
     (from a few words before it when it stands far into a long sentence); a
     carried entry's book; each other book's results under a heading, and so
     this book's other X-Rays'. On the way back the category page and the
     first page have their own rows.
  4. The carried list: plain rows on its first page, described rows with the
     kind and the source at the row's end on "All"; from a carried entry's
     page, the picker of the entry it belongs to lists this book's entries
     with their lines.
  5. The lookup's lists outside the browser (a name two of this book's
     X-Rays hold; a word only an earlier book's X-Ray holds): the same rows
     and headings, on pages sized for two lines.
  6. The setting, changed the way a reader changes it (Settings, Reading &
     Library, X-Ray, Entry Lists): Names only gives KOReader's own rows back
     with the role in the right column, and in the results the indented
     names under bold headings; changed back, the lines return.
  7. A right-to-left interface: the name stands at the row's right end.
  8. From the first book, a later book's results behind their confirm: the
     same rows under that book's heading.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Screen, UIManager = S.Screen, S.UIManager
local Geom = require("ui/geometry")
local XrayBrowser = require("koassistant.xray.xray_browser")
local ListRows = require("koassistant.ui.list_rows")

-- A reader who changes a setting has been through the Setup Wizard:
-- unfinished, its welcome opens over the page with the plugin's menu
local profile = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua")
profile:saveSetting("setup_wizard_completed", true)
profile:flush()

local ui = S.open("Mock Series 3")
local file = ui.document.file

local function openXray(book_file)
    S.plugin:_showLiveXray(book_file or file)
    S.settle()
    UIManager:forceRePaint()
    local top = S.top()
    if top ~= XrayBrowser.menu then
        -- the checks below read the screen: nothing may cover the list
        S.check(false, "the X-Ray is the window on top (found: "
            .. tostring(top and (top.name or top.title or top.text)) .. ")")
    end
    return XrayBrowser.menu
end

--- Dark pixels in a rectangle of the screen
local function dark(x0, y0, x1, y1)
    local n = 0
    for x = math.max(0, x0), math.min(Screen.bb:getWidth() - 1, x1) do
        for y = math.max(0, y0), math.min(Screen.bb:getHeight() - 1, y1) do
            if Screen.bb:getPixel(x, y):getColor8().a < 128 then n = n + 1 end
        end
    end
    return n
end

--- Every text a row draws, in the order of its parts
local function drawn(row)
    local out = {}
    local function walk(w, depth)
        if type(w) ~= "table" or depth > 14 then return end
        if type(w.text) == "string" and w.face and w.getBaseline then
            out[#out + 1] = w
            return
        end
        for i = 1, #w do walk(w[i], depth + 1) end
    end
    walk(row._underline_container, 0)
    return out
end
local function words(row)
    if not row then return "no row" end
    local out = {}
    for _idx, t in ipairs(drawn(row)) do
        if t.text ~= "" then out[#out + 1] = t.text end
    end
    return table.concat(out, "|")
end
-- The row of the page on screen with this text (or matching a Lua pattern
-- given as { pattern }), and its place on the page
local function rowOf(menu, name)
    for i, row in ipairs(menu.item_group) do
        local text = row.entry and row.entry.text
        if type(name) == "table" then
            if type(text) == "string" and text:find(name[1]) then return row, i end
        elseif text == name then
            return row, i
        end
    end
end
-- That row on whichever page of the list holds it, as a reader turns the
-- pages (a roomy page holds fewer rows, and how many entries are carried
-- depends on the scenarios run before this one in the same home)
local function rowOnAnyPage(menu, name)
    for p = 1, menu.page_num or 1 do
        if menu.page ~= p then
            menu:onGotoPage(p)
            UIManager:forceRePaint()
        end
        local row = rowOf(menu, name)
        if row then return row, p end
    end
end
-- The row under that one
local function rowUnder(menu, name)
    local _row, i = rowOf(menu, name)
    return i and menu.item_group[i + 1]
end
-- The title a list shows now (KOReader's title bar keeps a changed title in
-- its text widget)
local function shownTitle(menu)
    local bar = menu and menu.title_bar
    return tostring(bar and bar.title_widget and bar.title_widget.text or (menu and menu.title) or "")
end

--- A described row as the screen shows it: where its two lines are, and how
--- much ink each holds
local function lines(row)
    local content = row._underline_container[1]
    local group = content[1]
    local title, detail = group[1], group[2]
    local h = row.dimen.h
    local top = row.dimen.y + math.floor((h - group:getSize().h) / 2)
    local title_h = title:getSize().h
    local out = { title_top = top, title_bottom = top + title_h, has_detail = detail ~= nil }
    out.title_ink = dark(row.dimen.x, top + 2, row.dimen.x + row.dimen.w, top + title_h - 2)
    if detail then
        out.detail_top = top + title_h
        out.detail_bottom = out.detail_top + detail:getSize().h
        out.detail_ink = dark(row.dimen.x, out.detail_top + 2, row.dimen.x + row.dimen.w, out.detail_bottom - 2)
    end
    return out
end
-- Both lines of a described row are on the screen, inside the row
local function bothLines(row)
    local l = row and row.entry.list_row and lines(row)
    return l and l.has_detail and l.title_ink > 20 and l.detail_ink > 20
        and l.title_top >= row.dimen.y and l.detail_bottom <= row.dimen.y + row.dimen.h
end

--- A group's heading as the screen shows it: drawn by the row engine as its
--- words alone in regular weight, with no ink in the upper third of its row
--- and its ink below that (it stands on the line that opens its group)
local function isHeading(row)
    if not (row and row.entry.list_row and row.entry.list_row.heading) then return false, "no heading row" end
    local t = drawn(row)
    -- (the row's own frame: with a keyboard, KOReader draws a shortcut's box
    -- beside it, as high as the row)
    local frame = row._underline_container.dimen
    local x, y, w, h = frame.x, frame.y, frame.w, frame.h
    local third = math.floor(h / 3)
    local above = dark(x, y + 1, x + w, y + third)
    local below = dark(x, y + third + 1, x + w, y + h - 6)
    local said = "drawn: " .. words(row) .. (t[1] and t[1].bold and " (bold)" or "")
        .. ", ink in the upper third " .. above .. ", below it " .. below
    return #t == 1 and t[1].text == row.entry.text and not t[1].bold and above == 0 and below > 20, said
end

-- ── 1. A category page ──────────────────────────────────────────────────────
local menu = openXray()
local plain_perpage, plain_h = menu.perpage, menu.item_dimen.h
S.check(#XrayBrowser.nav_stack == 0 and plain_perpage >= 10, "the X-Ray opens on its first page (" .. plain_perpage
    .. " rows a page, each " .. plain_h .. " px)")
S.tap({ "^Cast" })
UIManager:forceRePaint()
menu = S.top()
local cast_perpage, cast_h = menu.perpage, menu.item_dimen.h
S.note("Cast:", #menu.item_table, "rows,", cast_perpage, "a page, each", cast_h, "px; a page of names:",
    plain_perpage, "rows of", plain_h, "px")
S.check(cast_perpage < plain_perpage and menu.list_rows_look == "roomy",
    "a page of described rows holds fewer rows than a page of names, in the look a new install has (roomy)")
S.check(#menu.item_group == math.min(cast_perpage, #menu.item_table), "and the page is full of them")
local same_height = true
for _idx, row in ipairs(menu.item_group) do
    if row.dimen.h ~= cast_h then same_height = false end
end
S.check(same_height, "every row of the page has the same height")

local first = menu.item_group[1]
S.check(words(first) == "Tamsin Vael|  ·  |Orchard warden|… has come inland to mind the sea-orchard. She distrusts the quiet.",
    "an entry's row: the name, its role beside it, its description after the name underneath (" .. words(first) .. ")")
local t = drawn(first)
S.check(t[1].bold == true and not t[3].bold and t[4].face.size < t[1].face.size,
    "the name in bold, the role in regular weight, the line below in a smaller size")
S.check(t[1].face.size > t[3].face.size, "the name larger than the role beside it (roomy)")
local all_drawn, shown = true, 0
for _idx, row in ipairs(menu.item_group) do
    if row.entry.list_row and not row.entry.list_row.heading then
        shown = shown + 1
        if not bothLines(row) then
            all_drawn = false
            local l = lines(row)
            S.note("not drawn whole:", row.entry.text, "title ink", l.title_ink, "detail ink", tostring(l.detail_ink),
                "lines", l.title_top, tostring(l.detail_bottom), "row", row.dimen.y, row.dimen.y + row.dimen.h)
        end
    end
end
S.check(shown >= cast_perpage - 1 and all_drawn, "both lines of every described row are painted inside the row's own rectangle ("
    .. shown .. " rows)")
-- (how many are carried depends on the scenarios run before this one in the
-- same home, so the heading is found by its words)
local header = rowOnAnyPage(menu, { "^From earlier books %(%d+%)$" })
local is_heading, heading_said = isHeading(header)
S.check(is_heading, "the heading between this book's entries and the carried ones: its words in regular weight, "
    .. "low on the line that opens them, white above (" .. heading_said .. ")")
S.check(header and header.dimen.h == cast_h, "in a row as high as the others")
local carried, carried_page = rowOnAnyPage(menu, "Cass Merrow")
S.note("the carried entry's row is on page", tostring(carried_page), "of", tostring(menu.page_num))
S.check(carried and words(carried) == "Cass Merrow|  ·  |Tide clerk|Book 1|… records the tides and keeps Tamsin honest. Dry-witted, always cold.",
    "a carried entry's row names its book at the row's end (" .. words(carried) .. ")")
local book_word = carried and drawn(carried)[4]
S.check(book_word and book_word.face.size < t[1].face.size
    and book_word.fgcolor:getColor8().a > t[1].fgcolor:getColor8().a, "in a small grey word")
if menu.page ~= 1 then
    menu:onGotoPage(1)
    UIManager:forceRePaint()
end
first = menu.item_group[1]
S.check(rowOf(menu, "Tamsin Vael").entry.mandatory == nil, "a described row has no right column")
S.shot("cast")

-- ── 2. The row's own tap opens the entry ────────────────────────────────────
first:onTapSelect(nil, { pos = Geom:new{ x = first.dimen.x + 20, y = first.dimen.y + 20 } })
S.settle()
local entry_page = S.top()
S.check(entry_page ~= menu and tostring(entry_page.title):find("Tamsin Vael", 1, true) ~= nil,
    "a tap on a described row opens that entry (" .. tostring(entry_page.title) .. ")")
UIManager:close(entry_page)
S.settle()
S.check(S.top() == menu, "and closing it shows the list again")

-- ── 3. The search's results: the same rows ──────────────────────────────────
local function search(query)
    XrayBrowser:showSearchResults(query)
    S.settle()
    UIManager:forceRePaint()
end
local function back()
    menu:onReturn()
    S.settle()
    UIManager:forceRePaint()
end
search("Tamsin")
S.check(menu.perpage == cast_perpage and menu.item_dimen.h == cast_h,
    "the search's results, opened from the category page, are a page of described rows too (" .. menu.perpage
    .. " a page)")
local hit = rowOf(menu, "Tamsin Vael")
S.check(words(hit) == "Tamsin Vael|  ·  |Orchard warden|Cast|… has come inland to mind the sea-orchard. She distrusts the quiet.",
    "a result's row: the name, its role, its kind at the row's end, its line underneath (" .. words(hit) .. ")")
S.check(bothLines(hit), "both lines painted inside the row")
local add = rowOf(menu, { "^Add \"Tamsin\" as an alias" })
S.check(add and not add.entry.list_row and drawn(add)[1].bold == true,
    "the page's own row (Add as an alias…) is KOReader's, bold as it was")
local from2 = rowOf(menu, "From Mock Series 2 - The Ferry")
is_heading, heading_said = isHeading(from2)
S.check(is_heading, "another book's results stand under a heading: its words in regular weight, low on the line "
    .. "that opens them (" .. heading_said .. ")")
local under = rowUnder(menu, "From Mock Series 2 - The Ferry")
S.check(words(under) == "Tamsin Vael|  ·  |Lantern keeper|Cast|… crosses to the ferry route this volume, still keeping the light from the far shore.",
    "and under it that book's entry with that book's line, not indented (" .. words(under) .. ")")
S.shot("results")
-- this book's other X-Rays, from the page's last row
S.tap({ "^Search this book's section X%-Rays" })
UIManager:forceRePaint()
local chapter_heading = rowOf(menu, { "Chapter 2" })
is_heading, heading_said = isHeading(chapter_heading)
S.check(shownTitle(menu):find("Other X-Rays", 1, true) ~= nil and is_heading and menu.perpage == cast_perpage,
    "this book's other X-Rays' results: each X-Ray's heading over its described rows (" .. shownTitle(menu)
    .. "; " .. heading_said .. ")")
local section_hit = rowUnder(menu, { "Chapter 2" })
S.check(section_hit and section_hit.entry.list_row and words(section_hit):find("^Gil shows Tamsin the grafting knife|") ~= nil,
    "with the section's own entry under it (" .. words(section_hit) .. ")")
back()
back()
-- an entry found by its text: the sentence that holds the word
search("quiet")
hit = rowOf(menu, "Tamsin Vael")
S.check(words(hit) == "Tamsin Vael|  ·  |Orchard warden|Cast (desc.)|She distrusts the quiet.",
    "an entry found by its text shows the sentence that holds the word, not its first one (" .. words(hit) .. ")")
S.check(bothLines(hit), "painted inside the row")
back()
search("wake")
hit = rowOf(menu, "Oswin Tarr")
S.check(words(hit) == "Oswin Tarr|  ·  |Lock keeper|Cast (desc.)|… and knew every boat by its wake.",
    "a word far into a long sentence: the line starts a few words before it (" .. words(hit) .. ")")
back()
search("ferryman")
hit = rowOf(menu, "Elias Penrose")
S.check(words(hit) == "Elias Penrose|  ·  |Deckhand|Book 2|The passengers call him the ferryman, though the title is Orrin's.",
    "a carried entry found by its text: its book at the row's end, the sentence that holds the word underneath ("
    .. words(hit) .. ")")
is_heading, heading_said = isHeading(rowOf(menu, { "^Carried from" }))
S.check(is_heading, "under the carried entries' heading (" .. heading_said .. ")")
back()
S.check(menu.perpage == cast_perpage and words(menu.item_group[1]):find("has come inland", 1, true) ~= nil,
    "back on the category page the described rows are there again (" .. menu.perpage .. " a page)")
back()
S.check(#XrayBrowser.nav_stack == 0 and menu.perpage == plain_perpage and menu.item_dimen.h == plain_h,
    "and the first page has the list's own rows")

-- ── 4. The carried list, and the picker from a carried entry's page ─────────
S.tap({ "^Carried from earlier books" })
UIManager:forceRePaint()
S.check(menu.perpage == plain_perpage and not menu.item_group[1].entry.list_row,
    "the carried list's first page is plain rows")
S.tap("All")
UIManager:forceRePaint()
S.check(menu.perpage == cast_perpage, "its All page is described rows")
local elias = rowOf(menu, "Elias Penrose")
S.check(elias and words(elias) == "Elias Penrose|  ·  |Deckhand|Cast · Mock Series 2 - The Ferry|… poles the ferry through the shallows. The passengers call him the ferryman, though the title is Orrin's.",
    "each with its kind and the book it comes from at the row's end (" .. words(elias) .. ")")
S.check(bothLines(elias), "and its line painted inside the row")
S.tap("Elias Penrose")
S.tap("Link to an entry of this book…")
UIManager:forceRePaint()
S.check(S.top() == menu and shownTitle(menu):find("Elias Penrose is which", 1, true) ~= nil
    and menu.perpage == cast_perpage,
    "from a carried entry's page, the picker of the entry it belongs to is a page of described rows ("
    .. shownTitle(menu) .. ")")
local gil = rowOf(menu, "Gil Rook")
S.check(words(gil) == "Gil Rook|  ·  |Grafter|… grafts the salt-apple rows and talks to the trees more than to people.",
    "each of this book's entries with its role and its line (" .. words(gil) .. ")")
S.check(bothLines(gil), "painted inside the row")
local other_name = rowOf(menu, "ミラ・エル・ソーン")
S.check(other_name and words(other_name):find("|Survey apprentice|ミラ|…", 1, true) ~= nil,
    "an entry's first other name stands at the row's end (" .. words(other_name) .. ")")
S.shot("picker")
S.closeAll()

-- ── 5. The lookup's lists outside the browser ───────────────────────────────
local Dialogs = require("koassistant.ui.dialogs")
local Actions = require("koassistant.prompts.actions")
local function lookup(text)
    Dialogs.executeDirectAction(ui, Actions.highlight.xray_lookup, text, S.plugin.configuration, S.plugin)
    S.settle()
    UIManager:forceRePaint()
    return S.top()
end
-- "Tamsin" is no one's name: the main X-Ray and the section's both hold it
local across = lookup("Tamsin")
S.check(across and across ~= XrayBrowser.menu and across.item_table
    and shownTitle(across):find("across", 1, true) ~= nil,
    "a lookup of a name two of this book's X-Rays hold lands on the list across them (" .. shownTitle(across) .. ")")
hit = rowOf(across, "Tamsin Vael")
S.check(words(hit) == "Tamsin Vael|  ·  |Orchard warden|Cast|… has come inland to mind the sea-orchard. She distrusts the quiet.",
    "with the same row (" .. words(hit) .. ")")
S.check(across.item_dimen.h >= ListRows.rowHeight(across.font_size, across.linesize) and bothLines(hit),
    "its page sized for two lines, both painted inside the row (" .. across.perpage .. " rows a page, each "
    .. across.item_dimen.h .. " px)")
is_heading, heading_said = isHeading(rowOf(across, { "Main X%-Ray$" }))
S.check(is_heading, "and each X-Ray's heading low on the line that opens its results (" .. heading_said .. ")")
S.shot("across")
S.closeAll()
-- a word no X-Ray of this book holds, and an earlier book's does
local earlier = lookup("cracked")
S.check(earlier and earlier.item_table and shownTitle(earlier) == "Results for \"cracked\" (1)",
    "a word only an earlier book's X-Ray holds lands on that book's results (" .. shownTitle(earlier) .. ")")
is_heading, heading_said = isHeading(rowOf(earlier, "From Mock Series 1 - The Lantern"))
S.check(is_heading, "under that book's heading (" .. heading_said .. ")")
hit = rowUnder(earlier, "From Mock Series 1 - The Lantern")
S.check(hit and hit.entry.list_row and words(hit) == "Tamsin finds the cracked lens|Story Arc"
    and earlier.item_dimen.h >= ListRows.rowHeight(earlier.font_size, earlier.linesize),
    "the event's row, on a page sized for described rows (" .. words(hit) .. ")")
S.closeAll()

-- ── 6. The setting, as a reader changes it ──────────────────────────────────
S.menuPath({ "KOAssistant", "Reading & Library", "X-Ray", { "^Entry Lists: Roomy" } })
S.menuTap("Names only")
S.closeMenu()
menu = openXray()
S.tap({ "^Cast" })
UIManager:forceRePaint()
S.check(menu.perpage == plain_perpage and menu.item_dimen.h == plain_h,
    "Names only: a category page holds the list's own rows (" .. menu.perpage .. " a page)")
first = menu.item_group[1]
t = drawn(first)
S.check(not first.entry.list_row and words(first) == "Tamsin Vael|Orchard warden" and not t[1].bold,
    "each row is KOReader's own: the name, and the role in the right column (" .. words(first) .. ")")
carried = rowOf(menu, "Cass Merrow")
S.check(carried and words(carried) == "Cass Merrow|Tide clerk · Book 1",
    "a carried row keeps its role and its book there (" .. words(carried) .. ")")
header = rowOf(menu, { "^From earlier books %(%d+%)$" })
S.check(header and not header.entry.list_row and drawn(header)[1].bold == true,
    "the heading over the carried entries is the bold row it was")
search("Tamsin")
S.check(menu.perpage == plain_perpage and menu.item_dimen.h == plain_h,
    "the search's results are the list's own rows (" .. menu.perpage .. " a page)")
from2 = rowOf(menu, "From Mock Series 2 - The Ferry")
S.check(from2 and not from2.entry.list_row and drawn(from2)[1].bold == true,
    "another book's heading is the bold row it was")
under = rowUnder(menu, "From Mock Series 2 - The Ferry")
S.check(under and not under.entry.list_row and words(under) == "  Tamsin Vael|Cast",
    "and under it the indented name with its kind in the right column (" .. words(under) .. ")")
S.closeAll()
local names_across = lookup("Tamsin")
hit = names_across and names_across.item_group and rowOf(names_across, "  Tamsin Vael")
S.check(hit and not hit.entry.list_row and words(hit) == "  Tamsin Vael|Cast"
    and rawget(names_across, "_list_rows") == nil,
    "the lookup's list across X-Rays is KOReader's own list again (" .. words(hit) .. ")")
S.closeAll()
-- Compact: the name at the list's size, as many described rows as two lines allow
S.menuPath({ "KOAssistant", "Reading & Library", "X-Ray", { "^Entry Lists: Names Only" } })
S.menuTap("Compact (more entries on a page)")
S.closeMenu()
menu = openXray()
S.tap({ "^Cast" })
UIManager:forceRePaint()
local compact_perpage = menu.perpage
first = menu.item_group[1]
t = drawn(first)
S.check(menu.list_rows_look == "compact" and compact_perpage > cast_perpage and compact_perpage < plain_perpage
    and compact_perpage >= plain_perpage - 3,
    "Compact: a few rows fewer than a page of names, more than a roomy page (" .. compact_perpage .. " a page)")
S.check(words(first) == "Tamsin Vael|  ·  |Orchard warden|… has come inland to mind the sea-orchard. She distrusts the quiet."
    and t[1].bold == true and t[1].face.size == t[3].face.size and bothLines(first),
    "its rows: the name in bold at the list's own size, the line below, both painted inside the row")
S.closeAll()

-- Two lines: more of each description, in a box of two lines
S.menuPath({ "KOAssistant", "Reading & Library", "X-Ray", { "^Entry Lists: Compact" } })
S.menuTap("Two lines of description")
S.closeMenu()
menu = openXray()
S.tap({ "^Cast" })
UIManager:forceRePaint()
first = menu.item_group[1]
t = drawn(first)
local box = t[4]
S.note("Two lines:", menu.perpage, "rows a page, each", menu.item_dimen.h, "px;", words(first))
S.check(menu.list_rows_look == "two_lines" and menu.perpage < compact_perpage and menu.perpage <= cast_perpage,
    "Two lines: the fewest described rows a page (" .. menu.perpage .. ")")
S.check(box and type(box.vertical_string_list) == "table" and #box.vertical_string_list >= 1
    and box.text:find("^… has come inland to mind the sea%-orchard%. %S") ~= nil
    and t[1].face.size > t[3].face.size,
    "its rows: the description runs on past its first sentence, under the larger name (" .. tostring(box and box.text) .. ")")
local two_ok, two_seen = true, 0
for _idx, row in ipairs(menu.item_group) do
    if row.entry.list_row and not row.entry.list_row.heading then
        two_seen = two_seen + 1
        local d = drawn(row)
        local detail = d[#d]
        if not bothLines(row) then two_ok = false end
        if detail and detail.vertical_string_list and #detail.vertical_string_list > 2
                and not detail.text:find("…", 1, true) then
            -- more than two lines of text: the box shows two and marks the cut itself
            if (detail.lines_per_page or 2) > 2 then two_ok = false end
        end
    end
end
S.check(two_seen >= menu.perpage - 1 and two_ok, "every row's name and description painted inside its row ("
    .. two_seen .. " rows)")
S.closeAll()

S.menuPath({ "KOAssistant", "Reading & Library", "X-Ray", { "^Entry Lists: Two Lines" } })
S.menuTap("Roomy (a larger name, a line of description)")
S.closeMenu()
menu = openXray()
S.tap({ "^Cast" })
UIManager:forceRePaint()
S.check(menu.perpage == cast_perpage and menu.item_group[1].entry.list_row ~= nil
    and menu.list_rows_look == "roomy"
    and words(menu.item_group[1]) == "Tamsin Vael|  ·  |Orchard warden|… has come inland to mind the sea-orchard. She distrusts the quiet.",
    "changed back to Roomy, the rows are as a new install shows them")
S.closeAll()

-- ── 7. A right-to-left interface ────────────────────────────────────────────
local BD = require("ui/bidi")
BD.setup("ar")
menu = openXray()
S.tap({ "^Cast" })
UIManager:forceRePaint()
local jory = rowOf(menu, "Jory")
local lj = lines(jory)
local third = math.floor(jory.dimen.w / 3)
local left_ink = dark(jory.dimen.x, lj.title_top + 2, jory.dimen.x + third, lj.title_bottom - 2)
local right_ink = dark(jory.dimen.x + jory.dimen.w - third, lj.title_top + 2, jory.dimen.x + jory.dimen.w, lj.title_bottom - 2)
S.check(BD.mirroredUILayout() and right_ink > 20 and left_ink == 0,
    "in a right-to-left interface a short name and its role stand at the row's right end (ink left " .. left_ink
    .. ", right " .. right_ink .. ")")
local detail_right = dark(jory.dimen.x + jory.dimen.w - third, lj.detail_top + 2, jory.dimen.x + jory.dimen.w, lj.detail_bottom - 2)
S.check(detail_right > 20, "and the line below ends there too")
header = rowOf(menu, { "^From earlier books %(%d+%)$" })
local hf = header._underline_container.dimen
local hx, hy, hw, hh = hf.x, hf.y, hf.w, hf.h
third = math.floor(hw / 3)
local head_left = dark(hx, hy + 1, hx + third, hy + hh - 6)
local head_right = dark(hx + hw - third, hy + 1, hx + hw, hy + hh - 6)
S.check(head_right > 20 and head_left == 0, "and a heading stands at the right end too (ink left " .. head_left
    .. ", right " .. head_right .. ")")
S.closeAll()
BD.setup("en")

-- ── 8. A later book's results, behind their confirm ─────────────────────────
-- (the first book, protected: the books after it are held back, one a confirm)
local first_book = S.open("Mock Series 1")
menu = openXray(first_book.document.file)
search("Tamsin")
local later_row = rowOf(menu, { "^Search Mock Series 2 %- The Ferry too" })
S.check(later_row and not later_row.entry.list_row, "the first book's results offer the next book behind a confirm")
if later_row then
    S.tap({ "^Search Mock Series 2 %- The Ferry too" })
    S.tap("Search this book")
    UIManager:forceRePaint()
    local later = S.top()
    S.check(later and later ~= menu and later.item_table
        and shownTitle(later):find("in Mock Series 2", 1, true) ~= nil,
        "confirmed, that book's results open on a list of their own (" .. shownTitle(later) .. ")")
    is_heading, heading_said = isHeading(rowOf(later, "From Mock Series 2 - The Ferry (later in the series)"))
    S.check(is_heading, "under the book's heading (" .. heading_said .. ")")
    hit = rowUnder(later, "From Mock Series 2 - The Ferry (later in the series)")
    S.check(words(hit) == "Tamsin Vael|  ·  |Lantern keeper|Cast|… crosses to the ferry route this volume, still keeping the light from the far shore."
        and bothLines(hit),
        "the entry with that book's line, both lines painted inside the row (" .. words(hit) .. ")")
    S.shot("later_book")
end
S.closeAll()

S.finish()
