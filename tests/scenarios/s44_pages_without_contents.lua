--[[
A part picked by its page numbers, where a document has no table of contents (B956, step 2).

A PDF, a DjVu or an EPUB without contents had no "Section X-Rays…", no "Pick section…" and no
"Choose section…"; where a row stood, its tap said "This book has no table of contents." Now every
one of those doors opens KOReader's own window for two numbers, with two rows that pick in one tap.
On books the scenario writes itself, with KOReader's real widgets:

  1. The X-Ray of a part of a PDF: the rows, the numbers, typed ones too, every way out, the
     request with exactly those pages, the saved part, the next one that goes on after it, and the
     X-Ray's own list of parts.
  2. The other actions: the scope popup, the popup of an action without one, a passage's action.
  3. The Scope chip of a chat, and what is asked under spoiler protection.
  4. An EPUB of one file, for which KOReader makes up one entry: the part's name and its pages
     after the font has changed; how far an X-Ray is built, where one number is asked for.
  5. A book with contents that KOReader has not built its list of yet shows them.

The numbers and names one by one: tests/unit/test_page_range.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ActionCache = require("koassistant.artifacts.action_cache")

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false })

-- The network counts as there, and a request ends at the last step before the wire
local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent, waiting = {}, nil
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, cfg, callback)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = table.concat(text, "\n")
    waiting = callback
    if type(cfg._register_cancel) == "function" then
        cfg._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
    end
end

-- ── What is on the screen ───────────────────────────────────────────────────
local function list(w) return table.concat(S.texts(w), " | ") end
local function shows(text)
    for _i, t in ipairs(S.texts()) do if t == text then return true end end
    return false
end
-- a window's plain words, from its widgets (S.texts reads the buttons alone)
local function wordsIn(w, out)
    out = out or {}
    if type(w) == "table" then
        if type(w.text) == "string" then out[#out + 1] = w.text end
        for _i, part in ipairs(w) do wordsIn(part, out) end
    end
    return out
end
local function words() return table.concat(wordsIn(S.top()), "\n") end
-- the window for the pages: its title, and its two numbers as its buttons show them
local function window()
    local w = S.top()
    return w and w.left_value and w or nil
end
local function numbers()
    local out = {}
    for _i, t in ipairs(S.texts()) do if t:match("^%d+$") then out[#out + 1] = t end end
    return table.concat(out, "-")
end
-- a tap on a number, and what is typed there
local function typeNumber(which, value)
    local seen = 0
    for _i, b in ipairs(S.buttons()) do
        if b.text:match("^%d+$") then
            seen = seen + 1
            if seen == which then b.button:onTapSelectButton() break end
        end
    end
    S.settle()
    local box
    for i = #S.UIManager._window_stack, 1, -1 do
        local w = S.UIManager._window_stack[i].widget
        if w.setInputText then box = w break end
    end
    box:setInputText(tostring(value))
    S.tap("OK", box)
end
local function outside() S.top():onTapClose(nil, { pos = Geom:new{ x = 1, y = 1, w = 0, h = 0 } }) S.settle() end
-- the box a name is typed into
local function nameBox()
    for i = #S.UIManager._window_stack, 1, -1 do
        local w = S.UIManager._window_stack[i].widget
        if w.getInputText then return w end
    end
end
local function goTo(page)
    S.closeAll()
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
end
local function pagesIn(text)
    local first, last, count
    for digits in tostring(text):gmatch("This is page (%d+) of") do
        local n = tonumber(digits)
        first, last, count = first or n, n, (count or 0) + 1
    end
    return first and string.format("%d-%d (%d)", first, last, count) or "none"
end
local function answer(text)
    waiting(true, text, nil, nil, {})
    S.settle(4)
end
local function xray(name)
    return '{"type":"nonfiction","key_figures":[{"name":"' .. name .. '","role":"Keeper","description":"Writes the '
        .. 'tolls down."}],"locations":[],"core_concepts":[],"arguments":[],"terminology":[],"argument_development":[],'
        .. '"current_position":{"summary":"The tolls are counted."}}'
end

-- A long press on a line's first word, a drag to its last, and the finger off: KOReader's own
-- handlers (the highlight menu follows)
local function selectLine(n)
    local page = S.ui.view.state.page
    local line = S.ui.document:getTextBoxes(page)[n]
    local function at(word)
        local r = S.ui.view:pageToScreenTransform(page, Geom:new{ x = word.x0, y = word.y0,
            w = word.x1 - word.x0, h = word.y1 - word.y0 })
        return { pos = Geom:new{ x = math.floor(r.x + r.w / 2), y = math.floor(r.y + r.h / 2), w = 0, h = 0 } }
    end
    S.ui.highlight:onHold(nil, at(line[1]))
    S.ui.highlight:onHoldPan(nil, at(line[#line]))
    S.settle()
    S.ui.highlight:onHoldRelease()
    S.settle()
end

local pages = {}
for n = 1, 60 do
    pages[n] = { "This is page " .. n .. " of the paper on ferry tolls. Sheet " .. PagedBooks.inLetters(n) .. ".",
        "The keeper wrote the toll down before the boat was made fast,",
        "and nobody on the quay asked about boat " .. PagedBooks.inLetters(n) .. " that year.",
        { tostring(n), y = 30, x = 205 } }
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/ferry_tolls.pdf", { title = "Ferry Tolls", author = "A. Fixture", pages = pages })

-- ── 1. The X-Ray of a part of a PDF ─────────────────────────────────────────
S.open(pdf)
W.features({ enable_book_text_extraction = true, spoiler_free_chat = true })
S.check(#(S.ui.toc.toc or {}) == 0, "(the PDF has no table of contents)")
local function xrayPopup()
    S.closeAll()
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
end
local NEW = "Generate Section X-Ray…"
local function newPart()
    xrayPopup()
    if not shows(NEW) then S.tap({ "^Section X%-Rays" }) end
    S.tap(NEW)
end
goTo(24)
xrayPopup()
-- (the only row of its group stands in the popup itself)
S.check(shows(NEW) and not list():find("Section X-Rays", 1, true),
    "the X-Ray of a part can be made, and no range is asked for twice: " .. list())
S.shot("rows")
S.tap(NEW)
S.check(window() ~= nil and window().title_text == "Section X-Ray: which pages?", "the window asks which pages")
S.check(numbers() == "1-24", "it opens on what has been read: " .. numbers())
S.check(shows("Up to my page (1–24)") and shows("From my page on (24–60)"), "with the two rows: " .. list())
S.shot("window")
typeNumber(1, 40)
S.shot("typed")
typeNumber(2, 31)
S.check(numbers() == "40-31", "a tap on a number types it: " .. numbers())
S.tap("Next…")
S.check(nameBox() ~= nil and nameBox():getInputText() == "Pages 31–40", "the later page typed first is no fault: "
    .. tostring(nameBox() and nameBox():getInputText()))
S.check(nameBox().description == nil, "and the box says it once")
S.shot("name")
S.tap("Cancel", nameBox())
S.check(shows(NEW), "Cancel at the name: the X-Ray's popup is back")
-- every way out of the window
for _i, way in ipairs({ { "Cancel", function() S.tap("Cancel", S.top()) end }, { "a tap outside", outside },
        { "Back", function() S.top():onClose() S.settle() end } }) do
    S.tap(NEW)
    way[2]()
    S.check(window() == nil and shows(NEW), way[1] .. ": the X-Ray's popup is back: " .. list())
end
-- one tap, the name as it is, the request
S.tap(NEW)
S.tap("Up to my page (1–24)")
S.check(window() == nil and nameBox() ~= nil and nameBox():getInputText() == "Pages 1–24", "a row picks in one tap")
sent = {}
S.tap("Generate", nameBox())
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "1-24 (24)", "one request with those pages: " .. (sent[1] and pagesIn(sent[1]) or "none"))
S.check(sent[1] and sent[1]:find('Analyzing section "Pages 1–24" (pp 1–24) of the document.', 1, true) ~= nil,
    "the AI is told which part it has")
answer(xray("Toll Keeper"))
do
    local saved = ActionCache.getSectionXrays(pdf)
    S.check(#saved == 1 and saved[1].label == "Pages 1–24" and saved[1].data.scope_start_page == 1 and saved[1].data.scope_end_page == 24,
        "saved as a Section X-Ray: " .. (saved[1] and saved[1].label or "none"))
    S.shot("part_xray")
end
-- its own list of the parts of the book: the section's pages are one, the rest lies outside it
local function menuOn()
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return nil end
        if w.item_table and w.onMenuSelect then return w end
        for i = 1, #w do
            local m = find(w[i], depth + 1)
            if m then return m end
        end
    end
    return find(S.top(), 0)
end
do
    local Browser = require("koassistant.xray.xray_browser")
    S.check(Browser.scope ~= nil and Browser.scope.start_page == 1 and Browser.scope.end_page == 24, "its X-Ray is open")
    Browser:showChapterPicker("all")
    S.settle()
    local rows = {}
    for _i, it in ipairs(menuOn().item_table) do rows[#rows + 1] = it.text .. (it.dim and " (dim)" or "") end
    local told = table.concat(rows, " | ")
    S.check(told == "Entire section (pp 1–24) | Entire document (dim) | Pages 1–20 | Pages 21–24 | Pages 25–44 (dim) | Pages 45–60 (dim)",
        "Mentions: the parts of the section, and beside them the ones outside it: " .. told)
    S.check(menuOn().title == "Pages", "under a name that promises no contents: " .. tostring(menuOn().title))
    S.shot("parts")
end
-- the next one goes on from there
goTo(36)
xrayPopup()
S.tap("Section X-Rays (1)…")
S.check(list():find("View Section X-Rays (1) | " .. NEW, 1, true) == 1, "beside the list of the ones there are: " .. list())
S.tap(NEW)
S.check(numbers() == "25-36", "the next part goes on after the last one: " .. numbers())
goTo(12)
xrayPopup()
S.tap("Section X-Rays (1)…")
S.check(S.texts()[1]:find('^View "Pages 1–24" %(pp 1–24') ~= nil, "inside its pages the part is offered first: " .. S.texts()[1])
-- on the first page and on the last the two rows would say all pages, or one
goTo(1)
newPart()
S.check(numbers() == "1-60" and not shows("From my page on (1–60)"), "on the first page: all pages, no rows: " .. list())
S.closeAll()

-- ── 2. The other actions ────────────────────────────────────────────────────
goTo(24)
S.plugin:executeBookLevelAction("key_arguments")
S.settle()
S.note("Key Arguments: " .. list())
S.check(shows("Pick section…") and not shows("Pick section range…") and not list():find("From section", 1, true),
    "the scope popup picks a part, and asks for none that need headings")
S.shot("scope")
S.tap("Pick section…")
S.check(window() ~= nil and window().title_text == "Key Arguments: which pages?" and numbers() == "1-24", "by its pages")
outside()
S.check(shows("Pick section…"), "a tap outside: the popup is back")
S.tap("Pick section…")
S.tap("From my page on (24–60)")
S.check(nameBox() ~= nil and nameBox():getInputText() == "Pages 24–60", "the name box follows")
S.tap("Confirm", nameBox())
S.check(words():find("Pages 24–60", 1, true) ~= nil and words():find("page numbers alone", 1, true) == nil, "the popup says what is picked")
S.shot("scope_picked")
S.tap("AI knowledge only")
S.check(words():find("Pages 24–60\nThe AI gets the page numbers alone, not what is on the pages.", 1, true) ~= nil,
    "without the text the numbers say nothing, and the popup says so")
S.shot("scope_knowledge")
S.tap("Send the text")
sent = {}
S.tap("Run")
S.check(#sent == 0 and tostring(S.top().text):find("This covers parts you haven't read yet.", 1, true) ~= nil,
    "pages ahead are asked about first")
S.tap("Continue")
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "24-60 (37)", "the request has those pages: " .. (sent[1] and pagesIn(sent[1]) or "none"))
answer("The tolls, argued.")
do
    local saved = ActionCache.getSections(pdf, ActionCache.SECTION_PREFIXES.key_arguments)
    S.check(#saved == 1 and saved[1].label == "Pages 24–60", "and its answer is saved with the book")
end
S.closeAll()
-- one that keeps a single result for the whole book has the same popup, and the row
S.plugin:executeBookLevelAction("summarize_full_document")
S.settle()
S.check(shows("Pick section…"), "Document Summary: " .. list())
S.closeAll()
-- (the row of an action that keeps its answers and has no scope popup; none that ships is like that)
S.plugin:showCacheActionPopup(S.plugin.action_service:getAction("book", "summarize_full_document"),
    "summarize_full_document", function() end)
S.settle()
S.tap("Focus on a section…")
S.check(window() ~= nil and numbers() == "1-24", "the same window there: " .. tostring(window() and window().title_text))
S.closeAll()
-- a passage's action takes the pages without a name
selectLine(2)
S.tap({ "^Chat/Action" })
S.tap({ "^Explain in Context" })
S.tap("Pick section…")
S.check(window() ~= nil and shows("OK"), "Explain in Context: the window ends with OK: " .. list())
S.tap("OK")
S.check(shows("Run") and words():find("Pages 1–24", 1, true) ~= nil, "and the popup shows the pages")
S.shot("passage")
S.closeAll()
-- with the text on Never pages would say nothing to anybody
W.features({ enable_book_text_extraction = "never" })
S.plugin:executeBookLevelAction("discussion_questions")
S.settle()
do
    local row
    for _i, b in ipairs(S.buttons()) do if b.text:find("^Pick section…") then row = b end end
    S.check(row ~= nil and row.text == "Pick section…  (needs book text, set to Never)" and row.button.enabled == false,
        "book text on Never: the row is gray and says why: " .. tostring(row and row.text))
    S.shot("never")
end
S.closeAll()
W.features({ enable_book_text_extraction = true })

-- ── 3. The Scope chip ───────────────────────────────────────────────────────
S.plugin:onKOAssistantBookChat()
S.settle()
S.tap({ "^Scope" })
S.note("the Scope chip: " .. list())
S.check(shows("○ Choose section…") and not list():find("chapter", 1, true) and not list():find("range", 1, true),
    "the chip offers a part, and no chapters there are none of")
S.shot("chip")
S.tap("○ Choose section…")
S.check(window() ~= nil and window().title_text == "Which pages?", "by its pages")
S.tap("From my page on (24–60)")
S.check(tostring(S.top().text):find("These pages go past your current position", 1, true) == 1,
    "pages ahead are asked about, and not cut short later: " .. tostring(S.top().text))
S.shot("chip_ahead")
S.tap("Include them")
S.check(S.find("Scope (1)") ~= nil, "the chip counts the pick")
sent = {}
nameBox():setInputText("What was the toll?")
S.tap("Send")
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "24-60 (37)", "the message goes with those pages, whole: " .. (sent[1] and pagesIn(sent[1]) or "none"))
S.check(sent[1] and sent[1]:find('Text of the section "Pages 24–60":', 1, true) ~= nil, "and says which they are")
S.closeAll()

-- KOReader's own custom table of contents, made by hand in the same PDF, brings the headings
for page, title in pairs({ [1] = "The first toll", [31] = "The second toll" }) do
    S.ui.handmade:addOrEditPageTocItem(page, nil, { text = title, pos0 = { page = page } }, true)
end
S.ui.handmade:onToggleHandmadeToc()
S.settle()
newPart()
do
    local menu, rows = menuOn(), {}
    for _i, it in ipairs(menu and menu.item_table or {}) do rows[#rows + 1] = it.text .. " " .. it.mandatory end
    S.check(window() == nil and table.concat(rows, " | ") == "The first toll pp 1–30 | The second toll pp 31–60",
        "with a table of contents made in KOReader the sections are picked by heading: " .. table.concat(rows, " | "))
end
S.closeAll()

-- ── 4. An EPUB without contents ─────────────────────────────────────────────
-- (KOReader gives an EPUB without contents one entry per file: one line for one that is one file)
local text = {}
for n = 1, 400 do
    text[n] = "<p>This is page " .. n .. " of the ferry book. The keeper wrote the toll down before the boat was "
        .. "made fast, and nobody on the quay asked what it was for.</p>"
end
local epub = S.makeEpub(S.BOOKS .. "/Tolls", "tolls", "Ferry Tolls, the novel", { table.concat(text, "\n") })
S.open(epub)
S.ui.toc:fillToc()
S.check(#S.ui.toc.toc == 1 and S.ui.toc.toc[1].page == 1, "(KOReader lists the EPUB's one file, " .. S.ui.toc.toc[1].title .. ")")
local total = S.ui.document.info.number_of_pages
local mine = math.floor(total / 2)
goTo(mine)
newPart()
S.check(numbers() == "1-" .. mine, "an EPUB: " .. numbers() .. " of " .. total)
S.tap({ "^Up to my page" })
local share = string.format("0%%–%d%%", math.floor(mine / total * 100 + 0.5))
S.check(nameBox():getInputText() == share and nameBox().description == "Pages 1–" .. mine,
    "a part is named by its share of the book, its pages above it: " .. nameBox():getInputText())
S.shot("epub_name")
sent = {}
S.tap("Generate", nameBox())
S.settle(3)
S.check(#sent == 1 and sent[1]:find('Analyzing section "' .. share .. '" (pp 1–' .. mine .. ')', 1, true) ~= nil,
    "and goes out under that name: " .. tostring(sent[1] and sent[1]:match("Analyzing section[^\n]*")))
local text_sent = sent[1] and pagesIn(sent[1]) or "none"
answer(xray("Toll Keeper"))
do
    local saved = ActionCache.getSectionXrays(epub)
    S.check(#saved == 1 and saved[1].label == share, "saved as " .. (saved[1] and saved[1].label or "none"))
    -- a larger font: other page numbers, the same part of the book
    S.closeAll()
    S.ui:handleEvent(Event:new("SetFontSize", 30))
    S.settle(4)
    local now = S.ui.document.info.number_of_pages
    local from, to = ActionCache.getSectionPageRange(saved[1].data, S.ui.document)
    S.note(string.format("%d pages, then %d; the part was 1-%d and is %s-%s; it held the paragraphs %s",
        total, now, mine, tostring(from), tostring(to), text_sent))
    S.check(now > total and from == 1 and to > mine and math.abs(to / now - mine / total) < 0.05,
        "after a change of the font the part is where it was")
end
-- how far an X-Ray is built: one number
total = S.ui.document.info.number_of_pages
mine = math.floor(total / 4)
goTo(mine)
xrayPopup()
S.tap("Create X-Ray…")
S.check(shows("Up to a page…") and not list():find("section", 1, true), "the form asks for a page: " .. list())
S.tap("Up to a page…")
S.check(S.top().title_text == "Up to which page?" and numbers() == tostring(mine), "one number: " .. numbers())
S.shot("one_number")
local last = math.floor(total * 0.8)
typeNumber(1, last)
S.tap("OK")
S.check(shows(string.format("Up to page %d (%d%%)", last, math.floor(last / total * 100 + 0.5))),
    "and the form says where that is: " .. list())
S.shot("form")
S.closeAll()

-- ── 5. Contents KOReader has not built yet ──────────────────────────────────
S.open("Mock Series 3")
S.ui.toc:resetToc()
S.check(S.ui.toc.toc == nil, "(KOReader has forgotten its list, as after a change of the font)")
newPart()
S.check(window() == nil and menuOn() ~= nil and #menuOn().item_table > 0, "a book with chapters shows them")
S.closeAll()
S.ui.toc:fillToc()
goTo(S.ui.toc.toc[#S.ui.toc.toc].page)
S.ui.toc:resetToc()
local chapter = S.plugin:_currentChapterInfo()
S.check(chapter ~= nil, "and knows the chapter its reader is in, for the quiz and for \"Current chapter\": "
    .. tostring(chapter and chapter.title))
S.finish()
