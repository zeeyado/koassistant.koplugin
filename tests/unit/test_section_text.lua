-- The text of a section is that section's, no more and no less (B956). A heading stands in the
-- middle of a page as often as at its top (a quarter of the headings in 28 EPUBs, half of those in
-- 20 PDFs), and a section was read by whole pages: it began with the end of the one before it and
-- lost its own last lines where the next heading stood under them. Its pages are still whole pages;
-- its text begins at its own heading and ends before the next one (ScopeResolver.section tells
-- where they stand, ContextExtractor:getPageRangeText cuts there).
--
-- A search kept to a section reads that same text (B1071): the last two groups.
--
-- How a heading is found on a printed page is test_fixed_page; which part a pick means is
-- test_section_ends, test_chip_scope and test_chapter_presets.
--
-- Run: lua tests/unit/test_section_text.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
-- (the question about a book's end measures the screen; what stands here goes back at the end)
local had_device = package.loaded["device"]
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }

local TestRunner = require("test_runner"):new()
local ContextExtractor = require("koassistant.request.context_extractor")
local ScopeResolver = require("koassistant.request.scope_resolver")
local Doc = require("paged_text_doc")

print("")
print(string.rep("=", 50))
print("  Unit Tests: the text of a section")
print(string.rep("=", 50))

-- A story: its headings (level, words) and what stands under each
local STORY = {
    { 1, "One", "The lamp was lit before the sea was dark. Nobody had asked who lit it, and nobody would for years." },
    { 1, "Two", "A boat came in with the tide, and three people in it." },
    { 2, "The first of them", "He carried a box and did not say what was in it. He asked for the lamp." },
    { 2, "The second", "She laughed." },
    { 2, "The third", "Of the third there is little to say but that the dog went to him at once and stayed." },
    { 1, "Three", "In the morning the boat was gone. The lamp was out, and there was oil in it still, enough for a week." },
}
local FRONT = "A story of a lamp, told twice. "
local TEXT, PLACES = FRONT, {}
for i, part in ipairs(STORY) do
    PLACES[i] = #TEXT
    TEXT = TEXT .. part[2] .. ". " .. part[3] .. " "
end
-- a heading's own text: up to the next one of its level or above
local function own(i)
    for j = i + 1, #STORY do
        if STORY[j][1] <= STORY[i][1] then return TEXT:sub(PLACES[i] + 1, PLACES[j]) end
    end
    return TEXT:sub(PLACES[i] + 1)
end

-- The story in a layout of about `size` bytes a page, its contents as KOReader keeps them
local function book(size, opts)
    local doc = Doc.new(TEXT, Doc.cuts(TEXT, { 0 }, size), opts)
    local toc = {}
    for i, part in ipairs(STORY) do
        toc[i] = { title = part[2], depth = part[1], xpointer = Doc.pointer(PLACES[i]) }
        toc[i].page = doc:getPageFromXPointer(toc[i].xpointer)
    end
    return doc, toc
end
local function reads(doc, part, place)
    local extractor = ContextExtractor:new({ document = doc, view = { state = {} } }, { enable_book_text_extraction = true })
    return extractor:getPageRangeText(part.start_page, part.end_page,
        { starts_at = part.starts_at, ends_at = part.ends_at, place = place }).text
end
local function section(doc, toc, i)
    return ScopeResolver.section(toc, i, doc.info.number_of_pages)
end

print("\n  [A flowing book]")

TestRunner:test("every section's own text, in every layout", function()
    local mid_page, on_one_page = 0, 0
    for size = 20, 200, 15 do
        local doc, toc = book(size)
        for i = 1, #STORY do
            TestRunner:assertEqual(reads(doc, section(doc, toc, i)), own(i), STORY[i][2] .. " at " .. size)
            if doc:getPageXPointer(toc[i].page) ~= toc[i].xpointer then mid_page = mid_page + 1 end
            if i > 1 and toc[i].page == toc[i - 1].page then on_one_page = on_one_page + 1 end
        end
    end
    TestRunner:assertTrue(mid_page > 20, "headings in the middle of a page were among them: " .. mid_page)
    TestRunner:assertTrue(on_one_page > 5, "and several on one page: " .. on_one_page)
end)

TestRunner:test("the chapters one after the other make the whole text", function()
    for size = 20, 200, 15 do
        local doc, toc = book(size)
        local all = {}
        for i, part in ipairs(STORY) do
            if part[1] == 1 then all[#all + 1] = reads(doc, section(doc, toc, i)) end
        end
        TestRunner:assertEqual(FRONT .. table.concat(all), TEXT, "at " .. size)
    end
end)

TestRunner:test("from one section to another, and from one on to a page", function()
    local doc, toc = book(60)
    local function span(a, b) return ScopeResolver.span(section(doc, toc, a), section(doc, toc, b)) end
    TestRunner:assertEqual(reads(doc, span(1, 2)), own(1) .. own(2), "two chapters")
    TestRunner:assertEqual(reads(doc, span(3, 4)), own(3) .. own(4), "two sections of one")
    local from = section(doc, toc, 2)
    from.end_page, from.ends_at = from.start_page + 1, nil
    local upto = tonumber(doc:getPageXPointer(from.end_page + 1):match("%d+"))
    TestRunner:assertEqual(reads(doc, from), TEXT:sub(PLACES[2] + 1, upto), "to the end of the page, as before")
end)

TestRunner:test("picked by its pages it is those pages whole", function()
    local doc = book(60)
    local function top(page) return tonumber(doc:getPageXPointer(page):match("%d+")) end
    TestRunner:assertEqual(reads(doc, { start_page = 2, end_page = 3 }), TEXT:sub(top(2) + 1, top(4)))
end)

TestRunner:test("what the reader has not reached stays out: the last lines on the next heading's page", function()
    local doc, toc = book(60)
    local two = section(doc, toc, 2)
    TestRunner:assertEqual(two.ends_at.page, two.end_page + 1, "the next heading's page is the one after it")
    local top = tonumber(doc:getPageXPointer(two.end_page + 1):match("%d+"))
    TestRunner:assertTrue(top < PLACES[6], "and holds the section's last lines")
    TestRunner:assertEqual(reads(doc, two, two.end_page), TEXT:sub(PLACES[2] + 1, top), "the reader one page before it")
    TestRunner:assertEqual(reads(doc, two, two.end_page + 1), own(2), "the reader on it")
    TestRunner:assertEqual(reads(doc, two, two.start_page), own(2), "a yes to the unread part leaves no page to stop at")
end)

TestRunner:test("a place the text does not have, or one not after the first: whole pages", function()
    local doc, toc = book(60)
    local function top(page) return tonumber(doc:getPageXPointer(page):match("%d+")) end
    local two = section(doc, toc, 2)
    local from, upto = two.starts_at, two.ends_at
    local first, last = top(two.start_page), top(two.end_page + 1)
    local function with(a, b)
        return reads(doc, { start_page = two.start_page, end_page = two.end_page,
            starts_at = a and { title = "a", page = from.page, xpointer = a ~= true and a or nil },
            ends_at = b and { title = "b", page = upto.page, xpointer = b ~= true and b or nil } })
    end
    TestRunner:assertEqual(with("at:999999", upto.xpointer), TEXT:sub(first + 1, PLACES[6]), "another edition of the file")
    TestRunner:assertEqual(with(from.xpointer, "at:999999"), TEXT:sub(PLACES[2] + 1, last))
    TestRunner:assertEqual(with(true, true), TEXT:sub(first + 1, last), "a heading KOReader has moved has no place")
    TestRunner:assertEqual(with("", ""), TEXT:sub(first + 1, last), "an empty one")
    TestRunner:assertEqual(with(from.xpointer, from.xpointer), TEXT:sub(PLACES[2] + 1, last), "two entries at one place")
    TestRunner:assertEqual(reads(doc, { start_page = two.start_page, end_page = two.end_page,
        starts_at = { title = "a", page = 1, xpointer = Doc.pointer(0) } }), TEXT:sub(first + 1, last), "a heading of another page")
end)

TestRunner:test("the pages KOReader hides stay out", function()
    local doc, toc = book(60)
    local two = section(doc, toc, 2)
    local hidden = two.start_page + 1
    doc.hasHiddenFlows = function() return true end
    doc.getPageFlow = function(_doc, page) return page == hidden and 1 or 0 end
    local function top(page) return tonumber(doc:getPageXPointer(page):match("%d+")) end
    TestRunner:assertEqual(reads(doc, two),
        TEXT:sub(PLACES[2] + 1, top(hidden)) .. "\n" .. TEXT:sub(top(hidden + 1) + 1, PLACES[6]))
end)

print("\n  [A page-based book]")

-- The same story printed: eight words a line, five lines a page, a heading on a line of its own
local function printed()
    local lines, toc = { { "A", "story", "of", "a", "lamp." } }, {}
    for i, part in ipairs(STORY) do
        local title, words = {}, {}
        for word in part[2]:gmatch("%S+") do title[#title + 1] = word end
        lines[#lines + 1] = title
        toc[i] = { title = part[2], depth = part[1], page = math.ceil(#lines / 5) }
        for word in part[3]:gmatch("%S+") do
            if #words == 8 then
                lines[#lines + 1] = words
                words = {}
            end
            words[#words + 1] = word
        end
        lines[#lines + 1] = words
    end
    local doc = { info = { has_pages = true, number_of_pages = math.ceil(#lines / 5) } }
    function doc:getPageText(page)
        local out = {}
        for row = 1, 5 do
            local x, line = 0, {}
            for _i, word in ipairs(lines[(page - 1) * 5 + row] or {}) do
                line[#line + 1] = { word = word, x0 = x, x1 = x + 5 * #word, y0 = row * 12, y1 = row * 12 + 10 }
                x = x + 5 * #word + 3
            end
            if #line > 0 then out[#out + 1] = line end
        end
        return out
    end
    return doc, toc
end
local function flat(text) return (text:gsub("%s+", " ")) end

TestRunner:test("every section's own text there too", function()
    local doc, toc = printed()
    local crowded = 0
    for i, part in ipairs(STORY) do
        local wanted = {}
        for j = i, #STORY do
            if j > i and STORY[j][1] <= part[1] then break end
            wanted[#wanted + 1] = STORY[j][2] .. " " .. STORY[j][3]
        end
        TestRunner:assertEqual(flat(reads(doc, section(doc, toc, i))), table.concat(wanted, " "), part[2])
        if i > 1 and toc[i].page == toc[i - 1].page then crowded = crowded + 1 end
    end
    TestRunner:assertTrue(crowded > 0, "two of them on one page among them")
end)

TestRunner:test("the last lines on a page the reader has not reached stay out there too", function()
    local doc, toc = printed()
    local two = section(doc, toc, 2)
    local whole = flat(reads(doc, two))
    TestRunner:assertEqual(two.ends_at.page, two.end_page + 1)
    local short = flat(reads(doc, two, two.end_page))
    TestRunner:assertTrue(#short < #whole and whole:sub(1, #short) == short, short)
    TestRunner:assertEqual(flat(reads(doc, two, two.end_page + 1)), whole, "the reader on it")
end)

TestRunner:test("a heading that is not printed on its page: the page whole, as before", function()
    local doc, toc = printed()
    local tried = 0
    for i = 1, #STORY do
        local top = doc:getPageText(toc[i].page)[1]
        if top[1].word ~= STORY[i][2]:match("%S+") then
            tried = tried + 1
            local title = toc[i].title
            toc[i].title = "Chapter the unnamed"
            local text = flat(reads(doc, section(doc, toc, i)))
            TestRunner:assertEqual(text:sub(1, #top[1].word + 1), top[1].word .. " ", title .. ": from the page's first word on")
            TestRunner:assertTrue(text:find(STORY[i][3]:sub(-12), 1, true) ~= nil, title .. ": its own text is all there")
            toc[i].title = title
        end
    end
    TestRunner:assertTrue(tried > 1, "headings in the middle of a page: " .. tried)
end)

print("\n  [A search kept to a section reads that same text (B1071)]")

local BookTools = require("koassistant.tools.book_tools")

local function toolsOf(doc, toc, part, place)
    return BookTools:new({ document = doc, view = { state = { page = 1 } }, toc = { toc = toc } }, {
        enable_book_text_extraction = true, reading_scope = "part",
        read_floor = part.start_page, read_ceiling = part.end_page,
        read_starts_at = part.starts_at, read_ends_at = part.ends_at, read_place = place })
end
-- What the tools read, one page after the other
local function pagesOf(tools)
    local out = {}
    for page = tools:getReadFloor(), tools:getReadCeiling() do out[#out + 1] = tools:getPageText(page) end
    return out
end
-- The headings a section has under it, its own first
local function headingsOf(i)
    local out = { STORY[i][2] }
    for j = i + 1, #STORY do
        if STORY[j][1] <= STORY[i][1] then break end
        out[#out + 1] = STORY[j][2]
    end
    return table.concat(out, ", ")
end
local function outlineOf(tools)
    local out = {}
    for _idx, entry in ipairs(tools:getOutline().entries) do out[#out + 1] = entry.title end
    return table.concat(out, ", ")
end

TestRunner:test("page by page it is the section, in every layout, and each line is on its own page", function()
    local after = 0
    for size = 20, 200, 15 do
        local doc, toc = book(size)
        local function top(page)
            local xp = page <= doc.info.number_of_pages and doc:getPageXPointer(page)
            return xp and tonumber(xp:match("%d+")) or #TEXT
        end
        for i = 1, #STORY do
            local part = section(doc, toc, i)
            local tools = toolsOf(doc, toc, part)
            local what = STORY[i][2] .. " at " .. size
            local pages = pagesOf(tools)
            TestRunner:assertEqual(table.concat(pages), own(i), what)
            for k, text in ipairs(pages) do
                local page = part.start_page + k - 1
                TestRunner:assertTrue(TEXT:sub(top(page) + 1, top(page + 1)):find(text, 1, true) ~= nil, what .. ": page " .. page)
            end
            TestRunner:assertEqual(tools:getPagesText(tools:getReadFloor(), tools:getReadCeiling()), own(i), what .. ", in one piece")
            TestRunner:assertEqual(outlineOf(tools), headingsOf(i), what .. ": its contents")
            if tools:getReadCeiling() > part.end_page then after = after + 1 end
        end
    end
    TestRunner:assertTrue(after > 10, "sections whose last lines stand on the next heading's page: " .. after)
end)

TestRunner:test("a word of a neighbour on the same page is not found, the section's last lines are", function()
    local doc, toc = book(120)
    -- "The third" shares its first page with "The second" and its last lines' page with "Three"
    local part = section(doc, toc, 5)
    TestRunner:assertEqual(toc[4].page, toc[5].page, "the one before begins on its first page")
    TestRunner:assertEqual(toc[6].page, part.end_page + 1, "the one after it under its last lines")
    local tools = toolsOf(doc, toc, part)
    local function places(query) return tools:searchBook({ query = query }).queries[1].total_hits end
    TestRunner:assertEqual(places("laughed"), 0, "above its heading")
    TestRunner:assertEqual(places("morning"), 0, "under the next one")
    TestRunner:assertEqual(places("little to say"), 1)
    local text = tools:readAround({ page = part.start_page, before_pages = 2, after_pages = 4 }).text
    TestRunner:assertEqual(text, own(5):gsub("%s+$", ""), "a reading of all its pages")
    -- by its pages alone it was the neighbours' lines too
    local by_pages = toolsOf(doc, toc, { start_page = part.start_page, end_page = part.end_page })
    TestRunner:assertEqual(by_pages:searchBook({ query = "laughed" }).queries[1].total_hits, 1, "a part picked by page numbers is those pages")
end)

TestRunner:test("from one section to another, and from one on to the reader's page", function()
    for size = 20, 200, 15 do
        local doc, toc = book(size)
        for a = 1, #STORY do
            for b = a, #STORY do
                local span = ScopeResolver.span(section(doc, toc, a), section(doc, toc, b))
                local tools = toolsOf(doc, toc, span)
                TestRunner:assertEqual(table.concat(pagesOf(tools)), reads(doc, span), STORY[a][2] .. " to " .. STORY[b][2] .. " at " .. size)
            end
        end
        local from = section(doc, toc, 2)
        from.end_page, from.ends_at = math.min(from.start_page + 1, doc.info.number_of_pages), nil
        TestRunner:assertEqual(table.concat(pagesOf(toolsOf(doc, toc, from))), reads(doc, from), "to a page, at " .. size)
    end
end)

TestRunner:test("the lines on a page the reader has not reached stay out of the search too", function()
    local doc, toc = book(60)
    local two = section(doc, toc, 2)
    local held = toolsOf(doc, toc, two, two.end_page)
    TestRunner:assertEqual(held:getReadCeiling(), two.end_page, "the reader one page before it")
    TestRunner:assertEqual(table.concat(pagesOf(held)), reads(doc, two, two.end_page))
    TestRunner:assertEqual(table.concat(pagesOf(toolsOf(doc, toc, two, two.end_page + 1))), own(2), "the reader on it")
end)

TestRunner:test("how much a page holds is asked of whole pages", function()
    local doc, toc = book(180)
    local part = section(doc, toc, 4)   -- "The second. She laughed.": two lines of one page
    TestRunner:assertEqual(part.start_page, part.end_page)
    TestRunner:assertEqual(toolsOf(doc, toc, part):pageChars(), 200)
end)

TestRunner:test("a page-based book: the same, and a heading that is not printed cuts nothing", function()
    local doc, toc = printed()
    for i = 1, #STORY do
        local part = section(doc, toc, i)
        local tools = toolsOf(doc, toc, part)
        TestRunner:assertEqual(flat(table.concat(pagesOf(tools), "\n")), flat(reads(doc, part)), STORY[i][2])
        TestRunner:assertEqual(outlineOf(tools), headingsOf(i), STORY[i][2] .. ": its contents")
    end
    toc[6].title = "Chapter the unnamed"
    local part = section(doc, toc, 5)
    local tools = toolsOf(doc, toc, part)
    TestRunner:assertEqual(tools:getReadCeiling(), part.end_page, "none of the page after it")
    TestRunner:assertEqual(flat(table.concat(pagesOf(tools), "\n")), flat(reads(doc, part)))
end)

TestRunner:test("the pick itself: what a section's search is told, finds and answers from", function()
    local BookToolRunner = require("koassistant.tools.book_tool_runner")
    local doc, toc = book(120)
    doc.file = "/books/a story.epub"
    local part = section(doc, toc, 5)
    local function gather(features, query)
        local first, bundle, info
        features.is_book_context, features._tool_reading_scope = true, part
        BookToolRunner.gatherForAction({
            question = "Task: Explain",
            query_fn = function(messages, _config, callback)
                local calls = first and { { name = "done", args = {} } } or { { name = "search_book", args = { query = query } } }
                if not first then
                    first = {}
                    for _idx, message in ipairs(messages) do first[#first + 1] = tostring(message.content) end
                    first = table.concat(first, "\n")
                end
                callback(true, { _tool_calls = true, calls = calls, raw_assistant_turn = { role = "model", parts = {} } })
            end,
            config = { provider = "gemini", features = features },
            ui = { document = doc, view = { state = { page = 1 } }, toc = { toc = toc },
                doc_settings = { readSetting = function() end } },
            on_complete = function(b, i) bundle, info = b, i end,
        })
        return first, bundle, info
    end
    local first, bundle, info = gather({ tool_whole_text = false, spoiler_free_chat = false }, "laughed")
    TestRunner:assertTrue(first:find("- Two > The third (pp. ", 1, true) ~= nil, first)
    TestRunner:assertEqual(first:find("The second", 1, true), nil, "the section before it is not listed")
    TestRunner:assertTrue(bundle:find("0 total hit(s)", 1, true) ~= nil, bundle)
    TestRunner:assertEqual(info.trace[1], 'Looked for "laughed" (not found)')
    -- a section short enough goes whole: its own text, no more
    first, bundle, info = gather({ tool_whole_text = "medium", spoiler_free_chat = false }, "laughed")
    TestRunner:assertEqual(first, nil, "no lookups")
    TestRunner:assertEqual(info.whole_text, true)
    TestRunner:assertTrue(bundle:find("[The part of the text the reader chose, in full]\n\nThe third. Of the third", 1, true) == 1, bundle)
    TestRunner:assertEqual(bundle:find("laughed", 1, true) or bundle:find("In the morning", 1, true), nil, bundle)
    -- its last lines stand on the next heading's page: with spoiler protection on, only once the
    -- reader is there, as when the text itself is sent
    local function last_lines(page, consent)
        doc.page = page
        local _first, text = gather({ tool_whole_text = "medium", spoiler_free_chat = true, _spoiler_scope_consent = consent })
        return text:find("at once and stayed.", 1, true) ~= nil
    end
    TestRunner:assertEqual(last_lines(part.end_page), false, "the reader one page before them")
    TestRunner:assertEqual(last_lines(part.end_page + 1), true, "on that page")
    TestRunner:assertEqual(last_lines(1, true), true, "a yes to the unread part")
end)

print("\n  [Whoever makes a part out of a section hands its headings on]")

TestRunner:test("no table takes a part's first page alone", function()
    local missing, seen = {}, 0
    for _i, name in ipairs({ "main.lua", "koassistant/ui/dialogs.lua", "koassistant/ui/book_part.lua" }) do
        local lines = {}
        for line in io.lines(PLUGIN_DIR .. "/" .. name) do lines[#lines + 1] = line end
        for n, line in ipairs(lines) do
            if line:find("[^_%w]start_page = [%w_%.]+%.start_page") then
                seen = seen + 1
                local near = table.concat(lines, "\n", math.max(1, n - 2), math.min(#lines, n + 7))
                if not near:find("starts_at", 1, true) and not near:find("(pages alone", 1, true) then
                    missing[#missing + 1] = name .. ":" .. n
                end
            end
        end
    end
    TestRunner:assertTrue(seen > 10, "the tables are still written this way: " .. seen)
    TestRunner:assertEqual(table.concat(missing, ", "), "",
        "hand starts_at (and ends_at) on, or say \"(pages alone: why)\" beside it")
end)

package.loaded["device"] = had_device

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
