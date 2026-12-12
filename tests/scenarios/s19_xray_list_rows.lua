--[[
B906, the X-Ray browser's lists of entries on KOReader's real list: a line of
description under each name, drawn inside the row KOReader builds for it.

  1. A category page (the third book's Cast): every entry's row shows its
     name in bold, its role beside it and the start of its description
     underneath, both lines painted inside the row's own rectangle; the page
     holds a few rows fewer than a page of names, every row the same height;
     the header row is KOReader's own; a carried row names its book at its end.
  2. The row's own tap (KOReader's handler, flash included) opens the entry.
  3. The pages around it keep the list's own row count: the search's results
     opened from the category page, the category page again on the way back,
     the first page.
  4. The carried list: plain rows on its first page, described rows with the
     kind and the source at the row's end on "All".
  5. The setting, changed the way a reader changes it (Settings, Reading &
     Library, X-Ray, Entry Lists): Names only gives KOReader's own rows back
     with the role in the right column; changed back, the lines return.
  6. A right-to-left interface: the name stands at the row's right end.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Screen, UIManager = S.Screen, S.UIManager
local Geom = require("ui/geometry")
local XrayBrowser = require("koassistant.xray.xray_browser")

-- A reader who changes a setting has been through the Setup Wizard:
-- unfinished, its welcome opens over the page with the plugin's menu
local profile = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua")
profile:saveSetting("setup_wizard_completed", true)
profile:flush()

local ui = S.open("Mock Series 3")
local file = ui.document.file

local function openXray()
    S.plugin:_showLiveXray(file)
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
    local out = {}
    for _idx, t in ipairs(drawn(row)) do
        if t.text ~= "" then out[#out + 1] = t.text end
    end
    return table.concat(out, "|")
end
-- The row with this text (or matching a Lua pattern given as { pattern })
local function rowOf(menu, name)
    for _idx, row in ipairs(menu.item_group) do
        local text = row.entry and row.entry.text
        if type(name) == "table" then
            if type(text) == "string" and text:find(name[1]) then return row end
        elseif text == name then
            return row
        end
    end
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
S.check(cast_perpage < plain_perpage and cast_perpage >= plain_perpage - 3,
    "a page of described rows holds a few rows fewer than a page of names")
S.check(#menu.item_group == math.min(cast_perpage, #menu.item_table), "and the page is full of them")
local same_height = true
for _idx, row in ipairs(menu.item_group) do
    if row.dimen.h ~= cast_h then same_height = false end
end
S.check(same_height, "every row of the page has the same height")

local first = menu.item_group[1]
S.check(words(first) == "Tamsin Vael|  ·  |Orchard warden|… has come inland to mind the sea-orchard.",
    "an entry's row: the name, its role beside it, its description after the name underneath (" .. words(first) .. ")")
local t = drawn(first)
S.check(t[1].bold == true and not t[3].bold and t[4].face.size < t[1].face.size,
    "the name in bold, the role in regular weight, the line below in a smaller size")
local all_drawn, shown = true, 0
for _idx, row in ipairs(menu.item_group) do
    if row.entry.list_row then
        shown = shown + 1
        local l = lines(row)
        if not (l.has_detail and l.title_ink > 20 and l.detail_ink > 20
                and l.title_top >= row.dimen.y and l.detail_bottom <= row.dimen.y + row.dimen.h) then
            all_drawn = false
            S.note("not drawn whole:", row.entry.text, "title ink", l.title_ink, "detail ink", tostring(l.detail_ink),
                "lines", l.title_top, tostring(l.detail_bottom), "row", row.dimen.y, row.dimen.y + row.dimen.h)
        end
    end
end
S.check(shown >= 10 and all_drawn, "both lines of every described row are painted inside the row's own rectangle ("
    .. shown .. " rows)")
-- (how many are carried depends on the scenarios run before this one in the
-- same home, so the header is found by its words)
local header = rowOf(menu, { "^From earlier books %(%d+%)$" })
S.check(header and not header.entry.list_row and words(header) == header.entry.text,
    "the header between this book's entries and the carried ones is KOReader's own row ("
    .. (header and words(header) or "no row") .. ")")
local carried = rowOf(menu, "Cass Merrow")
S.check(carried and words(carried) == "Cass Merrow|  ·  |Tide clerk|Book 1|… records the tides and keeps Tamsin honest.",
    "a carried entry's row names its book at the row's end (" .. (carried and words(carried) or "no row") .. ")")
local book_word = carried and drawn(carried)[4]
S.check(book_word and book_word.face.size < t[1].face.size
    and book_word.fgcolor:getColor8().a > t[1].fgcolor:getColor8().a, "in a small grey word")
S.check(rowOf(menu, "Tamsin Vael").entry.mandatory == nil, "a described row has no right column")

-- ── 2. The row's own tap opens the entry ────────────────────────────────────
first:onTapSelect(nil, { pos = Geom:new{ x = first.dimen.x + 20, y = first.dimen.y + 20 } })
S.settle()
local entry_page = S.top()
S.check(entry_page ~= menu and tostring(entry_page.title):find("Tamsin Vael", 1, true) ~= nil,
    "a tap on a described row opens that entry (" .. tostring(entry_page.title) .. ")")
UIManager:close(entry_page)
S.settle()
S.check(S.top() == menu, "and closing it shows the list again")

-- ── 3. The pages around it keep the list's own row count ────────────────────
XrayBrowser:showSearchResults("Tamsin")
S.settle()
UIManager:forceRePaint()
S.check(menu.perpage == plain_perpage and menu.item_dimen.h == plain_h,
    "the search's results, opened from the category page, are a page of plain rows (" .. menu.perpage .. " a page)")
local result = menu.item_group[1]
S.check(result and not result.entry.list_row and result._underline_container[1][1] ~= nil,
    "drawn by KOReader as before")
menu:onReturn()
S.settle()
UIManager:forceRePaint()
S.check(menu.perpage == cast_perpage and words(menu.item_group[1]):find("has come inland", 1, true) ~= nil,
    "back on the category page the described rows are there again (" .. menu.perpage .. " a page)")
menu:onReturn()
S.settle()
UIManager:forceRePaint()
S.check(#XrayBrowser.nav_stack == 0 and menu.perpage == plain_perpage and menu.item_dimen.h == plain_h,
    "and the first page has the list's own rows")

-- ── 4. The carried list ─────────────────────────────────────────────────────
S.tap({ "^Carried from earlier books" })
UIManager:forceRePaint()
S.check(menu.perpage == plain_perpage and not menu.item_group[1].entry.list_row,
    "the carried list's first page is plain rows")
S.tap("All")
UIManager:forceRePaint()
S.check(menu.perpage == cast_perpage, "its All page is described rows")
local elias = rowOf(menu, "Elias Penrose")
S.check(elias and words(elias) == "Elias Penrose|  ·  |Deckhand|Cast · Mock Series 2 - The Ferry|… poles the ferry through the shallows.",
    "each with its kind and the book it comes from at the row's end (" .. (elias and words(elias) or "no row") .. ")")
local l = elias and lines(elias)
S.check(l and l.has_detail and l.detail_ink > 20 and l.detail_bottom <= elias.dimen.y + elias.dimen.h,
    "and its line painted inside the row")
S.closeAll()

-- ── 5. The setting, as a reader changes it ──────────────────────────────────
S.menuPath({ "KOAssistant", "Reading & Library", "X-Ray", { "^Entry Lists: Name and Description" } })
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
    "a carried row keeps its role and its book there (" .. (carried and words(carried) or "no row") .. ")")
S.closeAll()
S.menuPath({ "KOAssistant", "Reading & Library", "X-Ray", { "^Entry Lists: Names Only" } })
S.menuTap("Name with a line of description")
S.closeMenu()
menu = openXray()
S.tap({ "^Cast" })
UIManager:forceRePaint()
S.check(menu.perpage == cast_perpage and menu.item_group[1].entry.list_row ~= nil
    and words(menu.item_group[1]):find("has come inland", 1, true) ~= nil,
    "changed back, the line under each name returns")
S.closeAll()

-- ── 6. A right-to-left interface ────────────────────────────────────────────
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
S.closeAll()
BD.setup("en")

S.finish()
