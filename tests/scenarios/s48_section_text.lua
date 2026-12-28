--[[
A section's own text, at every door that takes one (B956).

A heading stands in the middle of a page as often as at its top. A section was read by whole pages:
it brought the end of the one before it along and lost its own last lines where the next heading
stood on the page after. Now its text begins at its own heading and ends above the next one. One
report, made twice (a PDF with running heads, page numbers and a page with three headings; an EPUB
with the same words), and each request read for the lines it carries:

  1. A Section X-Ray, of one section and of a range.
  2. The scope popup: a section, a range, from a section on, the chapter and the chapter so far.
  3. Two sections of one page: each has its own saved answer and its own summary.
  4. A passage's action, and the quiz at a chapter's end.
  5. The Scope chip of a chat, with spoiler protection off and on.
  6. Search the text, kept to a section: what it finds, reads and lists is that section's; its
     window says each lookup in plain words (B1070, B1071).
  7. The EPUB in a larger font: the saved sections are where they were, and their text is the same.

Which part a pick means, and the cut itself line by line: tests/unit/test_section_ends.lua,
test_section_text.lua, test_fixed_page.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ActionCache = require("koassistant.artifacts.action_cache")
local ContextExtractor = require("koassistant.request.context_extractor")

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
-- (a search on the way to the answer: its requests go to the script of part 6)
local searching
local queryWith = require("koassistant.tools.book_tool_runner").queryWith
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, cfg, callback, ...)
    if cfg.features._tool_task then return queryWith(searching, messages, cfg, callback, ...) end
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = table.concat(text, "\n")
    waiting = callback
    if type(cfg._register_cancel) == "function" then
        cfg._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
    end
end
local function answer(text)
    waiting(true, text, nil, nil, {})
    S.settle(4)
end
local XRAY = '{"type":"nonfiction","key_figures":[{"name":"Toll Keeper","role":"Keeper","description":"Writes the tolls down."}],'
    .. '"locations":[],"core_concepts":[],"arguments":[],"terminology":[],"argument_development":[],'
    .. '"current_position":{"summary":"The tolls are counted."}}'

-- ── The report ──────────────────────────────────────────────────────────────
-- its headings: title, level, how many lines stand under it, the word they begin with
local REPORT = {
    { "1 Setting", 1, 11, "Setting" },
    { "2 Method", 1, 2, "Method" },
    { "2.1 People", 2, 2, "People" },
    { "2.2 Tools", 2, 2, "Tools" },
    { "2.3 Steps", 2, 12, "Steps" },
    { "3 Results", 1, 33, "Results" },
    { "4 Closing", 1, 6, "Closing" },
}
local ROWS = 10 -- lines a page of the PDF holds
local lines, toc, places, html = {}, {}, {}, {}
for i, part in ipairs(REPORT) do
    lines[#lines + 1] = part[1]
    toc[i] = { part[1], math.ceil(#lines / ROWS), part[2] }
    places[i] = { part[1], "h" .. i, part[2] }
    html[#html + 1] = string.format('<h3 id="h%d">%s</h3>', i, part[1])
    for n = 1, part[3] do
        lines[#lines + 1] = string.format("%s line %d: the keeper wrote the toll down.", part[4], n)
        html[#html + 1] = "<p>" .. lines[#lines] .. "</p>"
    end
end
local pages = {}
for n = 1, math.ceil(#lines / ROWS) do
    pages[n] = { { "3 Results of the ferry tolls", y = 575 } }
    for row = 1, ROWS do
        local line = lines[(n - 1) * ROWS + row]
        if line then pages[n][#pages[n] + 1] = { line, y = 540 - row * 30 } end
    end
    pages[n][#pages[n] + 1] = { tostring(n), y = 30, x = 205 }
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/toll_report.pdf", { title = "Toll Report", author = "A. Fixture", pages = pages, toc = toc })
local epub = S.makeEpub(S.BOOKS .. "/Report", "toll_report", "Toll Report", { table.concat(html, "\n") }, places)

-- Which of the report's lines a text holds: "Method 1-2, People 1-2"
local function holds(text)
    local out, at = {}, nil
    for word, n in tostring(text):gmatch("(%u%l+) line (%d+): the keeper") do
        n = tonumber(n)
        if at and at.word == word and n == at.last + 1 then
            at.last = n
        else
            at = { word = word, first = n, last = n }
            out[#out + 1] = at
        end
    end
    for i, run in ipairs(out) do out[i] = string.format("%s %d-%d", run.word, run.first, run.last) end
    return #out > 0 and table.concat(out, ", ") or "nothing"
end

-- ── What is on the screen ───────────────────────────────────────────────────
local function list(w) return table.concat(S.texts(w), " | ") end
local function shows(text)
    for _i, t in ipairs(S.texts()) do if t == text then return true end end
    return false
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if t:find(pattern) then return t end end
end
local function nameBox()
    for i = #S.UIManager._window_stack, 1, -1 do
        local w = S.UIManager._window_stack[i].widget
        if w.getInputText then return w end
    end
end
-- the list of sections: a tap on its row
local function pick(title)
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return nil end
        if w.item_table and w.onMenuSelect then return w end
        for i = 1, #w do
            local m = find(w[i], depth + 1)
            if m then return m end
        end
    end
    -- (chapters are folded up at first: the row's own item in the list behind it)
    local menu = assert(find(S.top(), 0), "no list of sections: " .. list())
    for _i, chapter in ipairs(menu.item_table) do
        if chapter.text == title then
            menu:onMenuSelect(chapter)
            S.settle()
            return
        end
    end
    for _i, chapter in ipairs(menu.item_table) do
        if title:sub(1, 2) == chapter.text:sub(1, 1) .. "." then
            menu:onMenuSelect(chapter, { x = 0.1 })
            S.settle()
            return pick(title)
        end
    end
    error("no section " .. title)
end
local function goTo(page)
    S.closeAll()
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
end
local function lastPage() return S.ui.document.info.number_of_pages end
local function pageOf(title)
    for _i, entry in ipairs(S.ui.toc.toc) do if entry.title == title then return entry.page end end
end
-- the request a run sends, as the report's lines in it; its questions answered with yes
local function run(start)
    sent = {}
    start()
    S.settle(3)
    if #sent == 0 and shows("Continue") then
        S.tap("Continue")
        S.settle(3)
    end
    return #sent == 1 and holds(sent[1]) or #sent .. " requests: " .. list()
end

-- ── Every door, on one of the two books ─────────────────────────────────────
local function doors(what)
    local function check(got, wanted, door) S.check(got == wanted, what .. ", " .. door .. ": " .. got) end

    -- 1. Section X-Rays
    goTo(lastPage())
    S.plugin:executeBookLevelAction("xray")
    S.settle()
    S.tap({ "^Section X%-Rays" })
    S.tap("Generate Section X-Ray…")
    if what == "PDF" then S.shot("sections") end
    pick("2.1 People")
    check(run(function() S.tap("Generate", nameBox()) end), "People 1-2", "a Section X-Ray of the second of three on a page")
    S.check(sent[1]:find("2.1 People", 1, true) ~= nil and not sent[1]:find("2.2 Tools", 1, true), what .. ": with its heading, not the next one")
    answer(XRAY)
    S.closeAll()
    S.plugin:executeBookLevelAction("xray")
    S.settle()
    S.tap({ "^Section X%-Rays" })
    S.tap("Generate for a section range…")
    pick("2 Method")
    pick("3 Results")
    check(run(function() S.tap("Generate", nameBox()) end),
        "Method 1-2, People 1-2, Tools 1-2, Steps 1-12, Results 1-33", "a range of two chapters")
    answer(XRAY)
    S.closeAll()

    -- 2. The scope popup
    local function popup(id)
        S.closeAll()
        S.plugin:executeBookLevelAction(id)
        S.settle()
        if row("^New ") then S.tap({ "^New " }) end  -- (one is saved: the list of what there is comes first)
    end
    popup("key_arguments")
    S.tap("Pick section…")
    pick("2.3 Steps")
    S.tap("Confirm", nameBox())
    check(run(function() S.tap("Run") end), "Steps 1-12", "Pick section…, its last lines on the next page")
    answer("Argued.")
    popup("key_arguments")
    S.tap("Pick section range…")
    pick("2.2 Tools")
    pick("2.3 Steps")
    check(run(function() S.tap("Run") end), "Tools 1-2, Steps 1-12", "Pick section range…")
    answer("Argued.")
    popup("key_arguments")
    S.tap({ "^From section…" })
    pick("3 Results")
    check(run(function() S.tap("Run") end), "Results 1-33, Closing 1-6", "From section…, to the last page")
    answer("Argued.")
    goTo(pageOf("4 Closing"))
    popup("quiz")
    S.tap("Current chapter")
    -- (the reader's quiz level is the second one: the chapter they are in is the last heading so far)
    check(run(function() S.tap("Run") end), "Closing 1-6", "the quiz on the current chapter")
    waiting(false, nil, "stopped")
    S.settle()
    goTo(pageOf("3 Results") + 1)
    popup("quiz")
    S.tap("Current chapter so far")
    local so_far = run(function() S.tap("Run") end)
    S.check(so_far:find("^Results 1%-%d+$") ~= nil and so_far ~= "Results 1-33", what .. ", the chapter so far: " .. so_far)
    waiting(false, nil, "stopped")
    S.settle()

    -- 3. Two sections of one page, their answers and their summaries
    goTo(lastPage())
    for _i, title in ipairs({ "2.1 People", "2.2 Tools" }) do
        popup("discussion_questions")
        S.tap("Pick section…")
        pick(title)
        S.tap("Confirm", nameBox())
        S.check(shows("Run"), what .. ", " .. title .. ": no question about the other one's answer: " .. list())
        check(run(function() S.tap("Run") end), title:match("%u%l+") .. " 1-2", "Discussion Questions on " .. title)
        answer("Questions on " .. title)
    end
    S.check(#ActionCache.getSections(S.ui.document.file, ActionCache.SECTION_PREFIXES.discussion_questions) == 2,
        what .. ": both answers are kept")
    popup("discussion_questions")
    S.tap("Pick section…")
    pick("2.1 People")
    nameBox():setInputText("The people")
    S.tap("Confirm", nameBox())
    S.check(tostring(S.top().title):find('already exists: "', 1, true) ~= nil and tostring(S.top().title):find("2.1 People", 1, true) ~= nil,
        what .. ": the same section under another name is asked about: " .. tostring(S.top().title))
    S.closeAll()
    popup("discussion_questions")
    S.tap("Pick section…")
    pick("2.1 People")
    S.tap("Confirm", nameBox())
    S.tap("Replace")
    S.tap({ "^Generate section summary" })
    check(run(function() S.tap("Run") end), "People 1-2", "a section's summary is made from its own text")
    answer("SUMMARY OF THE PEOPLE")
    S.settle(4)
    S.check(#sent == 2 and sent[2]:find("SUMMARY OF THE PEOPLE", 1, true) ~= nil and holds(sent[2]) == "nothing",
        what .. ": and the action goes on with it: " .. #sent .. ", " .. holds(sent[2]))
    answer("Questions from the summary")
    popup("discussion_questions")
    S.tap("Pick section…")
    pick("2.2 Tools")
    S.tap("Confirm", nameBox())
    S.tap("Replace")
    S.check(row("^Generate section summary") ~= nil and not row("^Use section summary"),
        what .. ": it is no summary of the section beside it: " .. list())
    S.closeAll()
end

local function chatDoors(what)
    local function check(got, wanted, door) S.check(got == wanted, what .. ", " .. door .. ": " .. got) end
    -- 4. A chapter's end
    goTo(pageOf("3 Results"))
    for i, entry in ipairs(S.ui.toc.toc) do
        if entry.title == "2.3 Steps" then
            check(run(function() S.plugin:_runChapterQuiz(i) end), "Steps 1-12", "the quiz a chapter ends with")
            waiting(false, nil, "stopped")
            S.settle()
        end
    end
    S.closeAll()

    -- 5. The Scope chip
    local function chat(row, picks)
        S.closeAll()
        S.plugin:onKOAssistantBookChat()
        S.settle()
        S.tap({ "^Scope" })
        S.tap(row)
        for _i, title in ipairs(picks or {}) do pick(title) end
        nameBox():setInputText("What was the toll?")
        return run(function() S.tap("Send") end)
    end
    goTo(lastPage())
    check(chat("○ Choose section…", { "2.2 Tools" }), "Tools 1-2", "the chat, Choose section…")
    check(chat("○ Pick section range…", { "2 Method", "2.2 Tools" }), "Method 1-2, People 1-2, Tools 1-2",
        "a range from a chapter to one of its own sections")
    check(chat("○ From section… (to current position)", { "4 Closing" }), "Closing 1-6", "from a section on")
    check(chat("○ Current chapter"), "Closing 1-6", "the current chapter")
    -- under protection the lines on a page the reader has not reached stay out
    W.features({ spoiler_free_chat = true })
    local steps, results = pageOf("2.3 Steps"), pageOf("3 Results")
    goTo(results - 1)
    local short = chat("○ Choose section…", { "2.3 Steps" })
    S.check(results - 1 >= steps and short:find("^Steps 1%-%d+$") ~= nil and short ~= "Steps 1-12",
        what .. ", protected, one page before its last lines: " .. short)
    goTo(results)
    check(chat("○ Choose section…", { "2.3 Steps" }), "Steps 1-12", "protected, on that page")
    W.features({ spoiler_free_chat = false })
    S.closeAll()
end

-- A passage's action: a long press on a line's first word, a drag to its last, the finger off
local function passageDoor(what)
    goTo(lastPage())
    local page = S.ui.view.state.page
    local line = S.ui.document:getTextBoxes(page)[3]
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
    S.tap({ "^Chat/Action" })
    S.tap({ "^Explain in Context" })
    S.tap("Pick section…")
    pick("2.1 People")
    S.tap({ "Send the text" }) -- (the popup opens on the search: the next door)
    local got = run(function() S.tap("Run") end)
    S.check(got:find("People 1-2", 1, true) ~= nil and not got:find("Method", 1, true) and not got:find("Tools", 1, true),
        what .. ", a passage with one section beside it: " .. got)
    S.closeAll()
end

-- 6. The search, both ways: on the way to the answer, and before it (what the models get that
-- cannot do the first; here by the one switch). The model is this script: what it asks for in
-- each round; the round after the last one it is held at, for a look at what it was told
local Runner = require("koassistant.tools.book_tool_runner")
local gather, rounds, round, held, asked, told = Runner.gatherForAction, {}, 0, nil, nil, {}
searching = function(messages, config, callback)
    round = round + 1
    if round == 1 then asked = messages end
    local lookups = config._lookups and config._lookups()
    if lookups and not lookups.window then -- (the window of the answer, told of each lookup)
        lookups.window = { lookedUp = function(line) told[#told + 1] = line end, close = function() end }
    end
    if rounds[round] then
        callback(true, { _tool_calls = true, calls = rounds[round],
            raw_assistant_turn = { role = "assistant", content = {} } })
    else
        held = callback
    end
end
Runner.gatherForAction = function(params)
    params.query_fn = searching
    return gather(params)
end
local function searchDoor(what)
    -- a passage of the last page, whatever it is
    local function popup(title)
        goTo(lastPage())
        if S.ui.document.info.has_pages then
            local page = S.ui.view.state.page
            local line = S.ui.document:getTextBoxes(page)[3]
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
        else
            W.select(0, 6)
            W.highlightMenu()
        end
        S.tap({ "^Chat/Action" })
        S.tap({ "^Explain in Context" })
        S.tap("Pick section…")
        pick(title)
        sent, round, held, asked, told = {}, 0, nil, nil, {}
        S.tap("Run")
    end
    -- the words the report's lines in a text begin with: "People", "Method, People"
    local function whose(text)
        local out, seen = {}, {}
        for word in tostring(text):gmatch("(%u%l+) line %d+: the keeper") do
            if not seen[word] then
                seen[word] = true
                out[#out + 1] = word
            end
        end
        return #out > 0 and table.concat(out, ", ") or "nothing"
    end
    -- the passage itself stands in the request too: what the search brought is the rest
    local function found()
        local text = sent[1] or ""
        local from = text:find("search_text:", 1, true) or text:find("[The part of the text", 1, true)
        return from and text:sub(from) or ""
    end

    W.features({ tool_whole_text = "off" })
    local CASES = { -- (two words: a heading and the running head have the first one alone)
        { "2.1 People", "People", 2, { "Method line", "People line", "Tools line" } },
        { "2.3 Steps", "Steps", 12, { "Tools line", "Steps line", "Results line" } },
    }
    local function script(title, queries)
        rounds = {
            { { id = "a", name = "search_text", args = { queries = queries, max_hits = 40 } }, { id = "b", name = "toc", args = {} } },
            { { id = "c", name = "read_around", args = { page = pageOf(title), before_pages = 4, after_pages = 4 } } },
        }
    end
    -- what a window shows of it: a line for each lookup, in plain words
    local function shows(window, case)
        local count, queries = case[3], case[4]
        -- (of what stands outside the section one word is in it, and the line says so)
        local places = count .. " places, p. "
        S.check(window:find('Looked for "' .. queries[1] .. '" (only "line": ' .. places, 1, true) ~= nil
            and window:find('"' .. queries[2] .. '" (' .. places, 1, true) ~= nil
            and window:find('"' .. queries[3] .. '" (only "line": ' .. places, 1, true) ~= nil,
            what .. ", its window: " .. window:gsub("%s+", " "))
        S.check(window:find("Looked at the table of contents", 1, true) ~= nil and window:find("• Read page", 1, true) ~= nil,
            what .. ": and the two other lookups")
        S.check(not window:find("search_text", 1, true) and not window:find("read_around", 1, true) and not window:find("toc:", 1, true),
            what .. ": no code words")
    end

    -- On the way to the answer: what was found is told in the conversation itself
    for _i, case in ipairs(CASES) do
        local title, word, count = case[1], case[2], case[3]
        script(title, case[4])
        popup(title)
        S.check(S.waitFor(function() return held ~= nil end, 20), what .. ", " .. title .. " searched on the way to the answer: two rounds")
        shows("• " .. table.concat(told, "\n• "), case)
        local results = {}
        for _j, message in ipairs(asked or {}) do
            for _k, block in ipairs(type(message.content) == "table" and message.content or {}) do
                if block.type == "tool_result" then results[#results + 1] = tostring(block.content) end
            end
        end
        local text = table.concat(results, "\n")
        S.check(#results == 3 and whose(text) == word, what .. ", " .. #results .. " results with lines of: " .. whose(text))
        S.check(text:find(word .. " line " .. count .. ":", 1, true) ~= nil, what .. ": its last line among them")
        local titles = {}
        for name in text:gmatch('"title"%s*:%s*"([^"]*)"') do titles[#titles + 1] = name end
        S.check(#titles == 1 and titles[1] == title, what .. ": the contents name that section alone: " .. table.concat(titles, ", "))
        held(false, nil, "stopped")
        S.settle()
        S.closeAll()
    end

    Runner.ONE_CONVERSATION = false
    for _i, case in ipairs(CASES) do
        local title, word, count, queries = case[1], case[2], case[3], case[4]
        script(title, queries)
        popup(title)
        S.check(S.waitFor(function() return held ~= nil end, 20), what .. ", " .. title .. " searched before the answer: two rounds")
        local box = nameBox()
        shows(box and box:getInputText() or list(), case)
        if _i == 2 then S.shot("search_window_" .. what:gsub("%W", "")) end
        held(true, { _tool_calls = true, calls = { { id = "d", name = "done", args = {} } },
            raw_assistant_turn = { role = "assistant", content = {} } })
        S.waitFor(function() return #sent > 0 end, 10)
        local text = found()
        S.check(whose(text) == word, what .. ", the search in " .. title .. " brought lines of: " .. whose(text))
        S.check(text:find(word .. " line " .. count .. ":", 1, true) ~= nil, what .. ": its last line among them")
        local neighbours = title == "2.1 People" and { "2.2 Tools", "2.3 Steps" } or { "2.2 Tools", "3 Results" }
        S.check(text:find(title .. " (pp. ", 1, true) ~= nil and not text:find(neighbours[1] .. " (pp. ", 1, true)
            and not text:find(neighbours[2] .. " (pp. ", 1, true), what .. ": the contents name that section alone")
        waiting(false, nil, "stopped")
        S.settle()
        S.closeAll()
    end
    Runner.ONE_CONVERSATION = true

    -- as shipped a text this short goes whole: the section's own, no lookups
    W.features({ tool_whole_text = "medium" })
    rounds = {}
    popup("2.1 People")
    S.waitFor(function() return #sent > 0 end, 10)
    S.check(asked == nil and holds(found()) == "People 1-2", what .. ", read whole instead of searched: " .. holds(found()))
    waiting(false, nil, "stopped")
    S.settle()
    S.closeAll()
end

local function setUp(book)
    S.open(book)
    W.features({ enable_book_text_extraction = true, spoiler_free_chat = false })
    S.ui.toc:fillToc()
    local where = {}
    for i, entry in ipairs(S.ui.toc.toc) do where[i] = entry.title .. " p" .. entry.page end
    S.note(table.concat(where, ", ") .. "; " .. lastPage() .. " pages")
    S.check(#S.ui.toc.toc == #REPORT, "(all its headings are in KOReader's contents)")
end

setUp(pdf)
S.check(pageOf("2 Method") == pageOf("2.2 Tools") and pageOf("2.3 Steps") < pageOf("3 Results"), "(three headings on one page)")
doors("PDF")
passageDoor("PDF")
searchDoor("PDF")
chatDoors("PDF")

setUp(epub)
-- (letters as large as it takes for 2.3 Steps to run over the end of a page, on any screen)
for size = 26, 38, 2 do
    S.ui:handleEvent(Event:new("SetFontSize", size))
    S.settle(4)
    S.ui.toc:fillToc()
    if pageOf("2.3 Steps") < pageOf("3 Results") then break end
end
do
    local mid = 0
    for _i, entry in ipairs(S.ui.toc.toc) do
        if S.ui.document:compareXPointers(S.ui.document:getPageXPointer(entry.page), entry.xpointer) == 1 then mid = mid + 1 end
    end
    S.check(mid >= 3, "(headings in the middle of a page: " .. mid .. " of " .. #S.ui.toc.toc .. ")")
end
doors("EPUB")
searchDoor("EPUB")
chatDoors("EPUB")

-- 7. Another font size: the saved sections, and the same text
do
    local tools
    for _i, sec in ipairs(ActionCache.getSections(epub, ActionCache.SECTION_PREFIXES.discussion_questions)) do
        if sec.label:find("Tools", 1, true) then tools = sec end
    end
    local before = lastPage()
    S.closeAll()
    S.ui:handleEvent(Event:new("SetFontSize", 40))
    S.settle(4)
    S.ui.toc:fillToc()
    local first, last = ActionCache.getSectionPageRange(tools.data, S.ui.document)
    S.note(string.format("%d pages, then %d; %s: pp %s-%s", before, lastPage(), tools.label, tostring(first), tostring(last)))
    S.check(lastPage() > before and first == pageOf("2.2 Tools") and last >= first, "a saved section is where its heading is")
    S.check(ActionCache.findBestSectionForScope(epub, S.ui.document, ActionCache.SECTION_PREFIXES.discussion_questions,
        require("koassistant.request.scope_resolver").section(S.ui.toc.toc, 4, lastPage()),
        { exact = true, contents = ContextExtractor.contents(S.ui) }) ~= nil, "and is known as that section's")
end
searchDoor("EPUB, larger")
chatDoors("EPUB, larger")
S.finish()
