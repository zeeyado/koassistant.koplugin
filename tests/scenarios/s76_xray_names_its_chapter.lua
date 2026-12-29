--[[
An X-Ray's text says now and then which chapter it is in (B1117; chapter_marks.lua).

The request of an X-Ray holds a line "[Part Two, The Flood, continued]" about every two printed pages
while a chapter goes on, and first of all where the text begins in the middle of one. One story, made
twice: an EPUB whose headings stand in the middle of a page, and a PDF with a running title and page
numbers. Each is walked with the reader's taps, and the request read as it goes out:

  1. A new X-Ray up to the reader's place: every line names the chapter it stands in, and without
     them the text is the book's, word for word.
  2. An update from the middle of a chapter: its first line says which one.
  3. An X-Ray of one section.
  4. Another action's text has them too, with a line before it that asks for the place of what is quoted
     (a PDF's page numbers: s88_page_numbers.lua); a page that is translated has none.
  5. The reader is where they were, and the text is the same in another font size.

The stub's answers name a chapter in the line's own words ("The Ferry, continued"), as a small model may:
what is saved says "The Ferry".

Where the lines go, one by one: tests/unit/test_chapter_marks.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local ContextExtractor = require("koassistant.request.context_extractor")
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_web_search = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    _emoji_font_offered = true })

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

-- ── The story ───────────────────────────────────────────────────────────────
-- its headings: title, depth, how many paragraphs stand under it
local STORY = {
    { "Part One", 1, 0 }, { "The Ferry", 2, 60 }, { "The Quay", 2, 8 },
    { "Part Two", 1, 0 }, { "The Flood", 2, 70 },
}
local NAMES = { [2] = "Part One, The Ferry", [3] = "Part One, The Quay", [5] = "Part Two, The Flood" }
local lines, toc, places, html = {}, {}, {}, {}
local ROWS = 30 -- lines a page of the PDF holds
local function set(text) -- printed in lines of 56 letters
    local row = ""
    for word in text:gmatch("%S+") do
        if #row + 1 + #word > 56 then lines[#lines + 1], row = row, "" end
        row = row == "" and word or row .. " " .. word
    end
    lines[#lines + 1] = row
end
for i, part in ipairs(STORY) do
    toc[i] = { part[1], math.floor(#lines / ROWS) + 1, part[2] }
    places[i] = { part[1], "h" .. i, part[2] }
    lines[#lines + 1] = part[1]
    html[#html + 1] = string.format('<h3 id="h%d">%s</h3>', i, part[1])
    for n = 1, part[3] do
        local text = string.format("Tale %d line %d. The keeper of the ferry wrote the toll down before the boat was made "
            .. "fast, and nobody on the quay asked what it was for until the lamp was out.", i, n)
        html[#html + 1] = "<p>" .. text .. "</p>"
        set(text)
    end
end
local pages = {}
for n = 1, math.ceil(#lines / ROWS) do
    pages[n] = { { "A running title", y = 575 } }
    for row = 1, ROWS do
        local line = lines[(n - 1) * ROWS + row]
        if line then pages[n][#pages[n] + 1] = { line, y = 555 - row * 16 } end
    end
    pages[n][#pages[n] + 1] = { tostring(n), y = 30, x = 205 }
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/keepers_year.pdf", { title = "The Keeper's Year", author = "A. Fixture", pages = pages, toc = toc })
local epub = S.makeEpub(S.BOOKS .. "/Year", "keepers_year", "The Keeper's Year", { table.concat(html, "\n") }, places)

-- ── What a request holds ────────────────────────────────────────────────────
local MARK = "%[([^\n%]]-), continued%]\n"
local function words(text) return (text:gsub("%s+", " ")) end
-- its marks: how many, and the ones that name another chapter than the one they stand in
local function marks(text)
    local count, wrong = 0, {}
    for title, after in text:gmatch(MARK .. "(.-line %d+)%.") do
        count = count + 1
        local tale = tonumber(after:match("Tale (%d+)%s+line %d+$"))
        -- (a text may begin with a chapter's last words: the next heading then stands before the next number)
        local heading = false
        for i, part in ipairs(STORY) do if i > 1 and after:find("\n" .. part[1] .. "\n", 1, true) then heading = true end end
        if not heading and NAMES[tale] ~= title then wrong[#wrong + 1] = title .. " before tale " .. tostring(tale) end
    end
    return count, table.concat(wrong, "; ")
end
local function extractor() return ContextExtractor:new(S.ui, { enable_book_text_extraction = true }) end

-- ── The reader ──────────────────────────────────────────────────────────────
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if type(t) == "string" and t:find(pattern) then return t end end
end
local function goTo(page)
    S.closeAll()
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
    UIManager:forceRePaint()
end
local function popup(id)
    S.closeAll()
    S.plugin:executeBookLevelAction(id, nil, nil, true)
    S.settle()
end
local function goesOut()
    for _i = 1, 3 do
        local yes = #sent == 0 and (row("^Send$") or row("^Continue$") or row("^Generate$") or row("^Build$"))
        if yes then S.tap(yes) S.settle(3) end
    end
end
local XRAY = '{"type":"fiction","characters":[{"name":"The Keeper","identity":"The one who writes the tolls down.",'
    .. '"role":"Keeper","description":"Writes the tolls down.","connections":["The Ferry, continued."]}],"locations":[],'
    .. '"themes":[],"lexicon":[],"timeline":[{"event":"The flood","chapter":"[The Ferry, continued]","significance":"It starts."}],'
    .. '"current_state":{"summary":"The road is flooded."}}'
local UPDATE = '{"current_state":{"summary":"The road is dry."},"new":{"characters":[{"id":2,"name":"The Miller","identity":'
    .. '"The one whose mill stands under water (The Flood, continued).","role":"Miller","description":"Comes for his sacks."}]}}'
local function answer(text)
    local done = waiting
    waiting = nil
    done(true, text, nil, nil, {})
    S.settle(4)
end
-- what a saved result says in the line's own words, and whether it names the chapter at all
local function kept(key, chapter)
    local saved = ActionCache.get(S.ui.document.file, key)
    saved = saved and saved.result or ""
    return saved:find(chapter, 1, true) ~= nil and not saved:find("continued", 1, true)
end
local function pageOf(title)
    for _i, entry in ipairs(S.ui.toc.toc) do if entry.title == title then return entry.page end end
end
local function nameBox()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.getInputText then return w end
    end
end

local function walk(what)
    W.features({ enable_book_text_extraction = true, spoiler_free_chat = true })
    S.ui.toc:fillToc()
    local total = S.ui.document.info.number_of_pages
    local flood = pageOf("The Flood")
    S.note(what .. ": " .. total .. " pages, The Flood begins on " .. flood)
    S.check(#S.ui.toc.toc == #STORY and flood > 5 and total - flood > 5, "(" .. what .. ": its headings are in the contents)")

    -- 1. A new X-Ray, up to a place in the last chapter
    local here = math.floor(flood + (total - flood) * 0.8)
    goTo(here)
    local plain = extractor():getBookText({}).text
    S.check(not plain:find(MARK), "(the text itself has no such line)")
    popup("xray")
    S.tap("Build X-Ray…")
    S.tap({ "^Up to my position" })
    S.tap({ "^In one request now" })
    sent = {}
    S.tap("Build")
    S.settle(3)
    goesOut()
    S.check(#sent == 1, what .. ", a new X-Ray: one request")
    local count, wrong = marks(sent[1])
    S.check(count >= 3 and wrong == "", what .. ": " .. count .. " lines say the chapter, all of them the right one " .. wrong)
    S.check(sent[1]:find("[Part One, The Ferry, continued]", 1, true) ~= nil
        and sent[1]:find("[Part Two, The Flood, continued]", 1, true) ~= nil and not sent[1]:find("The Quay, continued", 1, true),
        what .. ": of the two long chapters, none of the short one")
    S.check(words(sent[1]:gsub(MARK, "")):find(words(plain), 1, true) ~= nil, what .. ": without them it is the text up to here, word for word")
    S.check(select(2, sent[1]:gsub("A running title", "")) <= 1, what .. ": the running title at most once")
    answer(XRAY)
    S.closeAll()
    S.check(kept("xray", "The Ferry"), what .. ": the X-Ray that is saved names the chapter, not the line")
    S.check(ContextExtractor.currentPage(S.ui) == here, what .. ": the reader is on page " .. here .. " as before")

    -- 2. The update: from the middle of that chapter on
    goTo(total)
    popup("xray")
    sent = {}
    S.tap({ "^Update X%-Ray %(to" })
    S.tap("Update")
    S.settle(3)
    goesOut()
    S.check(#sent == 1, what .. ", an update: one request")
    count, wrong = marks(sent[1])
    local first = sent[1]:match(MARK .. "[^\n]*[%w]")
    S.check(count >= 1 and wrong == "" and first == "Part Two, The Flood", what .. ": it says first which chapter it is in: "
        .. tostring(first) .. " " .. wrong)
    local from = sent[1]:find("[Part Two, The Flood, continued]", 1, true)
    S.check(from ~= nil and not sent[1]:sub(1, from - 1):find("Tale %d+ line"), what .. ": before anything else of the text")
    answer(UPDATE)
    S.closeAll()
    S.check(kept("xray", "stands under water (The Flood)."), what .. ": so does the updated one")

    -- 3. A section
    popup("xray")
    S.tap({ "^Section X%-Rays" })
    S.tap("Build Section X-Ray…")
    local menu
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return end
        if w.item_table and w.onMenuSelect then menu = menu or w end
        for i = 1, #w do find(w[i], depth + 1) end
    end
    find(S.top(), 0)
    for _i, item in ipairs(menu.item_table) do
        if item.text == "Part Two" then menu:onMenuSelect(item) S.settle() break end
    end
    sent = {}
    S.tap("Build", nameBox())
    S.settle(3)
    goesOut()
    count, wrong = marks(sent[1] or "")
    S.check(#sent == 1 and count >= 2 and wrong == "" and not sent[1]:find("Tale 2 line", 1, true),
        what .. ", a section's X-Ray: " .. count .. " lines, all right " .. wrong)
    answer(XRAY)
    S.closeAll()
    S.check(kept(ActionCache.SECTION_XRAY_PREFIX .. "Part Two", "The Ferry"), what .. ": and what is saved of it as well")

    -- 4. Another action, and a page to translate
    goTo(here)
    popup("key_arguments")
    sent = {}
    S.tap("Run")
    S.settle(3)
    goesOut()
    local PAGE = "%[p%. %d+%] "
    count, wrong = marks((sent[1] or ""):gsub(PAGE, ""))
    S.check(#sent == 1 and count >= 3 and wrong == "", what .. ", another action: " .. count .. " lines, all right " .. wrong)
    S.check((sent[1]:find(PAGE) ~= nil) == (what == "PDF") and sent[1]:find("a sentence or more that you quote word for word", 1, true) ~= nil,
        what .. ": it is asked to say where a quotation stands, " .. (what == "PDF" and "by its page" or "by its chapter"))
    waiting(false, nil, "stopped")
    S.settle()
    S.closeAll()
    S.check(not extractor():getVisiblePageText().text:find(MARK), what .. ": nor has the page in view")

    -- 5. In another size
    if not S.ui.document.info.has_pages then
        for _i, size in ipairs({ 18, 34 }) do
            S.ui:handleEvent(Event:new("SetFontSize", size))
            S.settle(4)
            S.ui.toc:fillToc()
            goTo(pageOf("The Flood") + 1)
            local place = S.ui.document:getXPointer()
            local got = extractor():getFullDocumentText({ marks = "chapters" }).text
            count, wrong = marks(got)
            S.check(count >= 4 and wrong == "" and (got:gsub(MARK, "")) == extractor():getFullDocumentText({}).text,
                what .. ", font size " .. size .. ": " .. count .. " lines, the text the same byte for byte " .. wrong)
            S.check(S.ui.document:getXPointer() == place, what .. ": and the reader where they were")
        end
    end
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do ActionCache.clear(S.ui.document.file, key) end
end

S.open(epub)
walk("EPUB")
S.open(pdf)
walk("PDF")
S.finish()
