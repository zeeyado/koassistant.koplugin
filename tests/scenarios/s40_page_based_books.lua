--[[
A PDF and a DjVu as every feature reads them, and the X-Ray on them (B956, its first step).

On a book of invented pages, written by the scenario itself (tests/lib/paged_books.lua):

  1. The text a run gets. KOReader hands a page over in printed lines and cuts a word after a curly
     quote, so "don’t" used to go out as "don’ t" and a word the print broke as "for- gotten". A
     file that counts a page it does not hold lost the text of every page of the range; a DjVu
     gave none at all. Nothing in the file says where a paragraph begins: the page's look does.
     Nor does it say which lines are a running title or the page's number: they are in none of the
     text, and a paragraph goes on over the end of a page (B1117).
  2. Two headings on one page: the section picker listed the first one as "pp 5–4", and its saved
     X-Ray was never the one of the page the reader is on.
  3. An X-Ray built anew up to the reader's place: one request behind the page, refused on a PDF as
     if it were a build in checkpoints. The form, the confirm, the request, what is saved.
  4. What a request that is too long, or cut, advises: to build in checkpoints, on a PDF as on an
     EPUB.

The rules one by one: tests/unit/test_fixed_page.lua, test_section_ends.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile((os.getenv("KOA_PAGED") or S.PLUGIN) .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local ContextExtractor = require("koassistant.request.context_extractor")
local Constants = require("koassistant.core.constants")
local XrayAuto = require("koassistant.xray.xray_auto")

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })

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

-- Twelve pages and a thirteenth the file counts and does not hold
local pages = {}
for n = 1, 12 do
    pages[n] = { "This is page " .. n .. " of the paper on ferry tolls. Sheet " .. PagedBooks.inLetters(n) .. ".",
        "The keeper wrote the toll down before the boat was made fast,",
        "and nobody on the quay asked about boat " .. PagedBooks.inLetters(n) .. " that year." }
end
pages[2] = { "This is page 2 of the paper on ferry tolls.", "The keeper didn’t count the “night boats”, and the for-",
    "gotten tolls of 1914-", "1918 are in Jean-", "Luc’s hand." }
pages[8] = { "This is page 8 of the paper on ferry tolls. The keeper wrote", "the toll down before the boat was made fast, and nobody on",
    "the quay asked what it was for.", { "Nobody had seen the other book, which lay under the lamp", x = 58 },
    { "and had no tolls in it at all, only the names of the boats." , x = 40 } }
pages[5] = { "People", "This is page 5 of the paper on ferry tolls.", { "Tools", y = 380 }, "A ledger and a lamp.",
    { "Steps", y = 200 }, "The lamp first." }
-- (the number at the foot: KOReader crops a page to what is printed on it, and in the continuous
-- view a dozen pages of three lines would stand on the screen together, the missing one too)
for n = 1, 12 do table.insert(pages[n], { tostring(n), y = 30, x = 205 }) end
local pdf = PagedBooks.pdf(S.BOOKS .. "/ferry_tolls.pdf", { title = "Ferry Tolls", pages = pages, lost = 1,
    toc = { { "Method", 3 }, { "Setting", 3, 2 }, { "People", 5, 2 }, { "Tools", 5, 2 }, { "Steps", 5, 2 },
        { "Results", 9 }, { "Closing", 12 } } })
local djvu = PagedBooks.djvu(S.BOOKS .. "/lamps.djvu",
    { "The lamp-lighter came at dusk and would not", "say his name. A second line of the page." })

local function pagesIn(text)
    local got = {}
    for n in tostring(text):gmatch("This is page (%d+) of") do got[#got + 1] = n end
    return table.concat(got, " ")
end
local function extractor() return ContextExtractor:new(S.ui, S.plugin.settings:readSetting("features")) end
local function goTo(page)
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
    S.closeAll()
end
local function has(pattern)
    for _i, t in ipairs(S.texts()) do if type(t) == "string" and t:find(pattern) then return t end end
end

-- ── 1. The text ─────────────────────────────────────────────────────────────
S.open(djvu)
W.features({ enable_book_text_extraction = true })
local lamps = "The lamp-lighter came at dusk and would not say his name. A second line of the page."
S.check(S.ui.document.provider == "djvulibre", "the DjVu is open")
S.check(extractor():getFullDocumentText().text == lamps, "a DjVu's text, whole: " .. tostring(extractor():getFullDocumentText().text))
S.check(extractor():getBookText().text == lamps, "and up to the reader's place")
S.check(extractor():getVisiblePageText().text == lamps, "and the page on the screen")

local ui = S.open(pdf)
local total = ui.document.info.number_of_pages
S.check(total == 13, "the PDF counts 13 pages (" .. tostring(total) .. ")")
local whole = extractor():getFullDocumentText()
S.check(pagesIn(whole.text) == "1 2 3 4 5 6 7 8 9 10 11 12",
    "a page that cannot be read costs its own text alone: pages " .. pagesIn(whole.text))
S.check(not whole.truncated, "and the text does not count as cut")
S.check(whole.text:find("The keeper didn’t count the “night boats”, and the forgotten tolls of 1914-1918 are in Jean-Luc’s hand.", 1, true) ~= nil,
    "words as they are written: " .. tostring(whole.text:match("The keeper didn[^\n]*")))
goTo(6)
S.check(pagesIn(extractor():getBookText().text) == "1 2 3 4 5 6", "up to the reader's place: " .. pagesIn(extractor():getBookText().text))
S.check(pagesIn(extractor():getPageRangeText(4, 7).text) == "4 5 6 7", "a run of pages")
local two = "This is page 8 of the paper on ferry tolls. The keeper wrote the toll down before the boat was made fast, and nobody on "
    .. "the quay asked what it was for.\nNobody had seen the other book, which lay under the lamp and had no tolls in it at all, "
    .. "only the names of the boats."
S.check(extractor():getPageRangeText(8, 8).text == two, "a page's paragraphs stand apart: " .. extractor():getPageRangeText(8, 8).text:gsub("\n", " / "))
goTo(8)
S.check(extractor():getVisiblePageText().text == two, "on the page in front of the reader too (Translate Page)")

-- A book set as books are: a title and a number over each page, a chapter's first page with its number
-- under the text, each paragraph's first line set in, twenty rows a page wherever a paragraph stands
local SAID = { "The keeper wrote down what the crew of %s owed him that night.", "Nobody asked about %s, though the whole quay had seen it.",
    "It was cold, and %s lay low in the water.", "What the miller paid for %s he never told his wife, who asked him twice a week.",
    "Then the lamp went out over %s!", "Old Jean-Luc, who had known %s for thirty-four years, said that a ferry is not a boat but a habit." }
local written, rows = {}, {}
for i = 1, 40 do
    local said, row, first = {}, "", true
    for k = 1, 2 + i * 7 % 5 do said[k] = SAID[(i * 5 + k * k) % #SAID + 1]:format("boat " .. PagedBooks.inLetters(i * 10 + k)) end
    written[i] = table.concat(said, " ")
    local function set() rows[#rows + 1] = { row, x = first and 58 or 40 } end
    for word in written[i]:gmatch("%S+") do
        if #row + #word > (first and 53 or 57) then
            set()
            row, first = word, false
        else row = row == "" and word or row .. " " .. word end
    end
    set()
end
local set_pages = {}
for n = 1, math.ceil(#rows / 20) do
    local opens = n % 6 == 1
    local head = opens and "" or n % 2 == 0 and n + 90 .. "   THE FERRY BOOK" or "THE KEEPER'S YEARS   " .. n + 90
    set_pages[n] = { head ~= "" and { head, y = 575, x = n % 2 == 0 and 40 or 240 } or nil }
    for r = 1, 20 do
        local row = rows[(n - 1) * 20 + r]
        if row then table.insert(set_pages[n], { row[1], x = row.x, y = 555 - r * 15 }) end
    end
    if opens then table.insert(set_pages[n], { tostring(n + 90), y = 30, x = 205 }) end
end
S.close()
ui = S.open(PagedBooks.pdf(S.BOOKS .. "/ferry_years.pdf", { title = "Ferry Years", pages = set_pages }))
local all_of_it = table.concat(written, "\n")
local got = extractor():getFullDocumentText().text
local at = 0
for i = 1, #all_of_it do if got:byte(i) ~= all_of_it:byte(i) then at = i break end end
S.check(#set_pages >= 9 and got == all_of_it, #set_pages .. " pages as they were written, without titles and numbers, each paragraph whole"
    .. (at > 0 and ": not at “" .. got:sub(math.max(at - 60, 1), at + 60):gsub("\n", " / ") .. "”" or ""))
goTo(4)
local seen = extractor():getVisiblePageText().text
S.check(all_of_it:find(seen, 1, true) ~= nil and #seen > 900, "the page in front of the reader: " .. seen:sub(1, 60):gsub("\n", " / ") .. "…")
local from, to = extractor():getPageRangeText(2, 3).text, extractor():getPageRangeText(4, 5).text
S.check(all_of_it:find(from .. " " .. to, 1, true) ~= nil or all_of_it:find(from .. "\n" .. to, 1, true) ~= nil, "and runs of pages that follow each other")
S.close()
ui = S.open(pdf)

-- ── 2. Two headings on one page ─────────────────────────────────────────────
-- The menu inside a full page's container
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
goTo(5)
S.plugin:_showSectionPicker(S.plugin.action_service:getAction("book", "xray"), {})
S.settle()
do
    local rows, by_name = {}, {}
    for _i, it in ipairs(menuOn().item_table) do
        rows[#rows + 1] = it.text .. " " .. tostring(it.mandatory)
        by_name[it.text] = it.mandatory
    end
    S.note("the picker: " .. table.concat(rows, " | "))
    S.check(by_name["People"] == "pp 5–5" and by_name["Tools"] == "pp 5–5" and by_name["Steps"] == "pp 5–8",
        "a section that ends on its own page covers that page")
    S.check(by_name["Method"] == "pp 3–8" and by_name["Setting"] == "pp 3–4", "the others are as they were")
    S.shot("sections")
end
S.closeAll()

-- ── 3. An X-Ray built anew up to the reader's place ─────────────────────────
local function xray(name)
    return '{"type":"nonfiction","key_figures":[{"name":"' .. name .. '","role":"Keeper","description":"Writes the '
        .. 'tolls down."}],"locations":[],"core_concepts":[],"arguments":[],"terminology":[],"argument_development":[],'
        .. '"current_position":{"summary":"The tolls are counted."}}'
end
local function keep(name, share)
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
        ActionCache.set(pdf, key, xray(name), share,
            { model = "none", used_book_text = true, progress_page = math.floor(share * total + 0.5) })
    end
end
local function title() return tostring(S.top() and (S.top().title or S.top().text)) end
-- a window's plain words, from its widgets (S.texts reads the buttons alone)
local function wordsIn(w, out)
    out = out or {}
    if type(w.text) == "string" then out[#out + 1] = w.text end
    for _i, part in ipairs(w) do
        if type(part) == "table" then wordsIn(part, out) end
    end
    return out
end
keep("Old Keeper", 6 / 13)
goTo(9)
S.plugin:executeBookLevelAction("xray", nil, nil, true)
S.settle()
S.note("the X-Ray's popup: " .. table.concat(S.texts(), " | "))
S.tap("Rebuild…")
S.note("the form: " .. table.concat(S.texts(), " | "))
S.tap({ "^Up to my current position .*from scratch$" })
S.shot("form")
do
    local words = table.concat(wordsIn(S.top()), " ")
    S.check(words:find("You can update it later as you read on, by hand or automatically. The current X-Ray is kept", 1, true) ~= nil,
        "the form says that it can be updated later, by hand or by itself")
end
S.tap("Rebuild")
S.settle()
local confirm = title()
S.check(confirm:find("Generate the X-Ray?", 1, true) == 1 and confirm:find("One background request.", 1, true) ~= nil,
    "the confirm of one request behind the page: " .. confirm:gsub("\n", " / "))
S.shot("confirm")
if has("^Generate$") then
    sent = {}
    S.tap("Generate")
    S.settle(3)
    S.check(#sent == 1 and pagesIn(sent[1]) == "1 2 3 4 5 6 7 8 9",
        "one request with the pages up to the reader's place: " .. (sent[1] and pagesIn(sent[1]) or "none"))
    local before = ActionCache.get(pdf, "xray")
    S.check(before and before.result:find("Old Keeper", 1, true) ~= nil, "the X-Ray that is there stays until the new one has arrived")
    waiting(true, xray("New Keeper"), nil, nil, {})
    S.settle(4)
    local live = ActionCache.get(pdf, "xray")
    S.check(live and live.result:find("New Keeper", 1, true) ~= nil
            and math.abs((tonumber(live.progress_decimal) or 0) - 9 / 13) < 0.01 and live.progress_page == 9,
        string.format("the new one is saved and opens (%.2f, page %s)", tonumber(live and live.progress_decimal) or -1,
            tostring(live and live.progress_page)))
    S.check(XrayAuto.ladderBuild() == nil and XrayAuto.lastLadderStop(pdf) == nil, "and the build is over, nothing left to resume")
    local versions = ActionCache.getXrayCheckpoints and ActionCache.getXrayCheckpoints(pdf) or {}
    local kept = false
    for _i, v in ipairs(versions) do if tostring(v.result):find("Old Keeper", 1, true) then kept = true end end
    S.check(kept, "the one before is under All versions")
end
S.closeAll()
-- one that fails: what the notice says, and Resume asks for the same one request again
goTo(11)
S.plugin:executeBookLevelAction("xray", nil, nil, true)
S.settle()
S.tap("Rebuild…")
S.tap({ "^Up to my current position .*from scratch$" })
S.tap("Rebuild")
S.settle()
if has("^Generate$") then
    S.tap("Generate")
    S.settle(3)
    waiting(false, nil, "Your credit balance is too low to access the API.")
    S.settle(4)
    S.check(title() == "The X-Ray was not generated (account credits or billing).", "a request that fails: " .. title())
    S.shot("failed")
    local live = ActionCache.get(pdf, "xray")
    S.check(live and live.result:find("New Keeper", 1, true) ~= nil, "the X-Ray that is there is untouched")
    S.tap("Resume")
    S.settle()
    S.check(title():find("Generate the X-Ray?", 1, true) == 1, "Resume asks for the one request again: " .. title():match("[^\n]*"))
end
S.closeAll()

-- ── 4. What a request that is too long, or cut, advises ─────────────────────
local CHECKPOINTS = "heckpoints"
local function wordsOf()
    return title():gsub("\n", " / ") .. "  [" .. table.concat(S.texts(), " | ") .. "]"
end
-- the size question of a request behind the page
Constants.LARGE_EXTRACTION_THRESHOLD = 300
S.plugin:executeBookLevelAction("xray", nil, nil, true)
S.settle()
S.tap("Rebuild…")
S.tap({ "^Up to my current position .*from scratch$" })
S.tap("Rebuild")
S.settle()
if has("^Generate$") then
    sent = {}
    S.tap("Generate")
    S.settle(3)
    local asked = wordsOf()
    S.check(#sent == 0 and asked:find("Large text extraction", 1, true) ~= nil and asked:find(CHECKPOINTS, 1, true) ~= nil,
        "a long request asks first, and names checkpoints: " .. asked)
    S.tap("Cancel")
end
S.closeAll()
-- a text the reader's own limit cut, in the window
Constants.LARGE_EXTRACTION_THRESHOLD = 1e9
W.features({ max_pdf_pages = 5 })
sent = {}
S.plugin:executeBookLevelAction("xray", nil, nil, true)
S.settle()
S.tap("Rebuild…")
S.tap("The whole book")
S.tap("Rebuild")
S.settle()
if has("^Rebuild$") then S.tap("Rebuild") S.settle(3) end
do
    local asked = wordsOf()
    S.check(#sent == 0 and asked:find("Max Pages (5)", 1, true) ~= nil, "a cut text says so before it goes")
    S.check(asked:find(CHECKPOINTS, 1, true) ~= nil, "and names checkpoints: " .. asked)
end
S.closeAll()

-- a control: the same on an EPUB
local file = S.makeEpub(S.BOOKS .. "/Tolls", "tolls", "Ferry Tolls, the novel", (function()
    local files = {}
    for n = 1, 6 do
        files[n] = "<h2>Chapter " .. n .. "</h2>" .. ("<p>The keeper wrote the toll down before the boat was made fast, and nobody on the quay asked what it was for.</p>"):rep(30)
    end
    return files
end)())
S.open(file)
W.features({ max_pdf_pages = 2000, max_book_text_chars = 2000 })
goTo(math.floor(S.ui.document.info.number_of_pages * 0.6))
S.plugin:executeBookLevelAction("xray", nil, nil, true)
S.settle()
S.tap("Create X-Ray…")
S.tap("The whole book")
if has("^In one request now") then S.tap({ "^In one request now" }) end
S.tap("Create")
S.settle(3)
do
    local asked = wordsOf()
    S.check(asked:find("Max Text Characters", 1, true) ~= nil and asked:find("Build in checkpoints", 1, true) ~= nil,
        "a control: an EPUB's cut text is asked about in the same way: " .. asked)
end
S.closeAll()
S.finish()
