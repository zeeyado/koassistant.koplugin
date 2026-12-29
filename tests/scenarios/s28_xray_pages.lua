--[[
An X-Ray's pages in the chat windows' drawing (B718), on KOReader's own
widgets: an entry, where things stand, a step of an entry's history, a name
carried from an earlier book. The page's making and the window's seams on
stand-ins: tests/unit/test_xray_page.lua.

On the third book of the series, with an X-Ray written for this run:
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
 11. The names of other entries in a page's text: over the dotted line of a
     name marked in the book, where the page first names each, an Arabic one
     too, a person by the first name alone, and in a list. A tap on one, or
     just beside it, opens its card over the page, in each of the reader's
     three styles (an Arabic name of two words too, on either of them); a tap
     further off is the page's. A tap outside the card leaves
     the page as it was; one on it opens the entry's page, and ← leads back to
     the words the reader was at, as the way back from Mentions does. None
     are links with KOReader's own setting for them off, or in Plain Text. The
     same for a book that is not open.
 12. The same on the other pages: a step of the history (← leads back to the
     entry whose history it was), a name carried from an earlier book (to this
     book's entries and to other carried names, each with the way back), an
     entry of an earlier book (its names lead to that book's entries, each on a
     page over the one before) and an upcoming one (whom this X-Ray knows
     alone).
 13. A card that is longer than its place (the reader's whole entry) over an
     entry's page: a swipe turns it and the screen shows the turned page, in
     both styles; in the X-Ray of the open book, of another one, and in
     KOReader's file browser.
 14. A part of events (B1158): a tap on its row opens a page to read. Every
     event whole under its chapter, what it means small and close under it,
     the next one after a gap; ⇲ to its last screen and ⇱ back; the names in
     every event links, each time; from a card on its second page to that
     entry's page, and ← back to the second page. "As a list": the chapter in
     bold, the event in two lines under it, names alone picked too; a row's
     page says who is in it, those names links, with no button for a history
     or for connections; ← leads to the list.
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
    -- (a name far into the text, section 11)
    out[16] = "Behind the wall stands Sorrel Dane’s cart, item16."
    return table.concat(out, "\\n\\n")
end
local PEOPLE = {
    '{"name": "Tamsin Vael", "role": "Orchard warden", "aliases": ["Tam", "the Warden"], "description": "Tamsin Vael has '
        .. 'come inland to mind the sea-orchard.\\n\\nShe counts the rows *twice* & writes <nothing> down.",'
        .. ' "connections": ["Gil Rook (ally)"], "background": [{"source": "Mock Series 1 - The Lantern", "text": '
        .. '"Kept the harbor lantern and read the tide ledgers.", "file": "' .. V1 .. '"}]}',
    '{"name": "Gil Rook", "role": "Grafter", "description": "' .. paragraphs("Gil Rook", 24) .. '"}',
    '{"name": "Sorrel Dane", "role": "Carter", "description": "Sorrel Dane drives the supply cart.\\n\\nTamsin Vael’s'
        .. ' first friend here, she brings سلمى her post, and Tamsin Vael pays. She keeps a graft for Gil too."}',
    '{"name": "سلمى", "role": "حارسة البستان", "description": "جاءت سلمى إلى الوادي بعد أحد عشر عاماً في الميناء."}',
}
local function xray(people, state)
    return '{"type": "fiction", "characters": [' .. table.concat(people, ", ") .. '], "locations": ['
        .. '{"name": "وادي الزيتون", "description": "الوادي الذي تسقيه الساقية القديمة."}], "themes": [],'
        .. ' "lexicon": [], "timeline": [], "current_state": ' .. state .. "}"
end
local STATE = '{"summary": "The orchard is failing.", "conflicts": ["Salt against the graft", "The count nobody'
    .. ' reports"], "questions": ["Who salted the lower rows, Gil Rook or the sea?", "Is there water in وادي الزيتون still?"]}'

-- a reader with page keys and a keyboard, as well as a touch screen
Device.hasKeys = function() return true end
Device.hasKeyboard = Device.hasKeys

local ui = S.open("Mock Series 3")
local file = ui.document.file
local before = ActionCache.getXrayCache(file)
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
    local first, now = w and shown(w):find("Lantern keeper", 1, true), w and shown(w):find("Orchard warden", 1, true)
    S.check(first and now and first < now and shown(w):find("The Lantern ", 1, true) == nil,
        "it opens on what each checkpoint added, from the first on, without the other books")
    local place, later = w and wordBox(w, "10%:"), w and wordBox(w, "40%:")
    S.check(place and later and place.x0 == later.x0 and place.y0 < later.y0 and place.x0 < wordBox(w, "Lantern").x0,
        "each beginning with its place in the book")
    S.shot("history_changed")
    S.tap(tr("Version by version"), w)
    w = page()
    S.check(w ~= nil and shown(w):find("Orchard warden", 1, true) ~= nil and shown(w):find("The Lantern ", 1, true) == nil,
        "Version by version: what the X-Ray says now")
    S.shot("history")
    S.tap({ "^◀ " .. tr("Earlier (%1)"):gsub("%%1.*$", ""):gsub("%p", "%%%0") }, w)
    w = page()
    S.check(w ~= nil and shown(w):find("Lantern keeper", 1, true) ~= nil, "Earlier shows what she was")
    S.shot("history_earlier")
end

-- ── 11. The names in its text ───────────────────────────────────────────────
-- the links the page on top shows, each with its place on the screen, in the
-- order the text names them, and what they say
local function links(win) return S.nameLinks(win.scroll_text_w.htmlbox_widget) end
local function linkWords(win)
    local out, last = {}, nil
    for _idx, l in ipairs(links(win)) do
        if l.number == last then out[#out] = out[#out] .. " " .. l.text else out[#out + 1] = l.text end
        last = l.number
    end
    return table.concat(out, " | ")
end
local function tapLink(win, n, dy)
    local l = links(win)[n]
    gesture("tap", math.floor(l.x + l.w / 2), math.floor(l.y + l.h / 2 + (dy or 0)))
    S.settle()
    UIManager:forceRePaint()
    return l
end
-- whether a name stands over a dotted line of its own width, and says so
local function dotted(l)
    local dots, at, darkest = S.dottedLine(l)
    local pitch = Screen:scaleBySize(3) + Screen:scaleBySize(2)
    return darkest < 16 and dots >= 0.6 * l.w / pitch and dots <= l.w / pitch + 1,
        string.format("%s in the text's own black over %d dots (of %.0f, at %.2f of its height, darkest %d)",
            l.text, dots, l.w / pitch, at, darkest)
end
-- a text without its spaces, to compare what is shown with what was written
local function tight(text) return (text:gsub("%s+", "")) end
local function setCard(values)
    local features = S.plugin.settings:readSetting("features")
    features.xray_card_style, features.xray_card_landing = values.style, values.landing
    features.render_markdown = values.markdown
    S.plugin.settings:saveSetting("features", features)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
end
-- the footnote panel, or the popup, when one is on top
local function card()
    local top = S.top()
    return type(top) == "table" and not top.full_page and (top.htmlwidget and top.html or top.frame and top.on_expand and top) or nil
end
do
    w = openEntry("Sorrel Dane")
    local said = linkWords(w)
    S.note("the names that are links: " .. said .. "; boxes: " .. #links(w))
    S.check(said == "Tamsin Vael | سلمى | Gil",
        "the page's text names three others: each a link once, the Arabic one and a first name alone too (" .. said .. ")")
    S.check(tight(shown(w)):find(tight("Tamsin Vael’s first friend here, she brings سلمى her post, and Tamsin Vael pays. She keeps a graft for Gil too."), 1, true) ~= nil,
        "and the text reads as it did (" .. shown(w):sub(-90) .. ")")
    UIManager:forceRePaint()
    for _idx, l in ipairs(links(w)) do S.check(dotted(l)) end
    S.shot("names")
    -- on the name, then just under it, then well under it
    tapLink(w, 1)
    local panel = S.top()
    S.check(card() ~= nil and panel ~= w and UIManager:isWidgetShown(w), "a tap on a name opens its card over the page")
    S.check(tostring(panel.html):find("Tamsin Vael", 1, true) ~= nil and tostring(panel.html):find("sea-orchard", 1, true) ~= nil,
        "the card of the entry it names")
    S.shot("card_panel")
    gesture("tap", math.floor(Screen:getWidth() / 2), math.floor(Screen:getHeight() * 0.2))
    S.settle()
    S.check(page() == w and wholeScreen(w), "a tap outside the card: the page as it was")
    local l = links(w)[1]
    local reach = Screen:scaleByDPI(10)
    tapLink(w, 1, l.h / 2 + reach - 2)
    S.check(card() ~= nil, string.format("a tap %d pixels under the name is the name's (its box is %d high)", reach - 2, l.h))
    UIManager:close(S.top())
    S.settle(1)
    tapLink(w, 1, l.h / 2 + reach + 3)
    S.check(card() == nil and page() ~= nil, "one further off is the page's")
    w = openEntry("Sorrel Dane")
    -- a tap on the card
    tapLink(w, 1)
    panel = S.top()
    local d = panel.container.dimen
    gesture("tap", d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2))
    S.settle()
    UIManager:forceRePaint()
    local target = page()
    S.check(target ~= nil and target.text:find("^Tamsin Vael") ~= nil and not UIManager:isWidgetShown(w),
        "a tap on the card opens the entry's page (" .. tostring(target and target.text:match("^[^\n]*")) .. ")")
    S.check(target ~= nil and target == XrayBrowser._detail_viewer and target._titlebar.title_widget.text == tr("Cast"),
        "a page like any other")
    S.tap({ "^← Sorrel" }, target)
    S.check(page() ~= nil and page().text:find("^Sorrel Dane") ~= nil, "and ← leads back to where the name stands")
end
do
    -- the popup beside the name, and an entry far into a long page
    setCard({ style = "popup" })
    w = openEntry("Gil Rook")
    local turned = 0
    while w and #links(w) == 0 and turned < 12 do
        key("RPgFwd")
        w, turned = page(), turned + 1
    end
    S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and pageNumber(w) > 1 and linkWords(w) == "Sorrel Dane",
        "a name on page " .. tostring(w and pageNumber(w)) .. " of a long entry (" .. tostring(w and linkWords(w)) .. ")")
    local number = pageNumber(w)
    local l = tapLink(w, 1)
    local popup = S.top()
    S.check(popup ~= w and popup.on_expand ~= nil, "the reader's popup style: the card is the popup")
    local f = popup.frame and popup.frame.dimen
    S.check(f ~= nil and (f.y >= l.y + l.h - 2 or f.y + f.h <= l.y + 2) and math.min(math.abs(f.y - (l.y + l.h)), math.abs(l.y - (f.y + f.h))) < Screen:scaleByDPI(40),
        string.format("beside the name, not over it (name %d to %d, card %d to %d)", l.y, l.y + l.h, f and f.y or -1, f and f.y + f.h or -1))
    S.shot("card_popup")
    gesture("tap", f.x + math.floor(f.w / 2), f.y + math.floor(f.h / 2))
    S.settle()
    UIManager:forceRePaint()
    S.check(page() ~= nil and page().text:find("^Sorrel Dane") ~= nil, "a tap in it opens the entry's page")
    S.tap({ "^← Gil" }, page())
    UIManager:forceRePaint()
    w = page()
    S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and pageNumber(w) == number,
        "and ← leads back to page " .. number .. " (" .. tostring(w and pageNumber(w)) .. ")")
    -- the same from the list of his chapters (the book's names may have to be
    -- searched first, in a child process)
    S.allowForks()
    S.tap({ "^" .. tr("Mentions") }, w)
    local listed = S.waitFor(function() return S.top() == XrayBrowser.menu end, 40)
    S.check(listed, "Mentions: the list of his chapters (" .. tostring(XrayBrowser.current_title) .. ")")
    XrayBrowser:navigateBack()
    S.settle()
    UIManager:forceRePaint()
    w = page()
    S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and pageNumber(w) == number,
        "back from there: page " .. number .. " (" .. tostring(w and pageNumber(w)) .. ")")
    -- names open the full entry
    setCard({ landing = false })
    tapLink(w, 1)
    S.check(page() ~= nil and page().text:find("^Sorrel Dane") ~= nil, "a reader whose names open the full entry has it at once")
    setCard({})
end
do
    -- a list's line, on the page of where things stand
    openXray()
    S.tap({ "^" .. tr("Current State") })
    w = page()
    -- (the words of an Arabic name as the screen has them, from the left)
    S.check(w ~= nil and linkWords(w):find("^Gil Rook | ") ~= nil and linkWords(w):find("وادي", 1, true) ~= nil
        and linkWords(w):find("الزيتون", 1, true) ~= nil and #links(w) == 2,
        "a name in a list's line too, and an Arabic one of two words is one name (" .. tostring(w and linkWords(w)) .. ")")
    for _idx, l in ipairs(links(w)) do S.check(dotted(l)) end
    S.shot("names_current_state")
    tapLink(w, 1)
    S.check(card() ~= nil and tostring(S.top().html):find("Gil Rook", 1, true) ~= nil, "with its card")
    UIManager:close(S.top())
    S.settle(1)
    -- (the engine's own place for a link of words from right to left is the
    -- gap between them)
    for _idx, word in ipairs({ "وادي", "الزيتون" }) do
        local at, box = wordBox(w, word), w.scroll_text_w.htmlbox_widget
        gesture("tap", box.dimen.x + math.floor((at.x0 + at.x1) / 2), box.dimen.y + math.floor((at.y0 + at.y1) / 2))
        S.settle()
        S.check(card() ~= nil and tostring(S.top().html):find("تسقيه", 1, true) ~= nil, "the Arabic one's too, on its word " .. word)
        if card() then
            UIManager:close(S.top())
            S.settle(1)
        end
    end
end
do
    -- KOReader's own setting for the links of a text, off
    G_reader_settings:makeFalse("tap_to_follow_links")
    w = openEntry("Sorrel Dane")
    S.check(w ~= nil and #links(w) == 0, "with KOReader's Tap to follow links off nothing is underlined")
    G_reader_settings:delSetting("tap_to_follow_links")
    -- and in the Plain Text view
    setCard({ markdown = false })
    w = openEntry("Sorrel Dane")
    S.check(w ~= nil and w.scroll_text_w.text_widget ~= nil and w.text:find("koaentry", 1, true) == nil
        and w.text:find("Tamsin Vael’s first friend here, she brings سلمى her post", 1, true) ~= nil,
        "in Plain Text the words stand as they are")
    tapText(false)
    S.settle()
    S.check(card() == nil and page() ~= nil, "and a tap on them is the page's")
    setCard({})
end

-- ── 12. The other pages ─────────────────────────────────────────────────────
do
    local ORRIN = S.book("Mock Series 2")
    local with_carried = xray(PEOPLE, STATE):gsub("}$", ', "__dormant": [{"name": "Osric Fenn", "category": "characters",'
        .. ' "description": "Osric Fenn ferried Sorrel Dane across.", "source": "Mock Series 2 - The Ferry", "file": "'
        .. ORRIN .. '"}]}')
    ActionCache.setXrayCache(file, with_carried, before.progress_decimal, meta)
    local older = { '{"name": "Tamsin Vael", "role": "Lantern keeper", "description": "Tamsin Vael keeps the lantern'
        .. ' Sorrel Dane sold her."}' }
    local later = { '{"name": "Hester Lune", "role": "Salt walker", "description": "Hester Lune walks the salt line.'
        .. '\\n\\nShe has met Gil Rook and Ketil Roe there."}', '{"name": "Ketil Roe", "description": "Counts boats."}' }
    local ahead_at = math.min(0.95, before.progress_decimal + 0.3)
    ActionCache.saveXrayLadder(file, {
        { result = xray(older, '"Nothing has begun."'), progress_decimal = 0.1, timestamp = 1700000000, used_book_text = true },
        { result = xray(later, '"Much has."'), progress_decimal = ahead_at, timestamp = 1700000100, used_book_text = true },
    })
    S.settle()
    -- a finger in the middle of the card, or on its name line where the text
    -- under it may hold a name
    local function tapCard()
        local d = S.top().container.dimen
        gesture("tap", d.x + math.floor(d.w * 0.9), d.y + math.floor(d.h - Screen:scaleBySize(12)))
        S.settle()
        UIManager:forceRePaint()
    end

    -- a step of the history
    w = openEntry("Tamsin Vael")
    S.tap(tr("History"), w)
    S.check(linkWords(page()):find("Sorrel Dane", 1, true) ~= nil,
        "what changed names another entry (" .. linkWords(page()) .. ")")
    S.tap(tr("Version by version"), page())
    S.tap({ "^◀" }, page())
    w = page()
    S.check(w ~= nil and shown(w):find("Lantern keeper", 1, true) ~= nil and linkWords(w) == "Sorrel Dane",
        "a step of the history names another entry (" .. tostring(w and linkWords(w)) .. ")")
    S.check(dotted(links(w)[1]))
    S.shot("names_history")
    tapLink(w, 1)
    S.check(card() ~= nil and page() == nil, "its card opens over the step")
    tapCard()
    w = page()
    S.check(w ~= nil and w.text:find("^Sorrel Dane") ~= nil, "a tap on the card: that entry's page")
    S.tap({ "^← Tamsin" }, w)
    S.check(page() ~= nil and page().text:find("^Tamsin Vael") ~= nil and page()._titlebar.title_widget.text:find("^" .. tr("Cast")) ~= nil,
        "and ← leads back to the entry whose history it was")

    -- a name carried from an earlier book
    S.closeAll()
    S.plugin:openXrayCard("Osric Fenn")
    S.settle()
    UIManager:forceRePaint()
    S.check(card() ~= nil, "a carried name's card")
    tapCard()
    w = page()
    S.check(w ~= nil and w.text:find("^Osric Fenn") ~= nil and linkWords(w) == "Sorrel Dane",
        "its page names an entry of this book, and not itself (" .. tostring(w and linkWords(w)) .. ")")
    S.check(dotted(links(w)[1]))
    S.shot("names_carried")
    tapLink(w, 1)
    tapCard()
    S.check(page() ~= nil and page().text:find("^Sorrel Dane") ~= nil, "which a tap on the card opens")
    S.tap({ "^← Osric" }, page())
    S.check(page() ~= nil and page().text:find("^Osric Fenn") ~= nil, "and ← leads back to it")

    -- one whose text names another carried one, by the first name alone
    S.closeAll()
    S.plugin:openXrayCard("Elias Penrose")
    S.settle()
    UIManager:forceRePaint()
    S.shot("card_names_carried")
    tapCard()
    w = page()
    S.check(w ~= nil and w.text:find("^Elias Penrose") ~= nil and linkWords(w) == "Orrin's",
        "a carried name's page names another carried one (" .. tostring(w and linkWords(w)) .. ")")
    tapLink(w, 1)
    S.check(card() ~= nil and tostring(S.top().html):find(">Orrin Blackwood<", 1, true) ~= nil
        and tostring(S.top().html):find("Mock Series 2", 1, true) ~= nil, "his card says which book he is from")
    tapCard()
    w = page()
    S.check(w ~= nil and w.text:find("^Orrin Blackwood") ~= nil, "a tap on it: his page")
    S.shot("names_carried_from_carried")
    S.tap({ "^← Elias" }, w)
    S.check(page() ~= nil and page().text:find("^Elias Penrose") ~= nil, "and ← leads back to the first")

    -- the entry another book of the group has
    w = openEntry("Tamsin Vael")
    S.tap(tr("More…"), w)
    S.tap("→ " .. tr("Group"))
    S.tap({ "^1%. Mock Series 1" })
    S.settle()
    UIManager:forceRePaint()
    w = page()
    S.check(w ~= nil and w.text:find("^Tamsin Vael") ~= nil and shown(w):find("Lantern keeper", 1, true) ~= nil,
        "an earlier book's entry has a page (" .. tostring(w and w.text:match("^[^\n]*")) .. ")")
    S.check(linkWords(w) == "Cass Merrow", "whom it names is an entry of that book (" .. linkWords(w) .. ")")
    S.check(dotted(links(w)[1]))
    S.shot("names_earlier_book")
    local first = w
    tapLink(w, 1)
    S.check(card() ~= nil and tostring(S.top().html):find(">Cass Merrow<", 1, true) ~= nil
        and tostring(S.top().html):find("From Mock Series 1", 1, true) ~= nil, "her card is that book's")
    tapCard()
    w = page()
    S.check(w ~= nil and w ~= first and w.text:find("^Cass Merrow") ~= nil and UIManager:isWidgetShown(first),
        "her page opens over the first")
    S.tap(tr("Close"), w)
    S.check(page() == first, "Close shows the first again")

    -- an upcoming one
    S.closeAll()
    S.plugin:openXrayCard("Hester Lune")
    S.settle()
    UIManager:forceRePaint()
    S.check(card() ~= nil and #S.nameLinks(S.top().htmlwidget.htmlbox_widget) == 0, "an upcoming name's card leads nowhere")
    for _i = 1, 2 do
        if card() then tapCard() end
    end
    S.tap(tr("Reveal"))
    UIManager:forceRePaint()
    w = page()
    S.check(w ~= nil and w.text:find("^Hester Lune") ~= nil and linkWords(w) == "Gil Rook",
        "her full entry names who this X-Ray knows, and nobody else (" .. tostring(w and linkWords(w)) .. ")")
    S.check(dotted(links(w)[1]))
    S.shot("names_upcoming")
    first = w
    tapLink(w, 1)
    tapCard()
    w = page()
    S.check(w ~= nil and w.text:find("^Gil Rook") ~= nil and w == XrayBrowser._detail_viewer, "his page is this book's own")
    w:onClose()
    S.settle(1)
    S.check(page() == first, "and closing it leads back to hers")
end
do
    -- the X-Ray of a book that is not the open one
    S.closeAll()
    S.open("Mock Series 1")
    for _idx, style in ipairs({ "footnote", "popup" }) do
        setCard({ style = style })
        w = openEntry("Sorrel Dane")
        S.check(w ~= nil and #links(w) > 0, "a closed book's X-Ray has them too")
        tapLink(w, 1)
        S.check(card() ~= nil, "and their card (" .. style .. ")")
        S.shot("card_closed_book_" .. style)
        UIManager:close(S.top())
        S.settle(1)
    end
    setCard({})
end

-- ── 13. A long card over a page, turned ─────────────────────────────────────
do
    -- what the screen shows in a place, as one number
    local function drawn(r)
        UIManager:forceRePaint()
        local sum = 0
        for y = r.y + 6, r.y + r.h - 6, 2 do
            for x = r.x + 6, r.x + r.w - 6, 2 do
                sum = (sum * 31 + Screen.bb:getPixel(x, y):getColor8().a) % 1000003
            end
        end
        return sum
    end
    local function turns(where)
        for _idx, style in ipairs({ "footnote", "popup" }) do
            setCard({ style = style })
            local features = S.plugin.settings:readSetting("features")
            features.xray_card_length = "full"
            S.plugin.settings:saveSetting("features", features)
            w = openEntry("Sorrel Dane")
            local n = 0
            for i, l in ipairs(links(w)) do if l.text == "Gil" then n = i end end
            tapLink(w, n)
            local top = S.top()
            local scroll = top.htmlwidget or top.scroll_w
            local box = scroll and scroll.htmlbox_widget
            S.check(box ~= nil and box.page_count > 1, string.format("%s, %s: Gil's whole entry is a card of %s pages",
                where, style, tostring(box and box.page_count)))
            if box then
                local r = box.dimen
                local first = drawn(r)
                local function swipe(direction)
                    gesture("swipe", r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2),
                        { direction = direction, distance = math.floor(r.h / 2) })
                end
                swipe("north")
                local second = drawn(r)
                S.check(box.page_number == 2 and second ~= first, "a swipe up shows its second page on the screen")
                if where == "The open book's" then S.shot("long_card_" .. style) end
                swipe("south")
                S.check(box.page_number == 1 and drawn(r) == first, "and one down the first again")
            end
            UIManager:close(S.top())
            S.settle(1)
        end
        local features = S.plugin.settings:readSetting("features")
        features.xray_card_length = nil
        S.plugin.settings:saveSetting("features", features)
        setCard({})
    end
    turns("Another book's")
    S.closeAll()
    S.open("Mock Series 3")
    turns("The open book's")
    S.closeAll()
    S.fileManager()
    turns("In the file browser")
end

-- ── 14. A part of events ────────────────────────────────────────────────────
do
    S.closeAll()
    S.open("Mock Series 3")
    local arc = {}
    for i = 1, 14 do
        local n = math.ceil(i / 3)
        arc[i] = string.format('{"event": "Event%d: Gil Rook finds the salt a row further up, and this time Tamsin Vael walks'
            .. ' the whole wall with him before she says a word to anybody.", "chapter": "%d. The %s", "significance":'
            .. ' "Meaning%d: the lower rows are lost.", "characters": ["Gil Rook", "Old Marl", "Tamsin Vael"]}',
            i, n, ({ "Gate", "Wall", "Cart", "Ice", "Thaw" })[n], i)
    end
    ActionCache.setXrayCache(file, (xray(PEOPLE, STATE):gsub('"timeline": %[%]', function()
        return '"timeline": [' .. table.concat(arc, ", ") .. "]"
    end)), before.progress_decimal, meta)
    S.settle()

    -- the page
    openXray()
    S.tap({ "^" .. tr("Story Arc") })
    w = page()
    S.check(w ~= nil and wholeScreen(w) and w == XrayBrowser._detail_viewer
        and w._titlebar.title_widget.text == tr("Story Arc") .. " (14)",
        "a tap on the part opens a page (" .. tostring(w and w._titlebar.title_widget.text) .. ")")
    S.check(table.concat(S.texts(w), " | "):find("← " .. tr("X-Ray") .. " | ⇱ | ⇲ | " .. tr("As a list") .. " | "
        .. tr("Chat about this"), 1, true) ~= nil, "with five buttons (" .. table.concat(S.texts(w), " | ") .. ")")
    S.check(pageCount(w) > 1, "longer than the screen (" .. pageCount(w) .. " pages)")
    local first_screen = shown(w)
    S.tap("⇲", w)
    UIManager:forceRePaint()
    S.check(page() == w and pageNumber(w) == pageCount(w) and shown(w):find("Event14:", 1, true) ~= nil,
        "⇲ leads to its last screen, where the latest event is")
    S.shot("events_page_end")
    S.tap("⇱", w)
    UIManager:forceRePaint()
    S.check(page() == w and pageNumber(w) == 1 and shown(w) == first_screen, "⇱ back to its first")
    -- how far a word stands under the last line of what is written before it
    local function gapOver(name)
        local prev
        for _idx, word in ipairs((words(w))) do
            if word.word == name then return prev and word.y0 - prev.y1 end
            prev = word
        end
    end
    local chapter, event, meaning = wordBox(w, "Gate"), wordBox(w, "Event1:"), wordBox(w, "Meaning1:")
    S.check(chapter and event and meaning and chapter.y0 < event.y0 and event.y0 < meaning.y0
        and (chapter.y1 - chapter.y0) > (event.y1 - event.y0) and (meaning.y1 - meaning.y0) < (event.y1 - event.y0),
        "the chapter in larger letters, the event, then what it means in smaller ones")
    local under, after = gapOver("Meaning1:"), gapOver("Event2:")
    S.check(under and after and after > under + 4,
        string.format("what it means close under it, the next event after a gap (%.1f and %.1f)", under or -1, after or -1))
    S.check(count(shown(w), "1. The Gate") == 1 and shown(w):find("he says a word to anybody.", 1, true) ~= nil,
        "one heading for the events of a chapter, and every event whole")
    S.check(linkWords(w):find("^Gil Rook | Tamsin Vael | Gil Rook | Tamsin Vael | Gil Rook") ~= nil,
        "the names are links in every event (" .. linkWords(w) .. ")")
    S.check(dotted(links(w)[1]))
    S.shot("events_page")

    -- its second page: a card, that entry's page, and back
    key("RPgFwd")
    S.check(page() == w and pageNumber(w) == 2, "the page key turns it")
    local was = shown(w)
    S.shot("events_page_2")
    tapLink(w, 1)
    S.check(card() ~= nil and UIManager:isWidgetShown(w), "a tap on a name there opens its card over the page")
    local d = S.top().container.dimen
    gesture("tap", d.x + math.floor(d.w * 0.9), d.y + math.floor(d.h - Screen:scaleBySize(12)))
    S.settle()
    UIManager:forceRePaint()
    S.check(page() ~= nil and page()._titlebar.title_widget.text == tr("Cast"), "a tap on the card: the entry's page")
    S.tap({ "^← Story" }, page())
    UIManager:forceRePaint()
    w = page()
    S.check(w ~= nil and pageNumber(w) == 2 and shown(w) == was, "and ← leads back to the second page, to the letter")
    for _i = 1, pageCount(w) do key("RPgFwd") end
    S.check(page() == w and pageNumber(w) == pageCount(w), "at its end a page key leads nowhere else")

    -- the list, for a reader who picked names alone
    local function setLists(value)
        local features = S.plugin.settings:readSetting("features")
        features.xray_entry_lists = value
        S.plugin.settings:saveSetting("features", features)
        S.plugin.settings:flush()
        S.plugin:updateConfigFromSettings()
    end
    setLists("names")
    openXray()
    S.tap({ "^" .. tr("Story Arc") })
    S.tap(tr("As a list"), page())
    UIManager:forceRePaint()
    local menu = XrayBrowser.menu
    S.check(S.top() == menu and page() == nil and menu.item_table[1].text == "1. The Gate",
        "As a list: the chapters in bold (" .. tostring(menu.item_table[1].text) .. ")")
    -- what a row draws, and that it is all inside the row
    local drawn, inside = {}, true
    local row = menu.item_group[1]
    local function walk(part, depth)
        if type(part) ~= "table" or depth > 14 then return end
        if type(part.text) == "string" and part.face then drawn[#drawn + 1] = part return end
        for i = 1, #part do walk(part[i], depth + 1) end
    end
    walk(row._underline_container, 0)
    inside = row._underline_container[1][1]:getSize().h <= row.dimen.h
    S.check(#drawn >= 2 and drawn[1].text == "1. The Gate" and drawn[1].bold and drawn[2].text:find("^Event1: Gil Rook finds") ~= nil and inside,
        "the event under its chapter, names alone picked or not (" .. #drawn .. " texts, the second: "
        .. tostring(drawn[2] and drawn[2].text) .. ")")
    S.shot("events_list")
    local rows_here = menu.perpage
    S.check(rows_here >= 6 and menu.page_num == math.ceil(14 / rows_here), rows_here .. " of them on a page")

    -- one event's page, from the list's second page
    menu:onNextPage()
    UIManager:forceRePaint()
    local at = menu.page
    local first = menu.item_group[1].dimen
    gesture("tap", first.x + math.floor(first.w / 2), first.y + math.floor(first.h / 2))
    S.settle()
    UIManager:forceRePaint()
    w = page()
    S.check(w ~= nil and w._titlebar.title_widget.text == tr("Story Arc") .. " · " .. (rows_here + 1) .. " of 14",
        "a row opens its event (" .. tostring(w and w._titlebar.title_widget.text) .. ")")
    S.check(shown(w):find("In this event: Gil Rook, Old Marl, Tamsin Vael", 1, true) ~= nil
        and linkWords(w) == "Gil Rook | Tamsin Vael", "who is in it, those the X-Ray knows as links (" .. linkWords(w) .. ")")
    for _idx, l in ipairs(links(w)) do S.check(dotted(l)) end
    local buttons = table.concat(S.texts(w), " | ")
    S.check(buttons:find(tr("Chat about this"), 1, true) ~= nil and buttons:find(tr("Connections"), 1, true) == nil
        and buttons:find(tr("History"), 1, true) == nil and buttons:find(tr("Mentions"), 1, true) == nil,
        "nothing for a history, for connections or for mentions (" .. buttons .. ")")
    S.shot("event")
    tapLink(w, 1)
    S.check(card() ~= nil and tostring(S.top().html):find(">Gil Rook<", 1, true) ~= nil, "with their cards")
    UIManager:close(S.top())
    S.settle(1)
    S.tap({ "^← Story" }, w)
    S.check(page() == nil and S.top() == menu and menu.page == at, "← leads to the list, on the page it was left at")
    XrayBrowser:navigateBack()
    S.settle()
    UIManager:forceRePaint()
    S.tap({ "^" .. tr("Cast") })
    S.check(menu.item_table[1].list_row == nil and menu.item_table[1].text == "Tamsin Vael",
        "and the Cast is names alone, as picked")
    setLists(nil)

    -- in Plain Text
    setCard({ markdown = false })
    openXray()
    S.tap({ "^" .. tr("Story Arc") })
    w = page()
    S.check(w ~= nil and w.scroll_text_w.text_widget ~= nil
        and w.text:find("1. The Gate\n\nEvent1: Gil Rook finds", 1, true) == 1
        and w.text:find("to anybody.\nMeaning1: the lower rows are lost.\n\nEvent2:", 1, true) ~= nil,
        "in Plain Text the same words, what an event means right under it")
    S.shot("events_plain")
    setCard({})
end

S.closeAll()
S.finish()
