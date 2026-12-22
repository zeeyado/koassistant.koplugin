--[[
An X-Ray's pages in the chat windows' drawing (B718), on KOReader's own
widgets: an entry, where things stand, a step of an entry's history, a name
carried from an earlier book. The page's making and the window's seams on
stand-ins: tests/unit/test_xray_page.lua.

On the third book of the series, with an X-Ray written for this run (and put
back at the end):
  1. Cast, then a tap on an entry: the page has the whole screen, no frame and
     no corner of the list under it; its title says where the reader stands in
     the list, its heading is the entry's name.
  2. What the other books of the group say: one block for each book, the line
     a book handed on kept, never beside the start of its own entry.
  3. A finger that drags, or rests on the title bar, never moves the page or
     makes it see-through.
  4. An entry longer than the screen: a tap on the text's right half and the
     page key turn its pages, and at the end lead to the next entry; at the
     beginning, to the one before.
  5. The screen turned with the page open: the page again, over the whole
     screen, with the words the reader was at.
  6. The gear: X-Ray Settings… and Quick Settings above the double line, the
     look below it; nothing that means nothing on such a page.
  7. Font Size from that gear: larger letters on this page and on the next,
     in the Markdown view and in Plain Text; Plain Text shows an entry's words
     the same, with nothing of them read as Markdown.
  8. An entry in Arabic starts at the right edge.
  9. Where things stand: its labels as headings, its lines as lists.
 10. The history: a step's page, the way to the earlier one, the page key at
     the end of the text to the later one.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Device = require("device")
local Screen, UIManager = S.Screen, S.UIManager
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayBrowser = require("koassistant.xray.xray_browser")
local tr = require("koassistant.core.gettext")

-- ── What the page is about ──────────────────────────────────────────────────
local V1 = S.book("Mock Series 1")
local function paragraphs(name, n)
    local out = {}
    for i = 1, n do
        out[i] = string.format("Row %d of the orchard is where %s begins each morning, with the grafting knife, the "
            .. "ledger of the dead trees and a word for the salt that no one else may hear, item%d.", i, name, i)
    end
    return table.concat(out, "\\n\\n")
end
local PEOPLE = {
    '{"name": "Tamsin Vael", "role": "Orchard warden", "aliases": ["Tam", "the Warden"], "description": "Tamsin Vael has '
        .. 'come inland to mind the sea-orchard.\\n\\nShe counts the rows *twice* & writes <nothing> down.",'
        .. ' "connections": ["Gil Rook (ally)"], "background": [{"source": "Mock Series 1 - The Lantern", "text": '
        .. '"Kept the harbor lantern and read the tide ledgers.", "file": "' .. V1 .. '"}]}',
    '{"name": "Gil Rook", "role": "Grafter", "description": "' .. paragraphs("Gil Rook", 24) .. '"}',
    '{"name": "Sorrel Dane", "role": "Carter", "description": "Sorrel Dane drives the supply cart."}',
    '{"name": "سلمى", "role": "حارسة البستان", "description": "جاءت سلمى إلى الوادي بعد أحد عشر عاماً في الميناء."}',
}
local function xray(people, state)
    return '{"type": "fiction", "characters": [' .. table.concat(people, ", ") .. '], "locations": [], "themes": [],'
        .. ' "lexicon": [], "timeline": [], "current_state": ' .. state .. "}"
end
local STATE = '{"summary": "The orchard is failing.", "conflicts": ["Salt against the graft", "The count nobody'
    .. ' reports"], "questions": ["Who salted the lower rows?"]}'

-- a reader with page keys and a keyboard, as well as a touch screen
Device.hasKeys = function() return true end
Device.hasKeyboard = Device.hasKeys

S.shippedSettings()
local ui = S.open("Mock Series 3")
local file = ui.document.file
-- The run folder's books are shared with every scenario of a run: this book's
-- two files are put back at the end as they were (a write alone would not do:
-- the group's carried names are brought up to date after it)
local function kept(path)
    local f = io.open(path, "rb")
    local bytes = f and f:read("*a")
    if f then f:close() end
    return function()
        if not bytes then return os.remove(path) end
        local out = assert(io.open(path, "wb"))
        out:write(bytes)
        out:close()
    end
end
local before = ActionCache.getXrayCache(file)
local put_back = { kept(ActionCache.getPath(file)), kept(ActionCache.getXrayLadderPath(file)) }
local meta = {}
for k, v in pairs(before) do meta[k] = v end
meta.result = nil
ActionCache.setXrayCache(file, xray(PEOPLE, STATE), before.progress_decimal, meta)
-- an earlier version, in which the Warden was still what she had been
local OLDER = { '{"name": "Tamsin Vael", "role": "Lantern keeper", "description": "Tamsin Vael keeps the harbor lantern."}' }
ActionCache.saveXrayLadder(file, { { result = xray(OLDER, '"Nothing has begun."'), progress_decimal = 0.1,
    timestamp = 1700000000, used_book_text = true } })
S.settle()

-- ── Fingers, keys, and what the screen shows ────────────────────────────────
local function gesture(kind, x, y, more)
    local ges = { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = require("ui/time").now() }
    for k, v in pairs(more or {}) do ges[k] = v end
    UIManager:sendEvent(Event:new("Gesture", ges))
    S.settle(1)
    UIManager:forceRePaint()
end
local function key(name)
    UIManager:sendEvent(Event:new("KeyPress", require("device/key"):new(name, Device.input.modifiers or {})))
    S.settle(1)
    UIManager:forceRePaint()
end
-- the page on top (nil when something else is)
local function page()
    local top = S.top()
    return type(top) == "table" and top.full_page and top or nil
end
local function tapText(right)
    local d = page().scroll_text_w.dimen
    gesture("tap", d.x + math.floor(d.w * (right and 0.75 or 0.25)), d.y + math.floor(d.h / 2))
end
-- the words the Markdown view shows, each with its box
local function words(w)
    local box = w.scroll_text_w.htmlbox_widget
    local pg = box.document:openPage(box.page_number)
    local lines = pg:getPageText()
    pg:close()
    local out = {}
    for _i, line in ipairs(lines) do
        for _j, word in ipairs(line) do
            if type(word) == "table" and type(word.word) == "string" then out[#out + 1] = word end
        end
    end
    return out, box
end
local function wordBox(w, wanted)
    for _idx, word in ipairs((words(w))) do
        if word.word == wanted then return word end
    end
end
local function shown(w)
    local out = {}
    for _idx, word in ipairs((words(w))) do out[#out + 1] = word.word end
    return table.concat(out, " ")
end
local function pageNumber(w) return w.scroll_text_w.htmlbox_widget.page_number end
local function pageCount(w) return w.scroll_text_w.htmlbox_widget.page_count end
local function count(text, part)
    local n, from = 0, 1
    while true do
        local a, b = text:find(part, from, true)
        if not a then return n end
        n, from = n + 1, b + 1
    end
end
local function wholeScreen(w)
    local f = w.frame.dimen
    return f.x == 0 and f.y == 0 and f.w == Screen:getWidth() and f.h == Screen:getHeight()
end
local function openXray()
    S.closeAll()
    S.plugin:_showLiveXray(file)
    S.settle()
    UIManager:forceRePaint()
    return XrayBrowser.menu
end
local function openEntry(name)
    local menu = openXray()
    S.tap({ "^" .. tr("Cast") })
    S.tap({ "^" .. name })
    return page(), menu
end

-- ── 1. The page ─────────────────────────────────────────────────────────────
local w = openEntry("Tamsin Vael")
if not S.check(w ~= nil and w == XrayBrowser._detail_viewer, "a tap on an entry opens its page") then S.finish() end
S.check(wholeScreen(w) and w.frame.bordersize == 0 and w.frame.radius == 0 and w.covers_fullscreen == true,
    "it has the whole screen, with no frame and nothing of the list around it")
S.check(w.title_bar == nil and w._titlebar.title_widget.text == tr("Cast") .. " · 1 of 4",
    "its title says where the reader stands (" .. tostring(w._titlebar.title_widget.text) .. ")")
local head, role, body = wordBox(w, "Tamsin"), wordBox(w, "Orchard"), wordBox(w, "inland")
S.check(head and role and body and head.y0 < role.y0 and role.y0 < body.y0,
    "the name, what she is under it, then what the X-Ray says")
S.check(head and role and body and (head.y1 - head.y0) > (body.y1 - body.y0) and (role.y1 - role.y0) < (body.y1 - body.y0),
    "the name in larger letters than the text, the line under it in smaller ones")
local text = shown(w)
S.check(text:find("rows *twice* & writes <nothing> down.", 1, true) ~= nil,
    "the entry's words as they are written: no star read as emphasis, no sign as a tag")
S.check(text:find("Gil Rook", 1, true) == nil, "her connections are behind their button, not in the text")
S.shot("entry")

-- ── 2. The other books ──────────────────────────────────────────────────────
S.check(text:find("In other books of the group", 1, true) ~= nil and count(text, "Mock Series 1 - The Lantern") == 1,
    "the first book has one block (" .. count(text, "Mock Series 1 - The Lantern") .. ")")
S.check(text:find("Kept the harbor lantern and read the tide ledgers.", 1, true) ~= nil
    and text:find("She is stubborn", 1, true) == nil,
    "with the line it handed on, and not the start of its own entry beside it")
S.check(count(text, "Mock Series 2 - The Ferry") == 1 and text:find("crosses to the ferry route", 1, true) ~= nil,
    "the second, which handed none, says the start of its own")

-- ── 3. It stays where it is ─────────────────────────────────────────────────
do
    local bar = w._titlebar.dimen
    local x, y = math.floor(Screen:getWidth() / 2), bar.y + math.floor(bar.h / 2)
    gesture("touch", x, y)
    gesture("pan", x, y + 200, { relative = { x = 0, y = 200 }, direction = "south", distance = 200 })
    gesture("pan_release", x, y + 200, { relative = { x = 0, y = 200 } })
    S.check(page() == w and wholeScreen(w), "a finger that drags its title bar does not move it")
    gesture("hold", x, y)
    gesture("hold_release", x, y)
    S.check(page() == w and wholeScreen(w) and w.movable.alpha == nil, "one that rests there does not make it see-through")
end

-- ── 4. The text's ends ──────────────────────────────────────────────────────
key("RPgFwd")
w = page()
S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and pageNumber(w) == 1,
    "a page key with nothing left to scroll leads to the next entry (" .. tostring(w and w.text:match("^[^\n]*")) .. ")")
local pages = pageCount(w)
S.check(pages >= 3, "his is longer than the screen (" .. pages .. " pages)")
tapText(true)
S.check(page() == w and pageNumber(w) == 2, "a tap on the right half turns his page")
key("RPgFwd")
S.check(page() == w and pageNumber(w) == 3, "so does the page key")
key("RPgBack")
tapText(false)
S.check(page() == w and pageNumber(w) == 1, "and back, by key and by a tap on the left half")
w:scrollToEdge(true)
S.check(pageNumber(w) == pages, "at the end of his text")
tapText(true)
S.check(page() ~= nil and page() ~= w and page().text:find("^Sorrel Dane") ~= nil, "a tap leads to the next entry")
key("RPgBack")
w = page()
S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil, "at the beginning of hers the page key leads back to him")

-- ── 5. The screen turned ────────────────────────────────────────────────────
do
    tapText(true)
    -- (a paragraph's own word that is on screen now)
    local mark = shown(w):match("(item%d+)%.")
    local was_w, was_h = Screen:getWidth(), Screen:getHeight()
    UIManager:sendEvent(Event:new("SetRotationMode", 1))
    S.settle()
    UIManager:forceRePaint()
    local turned = page()
    S.check(Screen:getWidth() == was_h and turned ~= nil and turned ~= w and wholeScreen(turned),
        "the screen turned: the page again, over the whole screen (" .. Screen:getWidth() .. "x" .. Screen:getHeight() .. ")")
    S.check(turned ~= nil and turned == XrayBrowser._detail_viewer, "and the browser knows it as the open page")
    -- the words the page began with are on screen
    S.check(turned ~= nil and mark ~= nil and shown(turned):find(mark .. ".", 1, true) ~= nil,
        "with the words the reader was at (" .. tostring(mark) .. ")")
    S.shot("turned")
    UIManager:sendEvent(Event:new("SetRotationMode", 0))
    S.settle()
    UIManager:forceRePaint()
    w = page()
    S.check(Screen:getWidth() == was_w and w ~= nil and wholeScreen(w), "and upright again")
    S.tap({ "^▶" }, w)
    w = page()
    S.check(w ~= nil and w.text:find("^Sorrel Dane") ~= nil, "its buttons still lead on")
end

-- ── 6. The gear ─────────────────────────────────────────────────────────────
local function openGear()
    local icon = page()._titlebar.left_button.image.dimen
    gesture("tap", icon.x + math.floor(icon.w / 2), icon.y + math.floor(icon.h / 2))
    S.settle()
    UIManager:forceRePaint()
    return S.top()
end
do
    local gear = openGear()
    local rows = S.texts(gear)
    local said = table.concat(rows, " | ")
    S.check(rows[1] == tr("X-Ray Settings…") and said:find(tr("Quick Settings"), 1, true) ~= nil,
        "the gear begins with the settings (" .. said .. ")")
    S.check(said:find(tr("Font Size") .. ": 20", 1, true) ~= nil and said:find(tr("Alignment"), 1, true) ~= nil,
        "and holds how the page looks")
    S.check(said:find(tr("Window Size"), 1, true) == nil and said:find(tr("Show Debug"), 1, true) == nil,
        "no size of a window, no request to look at")
    S.shot("gear")
    UIManager:close(gear)
    S.settle(1)
    key("Menu")
    S.check(S.top() ~= page() and S.texts(S.top())[1] == tr("X-Ray Settings…"), "the Menu key opens it too")
    UIManager:close(S.top())
    S.settle(1)
end

-- ── 7. Font Size, Plain Text ────────────────────────────────────────────────
local function setFontSize(size)
    openGear()
    S.tap({ "^" .. tr("Font Size") })
    local spin = S.top()
    spin.value_widget.value = size
    spin.value_widget:update()
    S.tap(tr("Set"), spin)
    S.settle()
    UIManager:forceRePaint()
end
local function letters(name) local b = wordBox(page(), name) return b and b.y1 - b.y0 or 0 end
do
    local small = letters("drives")
    setFontSize(28)
    w = page()
    local large = letters("drives")
    S.check(w ~= nil and large > small * 1.25, string.format("Font Size: this page's letters grow (%.0f to %.0f)", small, large))
    S.tap({ "^◀" }, w)
    w = page()
    S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and pageCount(w) > pages,
        "and the next page opened has them (" .. pages .. " pages, now " .. pageCount(w) .. ")")
    S.shot("larger")
end
do
    -- the chat windows' own view, set where the reader sets it
    local features = S.plugin.settings:readSetting("features")
    features.render_markdown = false
    S.plugin.settings:saveSetting("features", features)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
    w = openEntry("Tamsin Vael")
    local plain = w.scroll_text_w.text_widget
    S.check(plain ~= nil and wholeScreen(w), "a reader whose chat windows show Plain Text has the page in Plain Text")
    local tall = plain and plain.line_height_px or 0
    S.check(plain ~= nil and plain.text:find("Tamsin Vael (Orchard warden)", 1, true) == 1
        and plain.text:find("rows *twice* & writes <nothing> down.", 1, true) ~= nil,
        "her name and what she is in one line, her words as they are written")
    S.shot("plain_larger")
    setFontSize(20)
    w = page()
    plain = w and w.scroll_text_w.text_widget
    S.check(plain ~= nil and plain.line_height_px < tall,
        "Font Size sets this view too (lines of " .. tostring(plain and plain.line_height_px) .. ", they were " .. tall .. ")")
    S.shot("plain")
    key("RPgFwd")
    w = page()
    S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and w.scroll_text_w.text_widget ~= nil,
        "the page key at the text's end leads on here as well")
    features = S.plugin.settings:readSetting("features")
    features.render_markdown = nil
    S.plugin.settings:saveSetting("features", features)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
end

-- ── 8. Right to left ────────────────────────────────────────────────────────
do
    w = openEntry("سلمى")
    local all, box = words(w)
    local first, last_edge = nil, 0
    for _idx, word in ipairs(all) do
        first = first or word
        if first and math.abs(word.y0 - first.y0) < 2 and word.x1 > last_edge then last_edge = word.x1 end
    end
    S.check(first ~= nil and last_edge > box.dimen.w * 0.95 and first.x0 > box.dimen.w * 0.6,
        string.format("an Arabic name stands at the right edge (%.0f of %d)", last_edge, box.dimen.w))
    S.shot("right_to_left")
end

-- ── 9. Where things stand ───────────────────────────────────────────────────
do
    openXray()
    S.tap({ "^" .. tr("Current State") })
    w = page()
    S.check(w ~= nil and wholeScreen(w) and w._titlebar.title_widget.text == tr("Current State"),
        "where things stand is such a page too (" .. tostring(w and w._titlebar.title_widget.text) .. ")")
    local said = w and shown(w) or ""
    local label, line = w and wordBox(w, "conflicts"), w and wordBox(w, "Salt")
    S.check(label and line and (label.y1 - label.y0) > (line.y1 - line.y0) and said:find("conflicts:", 1, true) == nil,
        "its labels are headings")
    S.check(line and wordBox(w, "The") and line.x0 > wordBox(w, "The").x0, "and its lines a list")
    S.shot("current_state")
end

-- ── 10. The history ─────────────────────────────────────────────────────────
do
    w = openEntry("Tamsin Vael")
    S.tap(tr("History"), w)
    w = page()
    local title = w and w._titlebar.title_widget.text or ""
    S.check(w ~= nil and wholeScreen(w) and title:find("Tamsin Vael", 1, true) ~= nil,
        "an entry's history is such a page (" .. title .. ")")
    S.check(w ~= nil and shown(w):find("Orchard warden", 1, true) ~= nil and shown(w):find("The Lantern", 1, true) == nil,
        "it opens on what the X-Ray says now, without the other books")
    S.shot("history")
    S.tap({ "^◀ " .. tr("Earlier (%1)"):gsub("%%1.*$", ""):gsub("%p", "%%%0") }, w)
    w = page()
    S.check(w ~= nil and shown(w):find("Lantern keeper", 1, true) ~= nil, "Earlier shows what she was")
    S.shot("history_earlier")
end

S.closeAll()
for _idx, back in ipairs(put_back) do back() end
S.settle()
S.check(ActionCache.getXrayCache(file).result == before.result, "the book's own X-Ray is back")
S.finish()
