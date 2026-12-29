--[[
A text that is read for an answer says which page it is on (B1132; page_marks.lua).

"[p. 132]" stands in the request where page 132 begins, and one line before the text asks for the page of
what is quoted. One story, made three times: a PDF whose printed numbers go from 131 on (a chapter's first
page has none, the running title and the numbers themselves are not in the text), an EPUB with its
publisher's page numbers, and one without any, which KOReader can number itself. Each walked with the
reader's taps, and the request read as it goes out:

  1. Key Arguments on the whole of it: every page has its own number, before its first word; without the
     numbers the text is the document's, byte for byte; the line stands before it once.
  2. Key Arguments on one chapter: its pages have the same numbers, and its name comes without KOReader's
     own count of them.
  3. A typed message that takes the chapter along (Scope).
  4. A quiz, an X-Ray and a page to translate have no page numbers.
  5. An EPUB's numbers are the same in another font size, and the reader is where they were.
  6. The EPUB without any: its chapters, with the same rule for them; once KOReader numbers its pages
     itself, those numbers, each where KOReader has it.
  7. In each of them Text Search looks for every paragraph, as it does for a chat (a process of its own reads
     the pages; both ways it can search): what it found goes by the same page, or chapter, as in the text sent
     whole, and so does what it reads there.

What a page is called, page by page: tests/unit/test_page_marks.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ChapterMarks = require("koassistant.request.chapter_marks")
local ContextExtractor = require("koassistant.request.context_extractor")
local PageMarks = require("koassistant.request.page_marks")
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_web_search = false,
    enable_streaming = false, enable_emoji_icons = false, enable_emoji_panel_icons = false,
    enable_data_access_indicators = false, _emoji_font_offered = true })

-- The network counts as there, and a request ends at the last step before the wire
local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent = {}
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, _cfg, callback)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = table.concat(text, "\n")
    UIManager:nextTick(function() callback(false, nil, "stopped") end)
end

-- ── The story ───────────────────────────────────────────────────────────────
local CHAPTERS = { { "The Ferry", 44 }, { "The Quay", 40 }, { "The Flood", 44 } }
local lines, toc, places, html, anchors = {}, {}, {}, {}, {}
local ROWS, FIRST = 30, 131 -- lines a page of the PDF holds, the number its first page would have
local function set(text) -- printed in lines of 56 letters
    local row = ""
    for word in text:gmatch("%S+") do
        if #row + 1 + #word > 56 then lines[#lines + 1], row = row, "" end
        row = row == "" and word or row .. " " .. word
    end
    lines[#lines + 1] = row
end
local letters = PagedBooks.inLetters
local begins = {} -- a chapter's first page in the PDF
local heading_on = {} -- the number of the EPUB's page a chapter begins on, somewhere down on it
for i, chapter in ipairs(CHAPTERS) do
    -- (a chapter begins on a page of its own)
    while #lines % ROWS ~= 0 do lines[#lines + 1] = false end
    begins[i] = #lines / ROWS + 1
    toc[i] = { chapter[1], begins[i] }
    places[i] = { chapter[1], "h" .. i }
    lines[#lines + 1] = chapter[1]
    html[#html + 1] = string.format('<h3 id="h%d">%s</h3>', i, chapter[1])
    heading_on[chapter[1]] = anchors[#anchors] and anchors[#anchors][1]
    for n = 1, chapter[2] do
        -- a page of the EPUB's print begins in the middle of every fifth paragraph, with a word of its own
        local page, word = nil, "fast"
        if n % 5 == 3 then
            page = #anchors + 12
            word = "fast" .. letters(page)
            anchors[#anchors + 1] = { tostring(page), "p" .. page }
        end
        local before = string.format("Tale %s line %s. The keeper of the ferry wrote the toll down before the boat was made ",
            letters(i), letters(n))
        -- (no two paragraphs end alike: a row that is the same on top of page after page is a running title)
        local after = word .. ", and nobody on the quay asked" .. (" him again"):rep(n % 4)
            .. " what it was for until the lamp of " .. letters(i) .. "x" .. letters(n) .. " was out."
        html[#html + 1] = "<p>" .. before .. (page and '<a id="p' .. page .. '"></a>' or "") .. after .. "</p>"
        set(before .. after)
    end
end
local pages, first_words, is_first = {}, {}, {}
for _i, page in ipairs(begins) do is_first[page] = true end
for n = 1, math.ceil(#lines / ROWS) do
    pages[n] = { { "A running title", y = 575 } }
    for row = 1, ROWS do
        local line = lines[(n - 1) * ROWS + row]
        if line then
            pages[n][#pages[n] + 1] = { line, y = 555 - row * 16 }
            first_words[n] = first_words[n] or line
        end
    end
    if not is_first[n] then pages[n][#pages[n] + 1] = { tostring(n + FIRST - 1), y = 30, x = 200 } end
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/printed.pdf", { title = "The Keeper's Year", author = "A. Fixture", pages = pages, toc = toc })
local joined = { table.concat(html, "\n") }
local with_pages = S.makeEpub(S.BOOKS .. "/With", "publishers", "The Keeper's Pages", joined, places, { pages = anchors })
local without_pages = S.makeEpub(S.BOOKS .. "/Without", "unnumbered", "The Keeper's Chapters", joined, places)

-- ── What a request holds ────────────────────────────────────────────────────
local MARK = "%[p%. ([^%[%]\n]+)%] "
local CONTINUED = "%[[^\n%]]-, continued%]\n"
local function times(text, words)
    local count, from = 0, 1
    while true do
        local at = text:find(words, from, true)
        if not at then return count end
        count, from = count + 1, at + 1
    end
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if type(t) == "string" and t:find(pattern) then return t end end
end
local function extractor() return ContextExtractor:new(S.ui, { enable_book_text_extraction = true }) end
local function goTo(page)
    S.closeAll()
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
    UIManager:forceRePaint()
end
local function goesOut()
    for _i = 1, 3 do
        local yes = #sent == 0 and (row("^Send$") or row("^Continue$") or row("^Generate$") or row("^Build$"))
        if yes then S.tap(yes) S.settle(3) end
    end
end
local function popup(id)
    S.closeAll()
    sent = {}
    S.plugin:executeBookLevelAction(id, nil, nil, true)
    S.settle()
end
local function pageOf(title)
    for _i, entry in ipairs(S.ui.toc.toc) do if entry.title == title then return entry.page end end
end
-- The numbers a request names, each against the words of the page it is of: rightly(name, words after it)
local function numbers(text, rightly)
    local count, wrong = 0, {}
    for name, at in text:gmatch(MARK .. "()") do
        local after = text:sub(at, at + 80)
        count = count + 1
        if not rightly(name, after) then wrong[#wrong + 1] = name .. " before " .. after:sub(1, 30) end
    end
    return count, table.concat(wrong, "; ")
end
-- the PDF's pages by their printed numbers, a chapter's first one by the number after it
local function printed(name, after)
    local words = first_words[(tonumber(name) or 0) - FIRST + 1]
    -- (the running title stays once, on the first page that has it)
    after = after:gsub("^A running title\n", "")
    return words ~= nil and after:sub(1, #words) == words
end
-- the EPUB's by the word that stands there alone; what comes before its first number has none, and a chapter
-- that begins further down on a page says first which one that is
local function publishers(name, after)
    local word = "fast" .. letters(tonumber(name)) .. ","
    return after:sub(1, #word) == word or heading_on[after:match("^[^\n]+")] == name
end

local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
-- the list of chapters: a tap on a row
local function pick(title)
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return nil end
        if w.item_table and w.onMenuSelect then return w end
        for i = 1, #w do
            local m = find(w[i], depth + 1)
            if m then return m end
        end
    end
    local menu = assert(find(S.top(), 0), "no list of chapters")
    for _i, item in ipairs(menu.item_table) do
        if item.text == title then menu:onMenuSelect(item) S.settle() return end
    end
    error("no chapter " .. title)
end

-- What a request says of the pages: the line about them, once and before the text, each number before the
-- words of its page, and nothing else changed in the text (`plain`)
local function check(what, text, plain, rightly, about)
    local ABOUT = about or PageMarks.ABOUT
    local at = text and text:find(ABOUT .. "\n\n", 1, true)
    S.check(at ~= nil and times(text, ABOUT) == 1, what .. ": the line about them, once")
    if not at then return 0 end
    text = text:sub(at + #ABOUT + 2)
    local bare = text:gsub(MARK, ""):gsub(CONTINUED, "")
    S.check(#plain > 3000 and bare:sub(1, #plain) == plain, what .. ": the text without them, byte for byte (" .. #plain .. ")")
    local count, wrong = numbers(text, rightly)
    S.check(wrong == "", what .. ": each before its own page " .. wrong)
    return count
end

-- 7. What Text Search finds: a paragraph's second sentence, by its last words ("the lamp of bxc")
local BookTools = require("koassistant.tools.book_tools")
-- What a text says of the paragraph "Tale b line c.": the last page named before its second sentence
local function placeIn(text, tale)
    text = text:gsub("%s+", " ")
    local bare, named, from = "", {}, 1
    for begin, name, after in text:gmatch("()%[(p%. [^%[%]]+)%] ()") do
        bare = bare .. text:sub(from, begin - 1)
        named[#named + 1] = { at = #bare, name = name }
        from = after
    end
    bare = bare .. text:sub(from)
    -- (what is read of a page can begin with that sentence, its first words from the page before)
    local at, name = select(2, bare:find(tale .. " ", 1, true)) or bare:find("^The keeper") and 0, nil
    for _i, it in ipairs(named) do
        if at and it.at <= at then name = it.name end
    end
    return at and (name or "no page") or "not there"
end
-- The chapter it stands in there: the last one named before it, by its heading or by a line
local function chapterIn(text, tale)
    local best, name = 0, "no chapter"
    local upto = text:find(tale, 1, true) or 40 -- (as above)
    for _i, chapter in ipairs(CHAPTERS) do
        local at = text:sub(1, upto):match(".*()" .. chapter[1])
        if at and at > best then best, name = at, chapter[1] end
    end
    return name
end
local function searched(what, scan_pages)
    local whole = extractor():getFullDocumentText({ marks = "answer" }).text
    local by_page = whole:find(PageMarks.ABOUT, 1, true) ~= nil
    local tools = BookTools:new(S.ui, { enable_book_text_extraction = true, reading_scope = "full", text_places = "answer",
        scan_pages = scan_pages })
    local tales = {}
    for i, chapter in ipairs(CHAPTERS) do
        for n = 1, chapter[2] do
            tales[#tales + 1] = { name = "Tale " .. letters(i) .. " line " .. letters(n) .. ".", last = letters(i) .. "x" .. letters(n), chapter = chapter[1] }
        end
    end
    local looked, read, wrong, told, seconds = 0, 0, {}, 0, os.time()
    for from = 1, #tales, 5 do
        local queries, result = {}, nil
        for k = from, math.min(from + 4, #tales) do queries[#queries + 1] = "the lamp of " .. tales[k].last .. " was out" end
        tools:executeAsync("search_text", { queries = queries }, function(got) result = got end)
        S.waitFor(function() return result ~= nil end, 30)
        if result.how_to_cite then told = told + 1 end
        for q, block in ipairs(result.queries or {}) do
            local tale, hit = tales[from + q - 1], nil
            for _h, it in ipairs(block.results or {}) do
                if it.snippet:find("lamp of " .. tale.last .. " was", 1, true) then hit = hit or it end
            end
            local want = by_page and placeIn(whole, tale.name) or not by_page and tale.chapter
            local is = hit and (hit.cite_as or "no page") or "not found"
            looked = looked + 1
            if is ~= want then
                wrong[#wrong + 1] = tale.name .. " " .. want .. ", found as " .. is
            elseif looked % 6 == 0 then
                local got = tools:execute("read_around", { hit_id = hit.hit_id, before_pages = 0, after_pages = 0 }).text
                local there = by_page and placeIn(got, tale.name) or not by_page and chapterIn(got, tale.name)
                read = read + 1
                if there ~= want then wrong[#wrong + 1] = tale.name .. " " .. want .. ", read as " .. there end
            end
        end
    end
    S.check(looked == #tales and read > 10 and #wrong == 0, what .. ", " .. looked .. " searched and " .. read
        .. " read (" .. os.time() - seconds .. " s): " .. (wrong[1] and #wrong .. " wrong: " .. table.concat(wrong, "; ", 1, math.min(4, #wrong))
            or "each by the name it has in the text sent whole"))
    S.check(told == 1, what .. ": what that is for is said once")
    return tools
end

local function walk(what, of_all, rightly)
    W.features({ enable_book_text_extraction = true, spoiler_free_chat = false })
    S.ui.toc:fillToc()
    local total = S.ui.document.info.number_of_pages
    S.note(what .. ": " .. total .. " pages, " .. #S.ui.toc.toc .. " chapters")
    goTo(pageOf("The Quay") + 1)
    local here = ContextExtractor.currentPage(S.ui)
    local plain = extractor():getFullDocumentText({}).text
    S.check(not plain:find(MARK) and times(plain, "A running title") <= 1, "(" .. what .. ": the text itself has no numbers)")

    -- 1. An action on the whole of it
    popup("key_arguments")
    S.tap("Run")
    S.settle(3)
    goesOut()
    S.check(#sent == 1, what .. ", Key Arguments: one request")
    local count = check(what .. ", the whole text", sent[1], plain, rightly)
    S.check(count == of_all, what .. ": " .. count .. " pages of " .. of_all)
    S.check(sent[1]:find(CONTINUED) ~= nil, what .. ": and now and then which chapter it is")

    -- 2. On one chapter
    popup("key_arguments")
    S.tap("Pick section…")
    pick("The Quay")
    S.tap("Confirm", box())
    S.tap("Run")
    S.settle(3)
    goesOut()
    local first = plain:find("The Quay\n", 1, true)
    local chapter = plain:sub(first, plain:find("\nThe Flood\n", 1, true) - 1)
    S.check(#sent == 1 and sent[1]:find('Text of section "The Quay":\n', 1, true) ~= nil and not sent[1]:find("%(pp? %d"),
        what .. ", one chapter: named, without KOReader's count of its pages")
    count = check(what .. ", one chapter", sent[1], chapter, rightly)
    S.check(count > 2 and count < of_all / 2, what .. ": " .. count .. " pages")
    S.check(not sent[1]:find(CONTINUED), what .. ": and no line says which chapter it is")

    -- 3. A typed message with the chapter
    S.closeAll()
    sent = {}
    S.plugin:onKOAssistantBookChat()
    S.settle()
    S.tap({ "^Scope" }, box())
    S.tap({ "Current chapter$" })
    S.settle()
    box():setInputText("Where does he say what the toll is for?")
    S.tap("Send", box())
    S.settle(3)
    goesOut()
    S.check(#sent == 1 and sent[1]:find("Where does he say what the toll is for?", 1, true) ~= nil, what .. ", a typed message: one request")
    check(what .. ", a typed message", sent[1], chapter, rightly)

    -- 4. Whose text has none
    popup("quiz")
    S.tap("Run")
    S.settle(3)
    goesOut()
    S.check(#sent == 1 and sent[1]:find("Tale b line b", 1, true) ~= nil and not sent[1]:find(MARK) and not sent[1]:find(PageMarks.ABOUT, 1, true),
        what .. ": a quiz has none")
    S.closeAll()
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
    S.tap("Build X-Ray…")
    S.tap({ "^Up to my position" })
    S.tap({ "^In one request now" })
    sent = {}
    S.tap("Build")
    S.settle(3)
    goesOut()
    S.check(#sent == 1 and sent[1]:find("Tale b line b", 1, true) ~= nil and not sent[1]:find(MARK), what .. ": nor has an X-Ray")
    S.closeAll()
    goTo(here)
    local page = extractor():getVisiblePageText().text
    S.check(page:find("Tale", 1, true) ~= nil and not page:find(MARK), what .. ": nor the page in view, which is what is translated")
    return plain
end

-- ── The PDF ─────────────────────────────────────────────────────────────────
S.open(pdf)
-- (a home that starts here shows its privacy notice over the first chat window)
S.plugin:onKOAssistantBookChat()
S.settle()
walk("PDF", #pages, printed)
local tools = searched("PDF")
-- (a page asked for by the number that is printed on it)
local asked = tools:execute("read_around", { page = 140, before_pages = 0, after_pages = 0 })
S.check(asked.page == 10 and asked.text:find("[p. 140] " .. first_words[10], 1, true) ~= nil, "PDF: page 140 is the tenth")

-- ── The EPUB of a publisher who says which page is where ────────────────────
S.open(with_pages)
walk("EPUB", #anchors, publishers)
searched("EPUB, page by page", 400)
searched("EPUB, by KOReader's own search", 0)
-- 5. In another size
local marked = {}
for i, size in ipairs({ 18, 34 }) do
    S.ui:handleEvent(Event:new("SetFontSize", size))
    S.settle(4)
    S.ui.toc:fillToc()
    goTo(pageOf("The Flood") + 1)
    local place = S.ui.document:getXPointer()
    marked[i] = extractor():getFullDocumentText({ marks = "answer" }).text
    S.check(S.ui.document:getXPointer() == place, "font size " .. size .. ": " .. S.ui.document.info.number_of_pages
        .. " pages on the screen, and the reader where they were")
end
S.check(marked[1] == marked[2] and marked[1]:find("[p. 13] fast", 1, true) ~= nil, "the same numbers in both sizes")
searched("EPUB, font size 34", 400)

-- ── One without page numbers, and KOReader's own ────────────────────────────
S.open(without_pages)
W.features({ enable_book_text_extraction = true, spoiler_free_chat = false })
popup("key_arguments")
S.tap("Run")
S.settle(3)
goesOut()
local plain = extractor():getFullDocumentText({}).text
S.check(#sent == 1 and not sent[1]:find(MARK), "no page numbers: none are made up")
check("no page numbers, its chapters", sent[1], plain, function() return true end, ChapterMarks.ABOUT)
S.check(sent[1]:find("[The Flood, continued]\n", 1, true) ~= nil, "no page numbers: the chapter is named")
S.closeAll()
searched("no page numbers", 400)
-- (Stable page numbers in KOReader's menu, for this book)
S.ui.pagemap.chars_per_synthetic_page = 1500
S.ui.document:buildSyntheticPageMap(1500)
S.settle(2)
local document, map = S.ui.document, S.ui.document:getPageMap()
local of = {}
for _i, page in ipairs(map) do of[page.label] = page.xpointer end
popup("key_arguments")
S.tap("Run")
S.settle(3)
goesOut()
local last = ContextExtractor.documentEndXPointer(document, document.info.number_of_pages)
local count = check("KOReader's own numbers", sent[1], plain, function(name, after)
    -- (KOReader begins a page inside a word, more often than not: the number stands before the whole word)
    local there = of[name] and (document:getTextFromXPointers(of[name], last) or ""):match("^%s*(.*)$"):sub(1, 20)
    local found = there and after:find(there, 1, true)
    return found ~= nil and not after:sub(1, found - 1):find("%s")
end)
S.check(count == #map and count > 10, "KOReader's own numbers: " .. count .. " of " .. #map)
S.closeAll()
searched("KOReader's own numbers", 400)
S.finish()
