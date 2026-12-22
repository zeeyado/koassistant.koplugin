--[[
The X-Ray browser's ways back and its waits, on KOReader's real list and
windows (B026, B907, B943).

A. A book whose Cast is longer than a page (its X-Ray written for this run and
   put back at the end), the last entry connected to ten others:
  1. On the list's second page the entry is opened and its Connections
     button tapped: a list over the entry's page, of the entries it leads
     to, each with what ties the two. The page and the Cast stay under it.
  2. A row opens its target in the page's place; that page's back button
     names the entry the reader came from and returns to it.
  3. Back from the entry: the Cast on the page the reader left (it was the
     Cast's first page once).

B. The third book of the series, an entry whose name stands once in the text
   (the book's stored name index is taken away first: nothing was searched):
  4. With no child process (this run refuses them until it allows them, as a
     device short of memory does): Chapter Appearances shows its waiting box,
     which goes, and says that it could not start; nothing is left on the
     entry's page. Until B907 the box stayed for good.
  5. With child processes: the chapters with their counts; the list of a
     chapter with one mention says "1 mention", and so does the whole book's.
  6. A mention tapped: the book's page with KOReader's search, and the way
     back to the X-Ray in the top corner where lines end, off the middle
     where a chapter's heading stands (a heading that runs to the edge still
     ends under it); a tap on it brings the X-Ray back.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Screen, UIManager = S.Screen, S.UIManager
local T = require("ffi/util").template
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayBrowser = require("koassistant.xray.xray_browser")
-- the labels in the language the run is in (an earlier scenario may have changed it)
local tr = require("koassistant.core.gettext")

local function title(w)
    w = w or S.top()
    return tostring(w and (w.title_bar and w.title_bar.title or w.title) or "")
end
local function openXray(file)
    S.plugin:_showLiveXray(file)
    S.settle()
    UIManager:forceRePaint()
    return XrayBrowser.menu
end
-- a finger on a button of the window on top, with nothing run after it
local function press(text)
    for _idx, b in ipairs(S.buttons(S.top())) do
        if b.text == text or (type(text) == "table" and b.text:find(text[1])) then
            b.button:onTapSelectButton()
            return true
        end
    end
    return false
end
-- the list's own arrow back (KOReader's, at the foot of the list)
local function listBack(menu)
    menu.page_return_arrow:onTapSelectButton()
    S.settle()
    UIManager:forceRePaint()
end
local function rowTexts(menu)
    local out = {}
    for _idx, it in ipairs(menu.item_table or {}) do out[#out + 1] = tostring(it.text) end
    return table.concat(out, " | ")
end

-- ── A. Back from an entry's connections ─────────────────────────────────────
local NAMES = { "Anselm Grey", "Ivo Marsh", "Bette Crane", "Odo Finch", "Lark Hobb", "Nim Tarrow", "Pell Ashby",
    "Sian Roe", "Tobin Vane", "Una Hale", "Corin Dask", "Maud Ferrow", "Hale Brandt", "Esme Tull", "Wren Sallow" }
local function castJson()
    local people = {}
    for i, name in ipairs(NAMES) do
        local connections = ""
        if name == "Wren Sallow" then
            local to = { '"Anselm Grey (her master at the glassworks)"' }
            for k = 2, 10 do to[#to + 1] = '"' .. NAMES[k] .. '"' end
            connections = ', "connections": [' .. table.concat(to, ", ") .. "]"
        end
        people[i] = string.format('{"name": "%s", "role": "Glassworker", "description": "%s works the winter glass."%s}',
            name, name, connections)
    end
    return '{"type": "fiction", "characters": [' .. table.concat(people, ", ")
        .. '], "locations": [], "themes": [], "lexicon": [], "timeline": [{"event": "The first pane sings in the cold"}],'
        .. ' "current_state": "Anselm listens to the glass."}'
end

local ui = S.open("Mock Shelf B")
local file = ui.document.file
-- The run folder's books are shared with every scenario of a run: this
-- book's X-Ray is put back at the end
local before = ActionCache.getXrayCache(file)
local meta = {}
for k, v in pairs(before) do meta[k] = v end
meta.result = nil
ActionCache.setXrayCache(file, castJson(), before.progress_decimal, meta)
S.settle()

local menu = openXray(file)
S.tap({ "^" .. tr("Cast") })
if S.check(menu.page_num >= 2 and #menu.item_table == #NAMES,
        "the Cast is longer than a page (" .. #menu.item_table .. " entries, " .. tostring(menu.page_num) .. " pages)") then
    menu:onNextPage()
    S.settle(1)
    UIManager:forceRePaint()
    S.check(menu.page == 2, "the reader turns to its second page")
    S.tap({ "^Wren Sallow" })
    S.check(S.top() == XrayBrowser._detail_viewer and S.pageName():find("Wren Sallow", 1, true) ~= nil,
        "an entry of that page opens (" .. S.pageName() .. ")")
    S.check(title() == tr("Cast") .. " · 15 of 15", "its title says where the reader stands in the list (" .. title() .. ")")
    S.shot("entry")
    -- 1. its connections: a list over the page
    local page = S.top()
    local page_buttons = {}
    for _idx, b in ipairs(S.buttons(page)) do page_buttons[#page_buttons + 1] = tostring(b.text) end
    S.note("the entry's buttons: " .. table.concat(page_buttons, " | "))
    S.tap({ "^" .. tr("Connections (%1)"):gsub("%%1.*$", ""):gsub("%p", "%%%0") })
    local popup = S.top()
    local list = type(popup) == "table" and popup[1] or nil
    local rows = type(list) == "table" and list.item_table or {}
    S.check(popup ~= page and popup ~= menu and #rows == 10 and tostring(rows[1] and rows[1].text):find("Anselm Grey", 1, true) ~= nil,
        "Connections lists the ten entries it leads to, over the page (" .. #rows .. ")")
    S.check(rows[1] and type(rows[1].list_row) == "table" and rows[1].list_row.detail == "her master at the glassworks",
        "each with what connects them")
    S.check(XrayBrowser._detail_viewer == page and #menu.item_table == #NAMES and menu.page == 2,
        "the entry's page and the Cast stay as they were under it")
    S.shot("connections")
    -- 2. a row opens its target; that page's back button returns to the entry
    S.tap({ "^Ivo Marsh" }, list)
    S.check(S.top() == XrayBrowser._detail_viewer and S.top() ~= page and S.pageName():find("Ivo Marsh", 1, true) ~= nil,
        "a row opens the entry it names (" .. S.pageName() .. ")")
    local back_says = ""
    for _idx, b in ipairs(S.buttons(S.top())) do
        if tostring(b.text):find("^←") then back_says = tostring(b.text) break end
    end
    S.check(back_says:find("Wren Sallow", 1, true) ~= nil, "its back button names the entry the reader came from (" .. back_says .. ")")
    S.shot("target")
    S.tap({ "^←" })
    -- 3. the entry again, the Cast under it on its second page
    S.check(S.top() == XrayBrowser._detail_viewer and S.pageName():find("Wren Sallow", 1, true) ~= nil,
        "that button shows the entry again (" .. S.pageName() .. ")")
    S.check(#menu.item_table == #NAMES and menu.page == 2,
        "and under it the Cast, on the page the reader left (page " .. tostring(menu.page) .. ")")
    S.shot("entry_again")
    if S.top() == XrayBrowser._detail_viewer then S.tap({ "^←" }) end
    S.check(S.top() == menu and menu.page == 2 and rowTexts(menu):find("Wren Sallow", 1, true) ~= nil,
        "the entry closed: the Cast's second page, not its first")
    S.shot("cast_page_two")
end
S.closeAll()
ActionCache.setXrayCache(file, before.result, before.progress_decimal, meta)
S.settle()
S.check(ActionCache.getXrayCache(file).result == before.result, "the book's own X-Ray is back")

-- ── B. The waits, the count of one, the way back from the book ──────────────
ui = S.open("Mock Series 3")
file = ui.document.file
-- This part is about a book whose names were never searched: an earlier
-- scenario of a whole run may have stored its name index, and then Chapter
-- Appearances has nothing to wait for. (Step 5 stores it again.)
do
    local XrayIndex = require("koassistant.xray.xray_index")
    XrayIndex.stop(true)
    local stored = XrayIndex.path(file)
    if stored then os.remove(stored) end
end
-- every window shown from here on, by its text
local show, shown = UIManager.show, {}
UIManager.show = function(self, widget, ...)
    if type(widget) == "table" and type(widget.text) == "string" and not widget.item_table then
        shown[#shown + 1] = widget.text
    end
    return show(self, widget, ...)
end
local function shownAt(text, from)
    for i = from or 1, #shown do
        if shown[i]:find(text, 1, true) then return i end
    end
end
local function onScreen(text)
    for _idx, entry in ipairs(UIManager._window_stack) do
        local w = entry.widget
        if type(w.text) == "string" and w.text:find(text, 1, true) then return entry end
    end
end
local WAIT = tr("Finding the X-Ray names in the book… (tap to cancel)"):match("^[^…]+")
local NOT_STARTED = tr("This could not be started just now. Try again in a moment.")

menu = openXray(file)
S.tap({ "^" .. tr("Cast") })
S.tap({ "^Gil Rook" })
local entry_page = S.top()
S.check(entry_page == XrayBrowser._detail_viewer, "an entry's page is open")

-- 4. no child process: the wait ends and says so
S.check(press(tr("Appearances")), "Appearances is tapped")
local told = false
for _round = 1, 6 do
    S.settle(1)
    if S.top() ~= entry_page and onScreen(NOT_STARTED) then
        told = true
        UIManager:forceRePaint()
        S.shot("could_not_start")
        break
    end
end
S.settle()
UIManager:forceRePaint()
local waited = shownAt(WAIT)
S.check(waited ~= nil, "the search shows its waiting box (" .. tostring(WAIT) .. ")")
S.check(told and waited ~= nil and shownAt(NOT_STARTED, waited) ~= nil,
    "with no child process to run it, the reader is told it could not start")
S.check(onScreen(WAIT) == nil and onScreen(NOT_STARTED) == nil and S.top() == entry_page,
    "and nothing is left on the entry's page: the waiting box is gone, the notice went by itself")

-- 5. with child processes: the chapters, and a count of one
S.allowForks()
S.check(press(tr("Appearances")), "Appearances again, child processes allowed")
local landed = S.waitFor(function() return S.top() == menu and rowTexts(menu):find("The Grafter", 1, true) ~= nil end, 40)
UIManager:forceRePaint()
if S.check(landed, "the chapters are listed with their counts") then
    S.note("rows:", rowTexts(menu))
    S.tap({ "The Grafter" })
    local one = T(tr("%1: %2 mention"), "The Grafter", 1)
    S.check(menu.item_table[1] and menu.item_table[1].text == one,
        "a chapter's list with one mention says so (" .. tostring(menu.item_table[1] and menu.item_table[1].text) .. ")")
    S.shot("one_mention")
    listBack(menu)
    S.tap({ "^" .. tr("All appearances (up to p. %1)"):gsub("%%1.*$", ""):gsub("%p", "%%%0") })
    local head = menu.item_table[1] and tostring(menu.item_table[1].text) or ""
    S.check(head:find(tr("Whole book (up to p. %1): %2 mention"):gsub("^.*%%2", ""), 1, true) ~= nil
        and head:find("1", 1, true) ~= nil and head:sub(-1) ~= "s",
        "and so does the whole book's (" .. head .. ")")

    -- 6. a mention tapped: the book, KOReader's search, the way back in the corner
    local page_before = ui.document:getCurrentPage()
    menu:onMenuSelect(menu.item_table[2])
    local back = S.waitFor(function() return onScreen(tr("← X-Ray")) ~= nil end, 10)
    UIManager:forceRePaint()
    if S.check(back, "a mention tapped: the book's page, with the way back to the X-Ray on it") then
        local entry = onScreen(tr("← X-Ray"))
        local w = entry.widget:getSize().w
        local margin = Screen:scaleBySize(12)
        S.check(entry.x + w == Screen:getWidth() - margin and entry.y == margin,
            string.format("in the top corner where lines end (from %d to %d of %d)", entry.x, entry.x + w, Screen:getWidth()))
        S.check(entry.x > Screen:getWidth() / 2, "off the middle of the page, where a chapter's heading stands")
        S.check(ui.document:getCurrentPage() == 2 and page_before ~= 2,
            "the book stands on the mention's page (" .. tostring(ui.document:getCurrentPage()) .. ", from " .. tostring(page_before) .. ")")
        S.shot("way_back")
        entry.widget:onTapSelectButton()
        -- (the X-Ray opens again, then its chapters, then the list the reader left)
        local again = S.waitFor(function()
            local m = XrayBrowser.menu
            return onScreen(tr("← X-Ray")) == nil and m ~= nil and S.top() == m
                and m.item_table[1] ~= nil and m.item_table[1].text == head
        end, 20)
        S.check(again, "a tap on it brings the X-Ray back on the list of mentions the reader left, and the button goes")
        S.check(ui.document:getCurrentPage() == page_before,
            "and the book is back on the page it stood on (" .. tostring(ui.document:getCurrentPage()) .. ")")
    end
end
S.closeAll()

UIManager.show = show
S.finish()
