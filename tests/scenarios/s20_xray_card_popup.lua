--[[
B905, the X-Ray card's popup style on a real page: a name tapped in the book
is answered by a card drawn and selected as an answer's popup is (a chat
window built for it and never shown draws the text and takes what is held).

  1. A tap on an underlined name, as a finger's (KOReader's own touch zones):
     the card is the popup on top, beside the name, in the Markdown view: the
     name in bold, the role beside it, where else the entry is in small grey
     letters, the entry's first sentence. No keep mark, and no window of the
     plugin's but the popup is on screen.
  2. A word held in the card is marked, then looked up as a lookup from a
     window of this book; the card stays and its mark comes off.
  3. A passage held and dragged gets the selection menu, told that the text is
     an X-Ray entry and handed the whole entry (the card shows one sentence);
     the card stays under the menu.
  4. A tap inside opens the entry's page; a tap outside closes the card.
  5. The card set to show the whole entry: each part of it a paragraph.
  6. The reader's view set to Plain Text: the plain-text widget, the name in
     bold with no marks around it; a word held there is looked up too.
  7. Words that Markdown reads as marks (an underscore inside a term, a line
     that opens with a number or a hash, angle brackets) are shown as written.
  8. A right-to-left entry is laid out from the right, in its script's face.
  9. An upcoming entry: the name alone under its warning, then one sentence,
     then its caller's question before the full entry.
 10. The card's other style, the panel at the foot of the screen (KOReader's
     footnote popup): its lines begin on their own script's side and are not
     stretched to both edges, with KOReader's own "Justify text in popups" on;
     each choice of the Alignment setting is followed (B1017).
 11. The book's own upcoming name, from the checkpoint ahead of the reader,
     tapped on the page.
 12. Who somebody is, when it takes a line of its own (B1046): in small letters
     under the name, before the description, in both styles.
 13. The names on a card lead on (B1047), in both styles, in an X-Ray written
     for this: who the entry's role and text name and who it is connected with
     stand over the dotted line of a name marked in the book, an Arabic one
     too. A tap on one shows that entry's card in this one's place, where it
     stood; ← over its name leads back; a tap beside the names opens the entry
     of the card that is on the screen. With KOReader's setting for links off
     the same words lead nowhere, and in the popup's Plain Text view they are
     words.
 14. Larger type, in both styles: a card that would run past its room keeps
     the names of its connections alone, and then none of them; one whose own
     text is longer scrolls with all of it. The way back is in sight on each.
 15. The menu behind the sign in the popup's corner (B1106): how much the card
     shows, changed there, shows the card again under the menu, also one a name
     led to, which keeps its way back. A name that reaches under the sign is
     followed from its own words; the sign itself is the sign's.
 16. The way back is more than its words (B1143), in both styles: a finger
     anywhere on the card over the name in bold goes back (at the card's upper
     edge, left of the arrow, at the far end of the line, in the gap under it);
     on the name the full entry opens, as anywhere below.

Parts 7 to 10 and 12 hand the card an entry the fixture does not hold (the
same call a tapped name ends in).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ xray_card_style = "popup", xray_marking_density = "all" })
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen, UIManager = S.Screen, S.UIManager
local Viewer = require("koassistant.ui.chatgptviewer")
local XrayBrowser = require("koassistant.xray.xray_browser")
local XrayCard = require("koassistant.xray.xray_card")
-- the labels in the language the run is in
local tr = require("koassistant.core.gettext")

local ui = S.open("Mock Series 3")
local file = ui.document.file
local features = S.plugin.settings:readSetting("features")

-- the HTML the content widget is given
local Box = require("ui/widget/htmlboxwidget")
local setContent, last_html = Box.setContent, ""
Box.setContent = function(self, body, ...)
    last_html = body
    return setContent(self, body, ...)
end
-- what the selection menu is told
local buildMenu, menu_for = Viewer.buildTextSelectionPopup, nil
Viewer.buildTextSelectionPopup = function(text, opts)
    menu_for = { text = text, opts = opts }
    return buildMenu(text, opts)
end
-- the reader's dictionary: the word it is asked for, no lookup run
local dict = ui.dictionary
local own_lookup, looked = rawget(dict, "onLookupWord"), {}
dict.onLookupWord = function(_d, word) looked[#looked + 1] = word end

local function gesture(kind, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind,
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = require("ui/time").now() }))
    S.settle(1)
end
-- the popup on top, or nil
local function card()
    local top = S.top()
    return (type(top) == "table" and top.scroll_w and top.hasOverflow and top.frame) and top or nil
end
local function markOf(name)
    for _idx, m in ipairs(S.marks()) do
        if m.name == name then return m end
    end
end
-- a finger on the middle of an underlined name
local function tapMark(m)
    gesture("tap", m.x + math.floor(m.w / 2), m.y + math.floor(m.h / 2))
    S.settle()
    UIManager:forceRePaint()
    return card()
end
local function tapInside(p)
    local f = p.frame.dimen
    gesture("tap", f.x + math.floor(f.w / 2), f.y + math.floor(f.h / 2))
    S.settle()
    UIManager:forceRePaint()
end
-- the words of the page the Markdown view shows, each with its box
local function pageWords(p)
    local box = p.scroll_w.htmlbox_widget
    if not box then return {}, nil end
    local pg = box.document:openPage(box.page_number)
    local lines = pg:getPageText()
    pg:close()
    local out = {}
    for _i, line in ipairs(lines) do
        for _j, w in ipairs(line) do
            if type(w) == "table" and type(w.word) == "string" then out[#out + 1] = w end
        end
    end
    return out, box
end
local function shownText(p)
    local words = {}
    for _idx, w in ipairs((pageWords(p))) do words[#words + 1] = w.word end
    return table.concat(words, " ")
end
-- the middle of a word on the page shown, on screen
local function wordAt(p, word)
    local words, box = pageWords(p)
    for _idx, w in ipairs(words) do
        if w.word == word then
            return box.dimen.x + math.floor((w.x0 + w.x1) / 2), box.dimen.y + math.floor((w.y0 + w.y1) / 2)
        end
    end
end
-- how tall a word's letters are laid out, and the darkest dot the screen
-- shows inside its box (0 = black)
local function inkOf(p, word)
    local words, box = pageWords(p)
    for _idx, w in ipairs(words) do
        if w.word == word then
            local darkest = 255
            for x = math.floor(box.dimen.x + w.x0), math.ceil(box.dimen.x + w.x1) do
                for y = math.floor(box.dimen.y + w.y0), math.ceil(box.dimen.y + w.y1) do
                    local a = Screen.bb:getPixel(x, y):getColor8().a
                    if a < darkest then darkest = a end
                end
            end
            return w.y1 - w.y0, darkest
        end
    end
end
local function away()
    S.closeAll()
    UIManager:forceRePaint()
end

-- ── 1. A tap on an underlined name ──
S.chapter("The Orchard Post")
local mark = markOf("Tamsin Vael")
S.check(mark ~= nil, "the name is underlined on the page")
local active_before = rawget(_G, "ActiveChatViewer")
local windows_before = #UIManager._window_stack
local p = mark and tapMark(mark)
if S.check(p ~= nil, "a tap on the name opens the card as a popup") then
    S.check(p.scroll_w.htmlbox_widget ~= nil, "in the Markdown view, as an answer's popup is")
    S.check(last_html:find("<strong>Tamsin Vael</strong>", 1, true) ~= nil, "the name in bold")
    local shown = shownText(p)
    S.note("the card:", shown)
    S.check(shown:find("Tamsin Vael", 1, true) ~= nil and shown:find("(Orchard warden)", 1, true) ~= nil,
        "the name and the role beside it")
    -- (the page engine may break the hyphenated word over two lines)
    S.check(shown:find("has come inland to mind the sea", 1, true) ~= nil
        and shown:find("distrusts", 1, true) == nil, "the entry's first sentence, and no more")
    S.check(shown:find(tr("Tap for the entry's page"), 1, true) == nil, "no line about the tap: the popup's own way to more is the tap")
    -- where else the entry is: small and grey, as the footnote panel's card has it
    local also = shown:find("Mock Series", 1, true) ~= nil
    if S.check(also, "the other books that hold the entry are named") then
        local small_h, small_dark = inkOf(p, "Series")
        local body_h, body_dark = inkOf(p, "inland")
        S.check(small_h and body_h and small_h < body_h * 0.9,
            string.format("in smaller letters (%.1f beside %.1f)", small_h or 0, body_h or 0))
        S.check(small_dark and body_dark and small_dark > body_dark + 40,
            string.format("and grey (its darkest dot %d, the text's %d)", small_dark or -1, body_dark or -1))
    end
    S.check(p.keep == nil and p.keep_mark ~= nil and p.keep_mark[1].text == require("koassistant.ui.minimal_popup").SIGNS.more,
        "no keep mark, a card is no answer to keep: its corner has the menu's sign")
    local f = p.frame.dimen
    S.check(f.y >= mark.y + mark.h or f.y + f.h <= mark.y,
        "the card stands beside the name, not over it (name at " .. mark.y .. ", card from " .. f.y .. " to " .. (f.y + f.h) .. ")")
    S.check(#UIManager._window_stack == windows_before + 1 and rawget(_G, "ActiveChatViewer") == active_before,
        "the window that draws it is not on screen, and is not made the chat on screen")
    S.shot("card_first_sentence")

    -- ── 2. A word held in the card ──
    local box = p.scroll_w.htmlbox_widget
    local x, y = wordAt(p, "inland")
    if S.check(x ~= nil, "a word of the entry is on the card's page") then
        gesture("hold", x, y)
        S.check(box.highlight_text == "inland", "the held word is marked (" .. tostring(box.highlight_text) .. ")")
        gesture("hold_release", x, y)
        S.check(looked[1] == "inland" and #looked == 1, "and looked up (" .. tostring(looked[1]) .. ")")
        S.check(dict._koassistant_non_reader_lookup == true and dict._koassistant_lookup_book == file,
            "as a lookup from a window about this book")
        S.check(card() == p, "the card stays")
        S.check(box.highlight_rects == nil, "its mark is taken off")
        dict._koassistant_non_reader_lookup, dict._koassistant_lookup_book = nil, nil

        -- ── 3. A passage held and dragged ──
        local x2, y2 = wordAt(p, "mind")
        gesture("hold", x, y)
        gesture("hold_pan", x2, y2)
        gesture("hold_release", x2, y2)
        local menu = S.top()
        local rows = table.concat(S.texts(menu), " | ")
        S.check(menu ~= p and rows:find(tr("Copy"), 1, true) ~= nil, "a passage gets the selection menu (" .. rows .. ")")
        S.check(rows:find(tr("Add to reply"), 1, true) == nil, "without Add to reply: no reply box is on screen")
        S.check(#looked == 1, "and is not looked up")
        local told = menu_for and menu_for.opts.window
        S.check(x2 ~= nil and menu_for ~= nil and menu_for.text == "inland to mind",
            "the menu is about the words between the hold and the lift (" .. tostring(menu_for and menu_for.text) .. ")")
        S.check(type(told) == "table" and told.kind == "xray" and type(told.entry) == "table"
            and told.entry.name == "Tamsin Vael", "it is told the words are an X-Ray entry's, and whose")
        S.check(type(told) == "table" and type(told.text) == "string"
            and told.text:find("She distrusts the quiet.", 1, true) ~= nil,
            "and handed the whole entry, of which the card shows one sentence")
        S.check(menu_for ~= nil and menu_for.opts.document_path == file
            and type(menu_for.opts.selection_boxes) == "table" and #menu_for.opts.selection_boxes > 0,
            "with this book as the window's and where the selection stands")
        S.shot("card_selection_menu")
        if menu ~= p then
            UIManager:close(menu)
            S.settle(1)
        end
        S.check(card() == p, "the card is still there under the menu")
    end

    -- ── 4. A tap inside, a tap outside ──
    tapInside(p)
    S.check(S.top() == XrayBrowser._detail_viewer and S.pageName():find("Tamsin Vael", 1, true) ~= nil,
        "a tap inside opens the entry's page (" .. S.pageName() .. ")")
    S.shot("entry_page")
end
away()
mark = markOf("Tamsin Vael")
p = mark and tapMark(mark)
if S.check(p ~= nil, "the card again") then
    gesture("tap", 5, 5)
    S.check(card() == nil and S.top() == ui, "a tap outside closes it, and nothing opens")
end
away()

-- ── 5. The whole entry in the card ──
features.xray_card_length = "full"
mark = markOf("Tamsin Vael")
p = mark and tapMark(mark)
if S.check(p ~= nil, "the card set to the whole entry opens") then
    local shown = shownText(p)
    S.check(shown:find("She distrusts the quiet.", 1, true) ~= nil, "the whole description")
    S.check(shown:find("Kept the harbor lantern", 1, true) ~= nil, "and what an earlier book adds")
    local _html, paragraphs = last_html:gsub("<p[ >]", "")
    S.check(paragraphs >= 4, "each part a paragraph of its own (" .. paragraphs .. ")")
    S.check(last_html:find("<br", 1, true) == nil, "no line break inside a paragraph")
    S.shot("card_whole_entry")
end
away()
features.xray_card_length = nil

-- ── 6. The reader's view is Plain Text ──
local view_before = features.render_markdown
features.render_markdown = false
mark = markOf("Tamsin Vael")
p = mark and tapMark(mark)
if S.check(p ~= nil, "Plain Text view: the card opens") then
    local tw = p.scroll_w.text_widget
    if S.check(tw ~= nil and p.scroll_w.htmlbox_widget == nil, "it is the plain-text widget") then
        local text = tostring(tw.text)
        -- (KOReader's text box keeps which letters are bold beside the text)
        local bold = type(tw._ptf_char_is_bold) == "table" and tw._ptf_char_is_bold or {}
        S.check(text:find("^Tamsin Vael") ~= nil and text:find("**", 1, true) == nil
            and bold[1] == true and bold[#"Tamsin Vael"] == true and not bold[#"Tamsin Vael" + 3],
            "the name in bold and nothing after it, no marks around it")
        S.check(text:find("has come inland to mind the sea-orchard.", 1, true) ~= nil, "the entry's first sentence")
        S.shot("card_plain_text")
        looked = {}
        local x = tw.dimen.x + Screen:scaleBySize(Viewer.markdown_font_size)
        local y = tw.dimen.y + math.floor(p.scroll_w:getLineHeight() / 2)
        gesture("hold", x, y)
        gesture("hold_release", x, y)
        S.check(looked[1] == "Tamsin", "a word held there is looked up (" .. tostring(looked[1]) .. ")")
        S.check(card() == p, "and the card stays")
        dict._koassistant_non_reader_lookup, dict._koassistant_lookup_book = nil, nil
    end
end
away()
features.render_markdown = view_before

-- The card for an entry the fixture does not hold: the call a tapped name ends in
local function show(hit, more)
    local opts = { style = "popup", ui = ui, features = features, plugin = S.plugin, document_path = file }
    for k, v in pairs(more or {}) do opts[k] = v end
    XrayCard.show(hit, opts)
    S.settle()
    UIManager:forceRePaint()
    return card()
end

-- ── 7. Words Markdown reads as marks ──
p = show({
    source = "live", name = "max_tokens", query = "max_tokens",
    category_key = "lexicon", category_label = "Lexicon",
    item = { term = "max_tokens", definition = "The cap max_tokens and its twin min_tokens bound a reply.\n"
        .. "1. This line opens with a number and is no list.\n"
        .. "# Nor is this a heading, <b>nor this bold</b> & so on, 3 * 4 and 5*2." },
}, { card_length = "full" })
if S.check(p ~= nil, "an entry whose words hold Markdown's marks opens") then
    local shown = shownText(p)
    S.note("the card:", shown)
    S.check(shown:find("max_tokens and its twin min_tokens", 1, true) ~= nil, "underscores inside terms stay underscores")
    S.check(shown:find("1. This line opens with a number", 1, true) ~= nil, "a line that opens with a number is that line")
    S.check(shown:find("# Nor is this a heading, <b>nor this bold</b> & so on, 3 * 4 and 5*2.", 1, true) ~= nil,
        "a hash, angle brackets, an ampersand and asterisks are shown as written")
    local stray
    for _idx, tag in ipairs({ "<em>", "<ol", "<li", "<h1", "<b>" }) do
        if last_html:find(tag, 1, true) then stray = tag end
    end
    S.check(stray == nil, "nothing of it became a list, a heading or a slanted run (" .. tostring(stray) .. ")")
    S.shot("card_marks_as_written")
end
away()

-- ── 8. A right-to-left entry ──
p = show({
    source = "live", name = "سلمى", query = "سلمى",
    category_key = "characters", category_label = "Cast",
    item = { name = "سلمى", role = "حارسة", description = "سلمى تحرس البستان عند البحر منذ سنين. لا تثق بالهدوء." },
}, { card_length = "full" })
if S.check(p ~= nil, "a right-to-left entry opens") then
    S.check(last_html:find('<p dir="rtl"', 1, true) ~= nil, "its paragraphs are laid out from the right")
    S.check(last_html:find('class="koa-arab"', 1, true) ~= nil, "its letters in their script's face")
    -- the description's lines end at the text area's right edge
    local words, box = pageWords(p)
    local right = 0
    for _idx, w in ipairs(words) do
        if w.x1 > right then right = w.x1 end
    end
    S.check(#words > 0 and right > box.dimen.w - Screen:scaleBySize(Viewer.markdown_font_size),
        string.format("the text reaches the right edge (%.0f of %d)", right, box.dimen.w))
    S.shot("card_right_to_left")
end
away()

-- ── 9. An upcoming entry, staged ──
local asked = 0
local ahead = {
    source = "ahead", name = "Hester Lune", query = "Hester Lune", ahead_progress = 0.7,
    category_key = "characters", category_label = "Cast",
    item = { name = "Hester Lune", role = "Surveyor",
        description = "Hester Lune walks the salt line with brass instruments and writes to someone nightly." },
}
p = show(ahead, { on_full = function() asked = asked + 1 end })
if S.check(p ~= nil, "an upcoming entry's card opens") then
    local shown = shownText(p)
    S.note("the card:", shown)
    S.check(shown:find("^\u{26A0} Hester Lune") ~= nil and last_html:find("<strong>Hester Lune</strong>", 1, true) ~= nil,
        "the name in bold behind its warning sign")
    S.check(shown:find("70%", 1, true) ~= nil, "the line that says it comes from the next checkpoint")
    S.check(shown:find("Surveyor", 1, true) == nil and shown:find("brass", 1, true) == nil,
        "neither the role nor a word of the entry yet")
    S.check(shown:find(tr("Tap to show a one-line description"), 1, true) ~= nil, "and what a tap does")
    S.shot("card_upcoming_name")
    tapInside(p)
    local second = card()
    if S.check(second ~= nil and second ~= p and asked == 0, "a tap inside shows the card again, one step on") then
        shown = shownText(second)
        S.check(shown:find("(Surveyor)", 1, true) ~= nil and shown:find("brass instruments", 1, true) ~= nil,
            "now with the role and the entry's first sentence")
        S.check(shown:find(tr("Tap to show a one-line description"), 1, true) == nil, "and no hint left")
        S.shot("card_upcoming_sentence")
        tapInside(second)
        S.check(card() == nil and asked == 1, "the next tap goes to its caller, which asks before the full entry")
    end
end
away()
-- (from a version that reaches far past the reader: no step between, also with
-- the first sentence right away)
local far = {}
for k, v in pairs(ahead) do far[k] = v end
far.ahead_progress, far.far, asked = 1, true, 0
p = show(far, { ahead_card = "entry", on_full = function() asked = asked + 1 end })
if S.check(p ~= nil, "the card of a name from far ahead opens") then
    local shown = shownText(p)
    S.note("the card:", shown)
    S.check(shown:find("Hester Lune", 1, true) ~= nil and shown:find("100%", 1, true) ~= nil
        and shown:find("Surveyor", 1, true) == nil and shown:find("brass", 1, true) == nil,
        "the name and how far ahead it is from, and nothing of the entry")
    S.check(shown:find(tr("Tap for the entry's page"), 1, true) ~= nil, "with what a tap does")
    S.shot("card_upcoming_far")
    tapInside(p)
    S.check(card() == nil and asked == 1, "the first tap goes to its caller, which asks before the full entry")
end
away()

-- ── 10. The panel at the foot of the screen ──
-- Where each line of the panel's page starts and ends, top to bottom
local function panelLines(hit, align)
    local with = {}
    for k, v in pairs(features) do with[k] = v end
    with.text_align = align
    XrayCard.show(hit, { style = "footnote", ui = ui, features = with, plugin = S.plugin,
        document_path = file, card_length = "full" })
    S.settle()
    UIManager:forceRePaint()
    local top = S.top()
    local box = type(top) == "table" and top.htmlwidget and top.htmlwidget.htmlbox_widget
    if not box then return {} end
    local pg = box.document:openPage(box.page_number)
    local text = pg:getPageText()
    pg:close()
    local lines = {}
    for _i, line in ipairs(text) do
        local at
        for _j, w in ipairs(line) do
            if type(w) == "table" and type(w.word) == "string" then
                at = at or { x0 = w.x0, x1 = w.x1, words = {} }
                at.x0, at.x1 = math.min(at.x0, w.x0), math.max(at.x1, w.x1)
                at.words[#at.words + 1] = w.word
            end
        end
        if at then lines[#lines + 1] = at end
    end
    return lines
end
-- how far apart the lines from `first` to `last` begin (x0) or end (x1)
local function apart(lines, first, last, side)
    local low, high
    for i = first, last do
        local x = lines[i][side]
        low, high = math.min(low or x, x), math.max(high or x, x)
    end
    return high - low
end
S.check(G_reader_settings:nilOrTrue("footnote_popup_justify"), "KOReader's own switch for justified footnotes is on")
local pump = {
    source = "live", name = "Quill Pump", query = "Quill Pump",
    category_key = "locations", category_label = "World",
    item = { name = "Quill Pump", description = "The old pump behind the orchard wall draws sea water in dry years and "
        .. "nobody who tends the trees will say who first let it run at night while the harbor slept through another "
        .. "winter without lamps." },
}
local lines = panelLines(pump)
if S.check(#lines >= 6, "the card as a panel shows the name, the entry and the line about the tap (" .. #lines .. " lines)") then
    local last = #lines - 2     -- (the entry's last line and the hint are short)
    S.check(apart(lines, 2, last, "x0") < 3 and apart(lines, 2, last, "x1") > 6,
        string.format("its lines begin together and end where their words end (%.0f, %.0f apart)",
            apart(lines, 2, last, "x0"), apart(lines, 2, last, "x1")))
    S.shot("panel_left_to_right")
end
away()
lines = panelLines(pump, "justify")
S.check(#lines >= 6 and apart(lines, 2, #lines - 2, "x0") < 3 and apart(lines, 2, #lines - 2, "x1") < 3,
    "Alignment set to Justify: they fill the line")
away()
lines = panelLines(pump, "right")
S.check(#lines >= 6 and apart(lines, 1, #lines, "x1") < 3 and apart(lines, 1, #lines, "x0") > 6,
    "Alignment set to Right: every line ends at the right edge")
away()
local salma = {
    source = "live", name = "سلمى", query = "سلمى",
    category_key = "characters", category_label = "Cast",
    item = { name = "سلمى", role = "حارسة", description = "سلمى تحرس البستان عند البحر منذ سنين ولا تثق بالهدوء "
        .. "وتكتب كل ليلة ما تراه من الضوء على الماء ثم تخفي الدفتر تحت حجر قديم قرب الباب الذي لا يفتحه أحد "
        .. "منذ أن رحل أبوها في الشتاء الأخير ولم يرجع مع القوارب التي عادت قبل الفجر محملة بالملح والخشب." },
}
lines = panelLines(salma)
if S.check(#lines >= 6, "a right-to-left entry in the panel (" .. #lines .. " lines)") then
    local last = #lines - 2
    S.check(apart(lines, 1, last, "x1") < 6 and apart(lines, 2, last, "x0") > 6,
        string.format("its name and its lines begin at the right (%.0f apart) and end where their words end (%.0f)",
            apart(lines, 1, last, "x1"), apart(lines, 2, last, "x0")))
    S.check(lines[1].x0 > lines[#lines].x1, "the English line about the tap stays at the left")
    S.shot("panel_right_to_left")
end
away()
lines = panelLines(salma, "left")
S.check(#lines >= 6 and apart(lines, 1, #lines, "x0") < 6, "Alignment set to Left: at the left, a right-to-left entry too")
away()

lines = panelLines(far)
local panel_says = {}
for i, line in ipairs(lines) do panel_says[i] = table.concat(line.words, " ") end
panel_says = table.concat(panel_says, " | ")
S.check(panel_says:find("Hester Lune", 1, true) ~= nil and panel_says:find("100%", 1, true) ~= nil
    and panel_says:find("Surveyor", 1, true) == nil and panel_says:find("brass", 1, true) == nil
    and panel_says:find(tr("Tap for the entry's page"), 1, true) ~= nil,
    "a name from far ahead in the panel: the same (" .. panel_says .. ")")
S.shot("panel_upcoming_far")
away()

-- 11. The book's own upcoming name
S.chapter("Old Ledgers")
local hester = markOf("Hester Lune")
-- (asked as a tapped name asks)
local hit = XrayCard.resolve(file, "Hester Lune", { include_ahead = S.plugin:_xrayAheadEnabled(file),
    position = S.plugin:_xrayReaderPosition(file) })
if S.check(hester ~= nil and hit ~= nil and hit.source == "ahead",
        "a name the checkpoint ahead holds is marked on the page") then
    p = tapMark(hester)
    if S.check(p ~= nil, "the book's own upcoming name, tapped, opens its card") then
        S.check(shownText(p):find("Surveyor", 1, true) == nil, "staged: the name alone")
        tapInside(p)
        tapInside(card() or p)
        local confirm = S.top()
        S.check(confirm ~= nil and confirm ~= ui and card() == nil
            and table.concat(S.texts(confirm), " | "):find(tr("Reveal"), 1, true) ~= nil,
            "and after the sentence the question before the full entry")
    end
    away()
end

-- 12. Who somebody is, when it takes a line of its own
local fenn = {
    source = "live", name = "Osric Fenn", query = "Fenn",
    category_key = "key_figures", category_label = "Key Figures",
    item = { name = "Osric Fenn", role = "Son of Edric Fenn, elder brother of the ferryman and ancestor of the marsh families",
        description = "The harbor rolls of the second winter name him twice. He sold the mill." },
}
p = show(fenn)
if S.check(p ~= nil, "the card of somebody with a long role opens") then
    local shown = shownText(p)
    S.note("the card:", shown)
    local name_at = shown:find("Osric Fenn", 1, true)
    local role_at = shown:find("Son of Edric Fenn, elder brother of the ferryman and ancestor of the marsh families", 1, true)
    local text_at = shown:find("The harbor rolls of the second winter name him twice.", 1, true)
    S.check(name_at == 1 and role_at ~= nil and text_at ~= nil and role_at < text_at,
        "the name, then who he is in full, then the entry's first sentence")
    local small_h = inkOf(p, "elder")
    local body_h = inkOf(p, "harbor")
    S.check(small_h and body_h and small_h < body_h * 0.9,
        string.format("in smaller letters than the text (%.1f beside %.1f)", small_h or 0, body_h or 0))
    S.shot("card_long_role")
end
away()
XrayCard.show(fenn, { style = "footnote", ui = ui, features = features, plugin = S.plugin, document_path = file })
S.settle()
UIManager:forceRePaint()
lines = {}
do
    local top = S.top()
    local box = type(top) == "table" and top.htmlwidget and top.htmlwidget.htmlbox_widget
    if S.check(box ~= nil, "the same card as a panel") then
        local pg = box.document:openPage(box.page_number)
        for _i, line in ipairs(pg:getPageText()) do
            for _j, w in ipairs(line) do
                if type(w) == "table" and type(w.word) == "string" then lines[#lines + 1] = w.word end
            end
        end
        pg:close()
        local shown = table.concat(lines, " ")
        S.check(shown:find("Son of Edric Fenn, elder brother of the ferryman and ancestor of the marsh families The harbor rolls", 1, true) ~= nil,
            "says who he is before the text (" .. shown .. ")")
        S.shot("panel_long_role")
    end
end
away()

-- 13. The names on a card lead on
do
    local ActionCache = require("koassistant.artifacts.action_cache")
    local before = ActionCache.getXrayCache(file)
    local meta = {}
    for k, v in pairs(before) do meta[k] = v end
    meta.result = nil
    ActionCache.setXrayCache(file, '{"type": "fiction", "characters": ['
        .. '{"name": "Osric Fenn", "role": "Son of Edric Fenn", "description": "Osric Fenn keeps the lower gate with Mira Dunmere and '
        .. 'a dog that belongs to nobody. He sold the mill.", "connections": ["Edric Fenn (father)", "Hollis (rival)", '
        .. '"سلمى بنت طارق (friend)"]},'
        .. '{"name": "Edric Fenn", "role": "Toll keeper", "description": "Dead since the flood, he kept the toll box."},'
        .. '{"name": "Mira Dunmere", "role": "Ferryman", "description": "Rows by night.", "connections": ["Osric Fenn (owes him a crossing)"]},'
        .. '{"name": "Hollis", "role": "Miller", "description": "Grinds for the town."},'
        .. '{"name": "سلمى بنت طارق", "role": "حارسة البستان", "description": "جاءت سلمى إلى الوادي مع هوليس في الشتاء الأخير."}],'
        .. ' "locations": [], "themes": [], "lexicon": [], "timeline": []}', before.progress_decimal, meta)
    local pitch = Screen:scaleBySize(3) + Screen:scaleBySize(2)
    -- the HTML widget of the card on top, whichever its style
    local function cardBox()
        local top = S.top()
        if type(top) ~= "table" then return nil end
        return top.scroll_w and top.hasOverflow and top.scroll_w.htmlbox_widget
            or top.container and top.htmlwidget and top.htmlwidget.htmlbox_widget or nil
    end
    -- (a name that goes on in the next line has two places)
    local function names()
        local box, out, numbers = cardBox(), {}, {}
        for _idx, l in ipairs(box and S.nameLinks(box) or {}) do
            if l.number == numbers[#numbers] then
                out[#out] = out[#out] .. " " .. l.text
            else
                out[#out + 1], numbers[#numbers + 1] = l.text, l.number
            end
        end
        return table.concat(out, " | "), #out
    end
    local function said()
        local box, out = cardBox(), {}
        if not box then return "" end
        local pg = box.document:openPage(box.page_number)
        for _i, line in ipairs(pg:getPageText()) do
            for _j, w in ipairs(line) do
                if type(w) == "table" and type(w.word) == "string" then out[#out + 1] = w.word end
            end
        end
        pg:close()
        return table.concat(out, " ")
    end
    -- a finger on the card's link that says `words` (the `nth` of them)
    local function follow(words, nth)
        for _idx, l in ipairs(S.nameLinks(cardBox())) do
            if l.text == words then
                nth = (nth or 1) - 1
                if nth == 0 then
                    gesture("tap", math.floor(l.x + l.w / 2), math.floor(l.y + l.h / 2))
                    S.settle()
                    UIManager:forceRePaint()
                    return true
                end
            end
        end
        return false
    end
    local function set(values)
        for k, v in pairs(values) do features[k] = v end
        S.plugin.settings:saveSetting("features", features)
        S.plugin.settings:flush()
        S.plugin:updateConfigFromSettings()
        features = S.plugin.settings:readSetting("features")
    end
    -- beside the name it is about, as a tapped name's card is asked for
    local name_box = { x = 120, y = 180, w = 100, h = 26 }
    for _idx, style in ipairs({ "popup", "footnote" }) do
        set({ xray_card_style = style, render_markdown = true })
        S.plugin:openXrayCard("Osric Fenn", { sboxes = { name_box }, document_path = file })
        S.settle()
        UIManager:forceRePaint()
        local first = S.top()
        local listed, n = names()
        S.check(listed:find("^Edric Fenn | Mira Dunmere | Edric Fenn | Hollis | ") ~= nil
            and listed:find(" | Mira Dunmere$") ~= nil and n == 6,
            style .. ": the names in his role and text, then who he is connected with (" .. listed .. ")")
        S.check(said():find("Connections: Edric Fenn (father), Hollis (rival), ", 1, true) ~= nil,
            style .. ": each with what connects the two (" .. said() .. ")")
        for _i, l in ipairs(S.nameLinks(cardBox())) do
            local dots, at, darkest = S.dottedLine(l)
            S.check(darkest < 40 and dots >= 0.6 * l.w / pitch and dots <= l.w / pitch + 1,
                string.format("%s: %s over %d dots (of %.0f, at %.2f of its height, darkest %d)", style, l.text, dots,
                    l.w / pitch, at, darkest))
        end
        S.shot("names_" .. style)
        S.check((follow("Mira Dunmere") or follow("Mira")) and S.top() ~= first and not UIManager:isWidgetShown(first)
            and said():find("Rows by night.", 1, true) ~= nil, style .. ": a tap on a name shows her card in this one's place")
        S.check(names():find("^← Osric Fenn | Osric Fenn") ~= nil,
            style .. ": the way back, and who she is connected with (" .. names() .. ")")
        if style == "popup" then
            local f = S.top().frame.dimen
            S.check(f.y >= name_box.y + name_box.h - 2 or f.y + f.h <= name_box.y + 2,
                string.format("the popup still stands beside the name in the book (%d to %d)", f.y, f.y + f.h))
        end
        S.shot("names_second_" .. style)
        S.check(follow("Osric Fenn", 2) == false and follow("← Osric Fenn") and said():find("keeps the lower gate", 1, true) ~= nil
            and names():find("←", 1, true) == nil, style .. ": ← shows his card again, the first one")
        -- the Arabic one, whose own words begin at the right
        local at = nil
        for i, l in ipairs(S.nameLinks(cardBox())) do if l.text:find("سلمى", 1, true) then at = i end end
        local arabic = at and S.nameLinks(cardBox())[at]
        if S.check(arabic ~= nil, style .. ": the Arabic name is one of them") then
            gesture("tap", math.floor(arabic.x + arabic.w * 0.9), math.floor(arabic.y + arabic.h / 2))
            S.settle()
            UIManager:forceRePaint()
            S.check(said():find("الوادي", 1, true) ~= nil, style .. ": tapped on its first word, its card (" .. said() .. ")")
            S.shot("names_arabic_" .. style)
        end
        follow("← Osric Fenn")
        -- a tap beside the names is the card's
        follow("Hollis")
        local box = cardBox()
        local back = S.nameLinks(box)[1]
        gesture("tap", box.dimen.x + math.floor(box.dimen.w * 0.8), back and math.floor(back.y + back.h * 2) or box.dimen.y + 10)
        S.settle()
        UIManager:forceRePaint()
        local opened = S.top()
        S.check(type(opened) == "table" and opened.full_page ~= nil and opened.text:find("^Hollis") ~= nil,
            style .. ": a tap beside them opens the entry of the card shown (" .. tostring(opened and opened.text and opened.text:match("^[^\n]*")) .. ")")
        away()
        S.closeAll()
    end
    -- 14. Larger type: the panel's follows the book's, the popup's is its own
    local function whole()
        local box, out = cardBox(), {}
        for n = 1, box.page_count do
            local pg = box.document:openPage(n)
            for _i, line in ipairs(pg:getPageText()) do
                for _j, w in ipairs(line) do
                    if type(w) == "table" and type(w.word) == "string" then out[#out + 1] = w.word end
                end
            end
            pg:close()
        end
        return table.concat(out, " ")
    end
    local own_size = ui.document.configurable.font_size
    for _idx, style in ipairs({ "footnote", "popup" }) do
        local seen, forms, whole_card, in_sight = {}, {}, true, true
        for size = 22, style == "popup" and 32 or 36 do
            ui.document.configurable.font_size = size
            set({ xray_card_style = style, minimal_popup_font_size = style == "popup" and size or false })
            S.plugin:openXrayCard("Mira Dunmere", { sboxes = { name_box }, document_path = file })
            S.settle()
            UIManager:forceRePaint()
            follow("Osric Fenn")
            local pages, text = cardBox().page_count, whole()
            local form = text:find("Edric Fenn (father)", 1, true) and "all"
                or text:find("Connections: Edric Fenn, Hollis", 1, true) and "names" or "none"
            if pages > 1 then form = form .. ", scrolls" end
            forms[form] = true
            seen[#seen + 1] = size .. " " .. form
            whole_card = whole_card and (pages == 1 or form == "all, scrolls")
            in_sight = in_sight and names():find("^← Mira Dunmere") ~= nil and said():find("Osric Fenn keeps", 1, true) ~= nil
            if seen[#seen - 1] == nil or not seen[#seen - 1]:find(" " .. form .. "$") then S.shot("larger_" .. style .. "_" .. size) end
            S.closeAll()
        end
        S.note(style, table.concat(seen, " | "))
        S.check(seen[1] == "22 all", style .. ": all of it at an ordinary size")
        if style == "popup" then
            S.check(forms.names, "popup: as the type grows, the names of the connections alone")
        else
            S.check(forms.none, "footnote: none of them, where their names alone would not fit either")
        end
        S.check(whole_card and (style == "popup" or forms["all, scrolls"]),
            style .. ": a card stands on one page, or scrolls with all of it when its own text is longer")
        S.check(in_sight, style .. ": the way back is in sight on each")
    end
    ui.document.configurable.font_size = own_size
    set({ minimal_popup_font_size = false })
    -- 16. The way back is more than its words
    for _idx, style in ipairs({ "popup", "footnote" }) do
        set({ xray_card_style = style })
        -- the card a name led to: its way back, where the name in bold begins, the card's
        -- edges (the popup's far end is its sign's)
        local function second()
            S.plugin:openXrayCard("Osric Fenn", { sboxes = { name_box }, document_path = file })
            S.settle()
            UIManager:forceRePaint()
            if not follow("Mira Dunmere") then follow("Mira") end
            local top, box = S.top(), cardBox()
            local pg = box.document:openPage(box.page_number)
            local name = pg:getPageText()[2]
            pg:close()
            local d = top.frame and top.frame.dimen or top.container.dimen
            local far = top.keep_place and d.x + top.keep_place.zone.x or d.x + d.w
            return S.nameLinks(box)[1], box.dimen.y + name.y0, d, far, name.y1 - name.y0
        end
        local link, name_y, d, far, name_h = second()
        S.closeAll()
        local ys = { { "at the upper edge", d.y + 1 }, { "over the line", math.floor((d.y + link.y) / 2) },
            { "on the line", math.floor(link.y + link.h / 2) }, { "under it", math.floor(name_y) - 2 }, { "on the name", math.floor(name_y + name_h / 2) } }
        local xs = { { "left", d.x + 2 }, { "middle", math.floor(link.x + link.w / 2) }, { "right", far - 4 } }
        local wrong, tapped = {}, 0
        for _i, y in ipairs(ys) do
            for _j, x in ipairs(xs) do
                second()
                gesture("tap", x[2], y[2])
                S.settle()
                UIManager:forceRePaint()
                tapped = tapped + 1
                local top = S.top()
                local did = cardBox() and names():find("\u{2190}", 1, true) == nil and said():find("keeps the lower gate", 1, true) and "back"
                    or type(top) == "table" and top.full_page ~= nil and tostring(top.text):find("^Mira Dunmere") and "entry" or "nothing"
                if did ~= (y[1] == "on the name" and "entry" or "back") then wrong[#wrong + 1] = y[1] .. ", " .. x[1] .. ": " .. did end
                S.closeAll()
            end
        end
        S.note(string.format("%s: the card from %d, the line %d to %d, the name from %.0f", style, d.y, link.y, link.y + link.h, name_y))
        S.check(#wrong == 0, string.format("%s: every tap over the name goes back, one on it opens the entry (%d taps; %s)", style, tapped,
            #wrong > 0 and table.concat(wrong, " | ") or "none astray"))
    end
    -- links off
    G_reader_settings:makeFalse("tap_to_follow_links")
    S.plugin:openXrayCard("Osric Fenn", { sboxes = { name_box }, document_path = file })
    S.settle()
    UIManager:forceRePaint()
    S.check(cardBox() ~= nil and #S.nameLinks(cardBox()) == 0
        and said():find("Connections: Edric Fenn (father), Hollis (rival), ", 1, true) ~= nil,
        "with KOReader's Tap to follow links off the names are said and lead nowhere")
    away()
    G_reader_settings:delSetting("tap_to_follow_links")
    -- the popup in Plain Text
    set({ xray_card_style = "popup", render_markdown = false })
    S.plugin:openXrayCard("Osric Fenn", { sboxes = { name_box }, document_path = file })
    S.settle()
    UIManager:forceRePaint()
    local plain = card()
    S.check(plain ~= nil and plain.scroll_w.text_widget ~= nil
        and plain.scroll_w.text_widget.text:find("Connections: Edric Fenn (father), Hollis (rival), ", 1, true) ~= nil,
        "in Plain Text they are words")
    S.shot("names_plain")
    away()

    -- 15. The menu behind the sign in the corner
    local T = require("ffi/util").template
    local BookSettings = require("koassistant.books.book_settings")
    set({ render_markdown = true })
    local function onSign(p)
        local f, z = p.frame.dimen, p.keep_place.sign
        gesture("tap", f.x + z.x + math.floor(z.w / 2), f.y + z.y + math.floor(z.h / 2))
        S.settle()
        UIManager:forceRePaint()
    end
    local SHORT = { sentence = tr("First sentence"), full = tr("Whole entry") }
    local function shows(length) return T(tr("%1: %2"), tr("Card Shows"), SHORT[length]) .. " ▾" end
    -- the row of the menu on top, then the other choice in the picker it opens
    local function pick(from, to)
        S.tap(shows(from))
        S.check(tostring(S.top().title):match("^[^\n]+") == tr("Card Shows"), "its picker (" .. tostring(S.top().title) .. ")")
        S.tap({ (to == "full" and tr("Whole entry") or tr("First sentence only")) .. "$" })
        return S.top()
    end
    S.plugin:openXrayCard("Osric Fenn", { sboxes = { name_box }, document_path = file })
    S.settle()
    UIManager:forceRePaint()
    local first = card()
    if S.check(first ~= nil and first.keep_place ~= nil, "the card has a sign in its corner") then
        S.shot("card_sign")
        onSign(first)
        local menu = S.top()
        S.check(menu ~= first and menu.title == "Osric Fenn" and UIManager:isWidgetShown(first),
            "a tap on it opens the menu, the card under it")
        local rows = table.concat(S.texts(menu), " | ")
        S.check(rows:find(shows("sentence"), 1, true) ~= nil and rows:find(tr("X-Ray Settings…"), 1, true) ~= nil
            and rows:find(tr("Minimal Popup Settings…"), 1, true) == nil, "how much it shows, and the X-Ray's settings (" .. rows .. ")")
        S.shot("card_menu")
        menu = pick("sentence", "full")
        S.check(S.find(shows("full")) == menu and not UIManager:isWidgetShown(first), "the menu says so, over the new card")
        S.shot("card_menu_full")
        gesture("tap", 5, 5)
        S.settle()
        UIManager:forceRePaint()
        local second = card()
        S.check(second ~= nil and said():find("He sold the mill.", 1, true) ~= nil,
            "closed, the card is there, with the whole entry (" .. said() .. ")")
        local f = second.frame.dimen
        S.check(f.y >= name_box.y + name_box.h - 2 or f.y + f.h <= name_box.y + 2,
            string.format("beside the name in the book (%d to %d)", f.y, f.y + f.h))
        -- the card a name led to
        follow("Mira Dunmere")
        onSign(card())
        S.check(S.top().title == "Mira Dunmere", "the menu of the card a name led to is that entry's")
        pick("full", "sentence")
        gesture("tap", 5, 5)
        S.settle()
        UIManager:forceRePaint()
        S.check(said():find("Rows by night.", 1, true) ~= nil and names():find("^← Osric Fenn") ~= nil,
            "and shown again it keeps its way back (" .. names() .. ")")
    end
    away()
    S.closeAll()
    -- a name under the sign: a size of the type that puts one there
    local size, met = 16, nil
    while size <= 34 and not met do
        set({ minimal_popup_font_size = size })
        for _idx, who in ipairs({ "Osric Fenn", "Mira Dunmere", "Edric Fenn", "Hollis" }) do
            S.plugin:openXrayCard(who, { sboxes = { name_box }, document_path = file })
            S.settle()
            UIManager:forceRePaint()
            local p = card()
            local f, z, sign = p.frame.dimen, p.keep_place.zone, p.keep_place.sign
            for _i, l in ipairs(S.nameLinks(cardBox())) do
                -- (left of the sign, low on the word, inside what belongs to the sign)
                local x, y = f.x + z.x + 2, math.floor(l.y + l.h) - 2
                if x > l.x + 1 and x < l.x + l.w - 1 and x < f.x + sign.x and y > f.y + z.y and y < f.y + z.y + z.h then
                    met = met or { who = who, name = l.text, x = x, y = y }
                end
            end
            if met then break end
            S.closeAll()
        end
        size = size + 1
    end
    if S.check(met ~= nil, "a name whose words reach into the sign's corner (type " .. size - 1 .. ", " .. tostring(met and met.name) .. ")") then
        S.shot("corner_name")
        local p = card()
        gesture("tap", met.x, met.y)
        S.settle()
        UIManager:forceRePaint()
        S.check(card() ~= p and names():find("^← " .. met.who) ~= nil, "a finger on its words opens its card (" .. names() .. ")")
        follow("← " .. met.who)
        onSign(card())
        S.check(S.top().title == met.who, "one on the sign the menu")
    end
    away()
    S.closeAll()
    set({ minimal_popup_font_size = false })
end

dict.onLookupWord = own_lookup
Viewer.buildTextSelectionPopup = buildMenu
Box.setContent = setContent
S.finish()
