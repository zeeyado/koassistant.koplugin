-- Selecting by hand on a PDF's page keeps to the text (koassistant/ui/page_selection.lua, B1138): what is
-- printed up the margin or in a column of numbers beside the text is none of the words KOReader selects
-- from, but where the finger is on it. Which lines those are is test_page_heads.lua's.
--
-- KOReader is a stand-in here, its rule its own: a finger means the word whose middle is nearest, and a
-- selection is all that stands between two words in the file's order. The real one, on a real file: a
-- scenario (tests/scenarios).
--
-- Run: lua tests/unit/test_page_selection.lua  (or lua tests/run_tests.lua --unit)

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
end
setupPaths()

local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: selecting on a PDF's page keeps to the text")
print(string.rep("=", 50))

local STOOD = { "document/koptinterface", "apps/reader/modules/readerhighlight",
    "koassistant.core.logger", "koassistant.request.fixed_page", "koassistant.ui.page_selection" }
local before = {}
for _i, name in ipairs(STOOD) do before[name] = package.loaded[name] end
local function putBack()
    for _i, name in ipairs(STOOD) do package.loaded[name] = before[name] end
end

-- A page ---------------------------------------------------------------------------------------------

local function boxed(words)
    for _i, w in ipairs(words) do
        words.x0, words.y0 = math.min(words.x0 or w.x0, w.x0), math.min(words.y0 or w.y0, w.y0)
        words.x1, words.y1 = math.max(words.x1 or w.x1, w.x1), math.max(words.y1 or w.y1, w.y1)
    end
    return words
end
-- A printed line: a letter 5 wide, a space 3, the line 10 high
local function line(text, x, y)
    local out = {}
    for word in text:gmatch("%S+") do
        out[#out + 1] = { word = word, x0 = x, x1 = x + 5 * #word, y0 = y, y1 = y + 10 }
        x = x + 5 * #word + 3
    end
    return boxed(out)
end
-- One that runs up the page from y on
local function upward(text, x, y)
    local out = {}
    for word in text:gmatch("%S+") do
        out[#out + 1] = { word = word, x0 = x, x1 = x + 10, y0 = y - 5 * #word, y1 = y }
        y = y - 5 * #word - 3
    end
    return boxed(out)
end

-- A number in letters: no row is another page's, but for its number
local NAMES = { [0] = "ona", "tva", "tresa", "fyra", "fem", "sex", "sju", "otta", "nea", "tea" }
local function inLetters(n) return (tostring(n):gsub("%d", function(d) return NAMES[tonumber(d)] end)) end
-- What a row of a page says
local function said(page, r) return "row " .. inLetters(r) .. " of page " .. inLetters(page) .. " tells of tolls and what the boat costs" end

local STRIP = "ferry-press.example/books 12: 4"
-- Twelve lines of text; between = what stands after the sixth in the file; last = how the page ends
local function rows(page, opts)
    opts = opts or {}
    local lines = {}
    if opts.head then lines[1] = line("THE FERRY BOOK", 40, 20) end
    for r = 1, 12 do
        lines[#lines + 1] = line(r == 12 and opts.last or said(page, r), 40, 40 + r * 20)
        if r == 6 and opts.between then lines[#lines + 1] = opts.between end
    end
    if opts.foot then lines[#lines + 1] = line(tostring(page + 10), 160, 320) end
    if opts.strip then lines[#lines + 1] = upward(STRIP, 345, 280) end
    lines.size = 1000
    return lines
end

-- KOReader ---------------------------------------------------------------------------------------------

local Kopt, Highlight, PageSelection, FixedPage
local pages, features, document, asked, warned
local function start(opts)
    opts = opts or {}
    pages, features, asked, warned = {}, {}, {}, 0
    package.loaded["koassistant.core.logger"] = { dbg = function() end, info = function() end, err = function() end,
        warn = function() warned = warned + 1 end }
    document = { provider = opts.provider or "mupdf", is_reflowable = opts.is_reflowable, configurable = {}, info = { number_of_pages = 12 },
        getPageText = function(_document, page) asked[#asked + 1] = page; return pages[page] or {} end,
        -- (a DjVu's list is made anew each time)
        getPageTextBoxes = function(_document, page)
            if opts.provider ~= "djvulibre" then return pages[page] end
            local copy = { size = 1000 }
            for i, l in ipairs(pages[page] or {}) do copy[i] = l end
            return copy
        end,
        getNativePageDimensions = function() return { w = 360, h = 400 } end }
    document.getTextBoxes = function(doc, page) return Kopt:getTextBoxes(doc, page) end
    document.getTextFromPositions = function(doc, pos0, pos1) return Kopt:getTextFromPositions(doc, pos0, pos1) end
    local function nearest(lines, pos)
        local at_line, at_word, best = 1, 1, math.huge
        for i, l in ipairs(lines) do
            for j, w in ipairs(l) do
                local dx, dy = pos.x - (w.x0 + w.x1) / 2, pos.y - (w.y0 + w.y1) / 2
                local far = pos.x >= w.x0 and pos.x <= w.x1 and pos.y >= w.y0 and pos.y <= w.y1 and 0 or dx * dx + dy * dy
                if far < best then at_line, at_word, best = i, j, far end
            end
        end
        return at_line, at_word
    end
    Kopt = {
        getTextBoxes = function(_kopt, doc, page) return doc:getPageTextBoxes(page) end,
        getWordFromBoxes = function(_kopt, lines, pos)
            local i, j = nearest(lines, pos)
            return { word = lines[i][j].word }
        end,
        getTextFromBoxes = function(_kopt, lines, pos0, pos1)
            local i0, j0 = nearest(lines, pos0)
            local i1, j1 = nearest(lines, pos1)
            if i0 > i1 or i0 == i1 and j0 > j1 then i0, j0, i1, j1 = i1, j1, i0, j0 end
            local text, boxes = {}, {}
            for i = i0, i1 do
                for j = i == i0 and j0 or 1, i == i1 and j1 or #lines[i] do text[#text + 1] = lines[i][j].word end
                boxes[#boxes + 1] = lines[i]
            end
            return { text = table.concat(text, " "), boxes = boxes }
        end,
    }
    Kopt.getTextFromPositions = function(kopt, doc, pos0, pos1)
        return kopt:getTextFromBoxes(kopt:getTextBoxes(doc, pos0.page), pos0, pos1)
    end
    Highlight = {
        getExtendedHighlightPage = function(reader, pos0, pos1, page)
            if opts.breaks then error("no such page") end
            local boxes = reader.ui.document:getTextBoxes(page)
            local first, last = boxes[1][1], boxes[#boxes][#boxes[#boxes]]
            return { text = reader.ui.document:getTextFromPositions(
                page == pos0.page and pos0 or { x = first.x0, y = first.y0, page = page },
                page == pos1.page and pos1 or { x = last.x1, y = last.y1, page = page }).text }
        end,
    }
    package.loaded["document/koptinterface"] = Kopt
    package.loaded["apps/reader/modules/readerhighlight"] = Highlight
    package.loaded["koassistant.request.fixed_page"] = nil
    package.loaded["koassistant.ui.page_selection"] = nil
    FixedPage = require("koassistant.request.fixed_page")
    PageSelection = require("koassistant.ui.page_selection")
    if not opts.not_installed then
        PageSelection.install({ ui = { paging = not opts.flowing and {} or nil },
            settings = { readSetting = function() return features end } })
    end
end

local function middle(l, j, page)
    local w = l[j or #l]
    return { x = (w.x0 + w.x1) / 2, y = (w.y0 + w.y1) / 2, page = page or 1 }
end
local function holds(text, what, note)
    TestRunner:assertTrue(text:find(what, 1, true) ~= nil, (note or "") .. " [" .. what .. "] in [" .. text .. "]")
end
local function dragged(pos0, pos1) return Kopt:getTextFromPositions(document, pos0, pos1).text end
local function over(first, last, from, to)
    local reader, text = { ui = { document = document } }, ""
    for page = first, last do text = text .. Highlight.getExtendedHighlightPage(reader, from, to, page).text end
    return text
end

-- One page -------------------------------------------------------------------------------------------

TestRunner:test("a finger that ends beside a line takes the line, not the page down to the address in the margin", function()
    start({ not_installed = true })
    pages[1] = rows(1, { strip = true })
    local from, to = middle(pages[1][3], 1), { x = pages[1][3].x1 + 22, y = middle(pages[1][3]).y, page = 1 }
    holds(dragged(from, to), said(1, 12), "KOReader by itself: to the end of the page")
    holds(dragged(from, to), "ferry-press.example/books", "and the address")
    start()
    pages[1] = rows(1, { strip = true })
    TestRunner:assertEqual(dragged(from, to), said(1, 3))
    TestRunner:assertEqual(dragged(to, from), said(1, 3), "drawn backwards")
end)

TestRunner:test("what stands between two lines in the file is not among the words, and not among the marks", function()
    start()
    pages[1] = rows(1, { between = upward(STRIP, 345, 280) })
    local got = Kopt:getTextFromPositions(document, middle(pages[1][6], 1), middle(pages[1][9], 2))
    TestRunner:assertEqual(got.text, said(1, 6) .. " " .. said(1, 7) .. " row nea")
    TestRunner:assertEqual(#got.boxes, 3)
end)

TestRunner:test("a page with nothing beside its text keeps KOReader's own list, and no other page is read for it", function()
    start()
    for p = 1, 3 do pages[p] = rows(p, { head = true, foot = true }) end
    TestRunner:assertEqual(document:getTextBoxes(2), pages[2])
    TestRunner:assertEqual(#asked, 0)
end)

TestRunner:test("the list without it is made once for as long as KOReader keeps its own, and a DjVu's each time", function()
    start()
    pages[1] = rows(1, { strip = true })
    local list = document:getTextBoxes(1)
    TestRunner:assertEqual(#list, 12)
    TestRunner:assertEqual(list.size, 1000)
    TestRunner:assertEqual(document:getTextBoxes(1), list)
    start({ provider = "djvulibre" })
    pages[1] = rows(1, { strip = true })
    TestRunner:assertEqual(#document:getTextBoxes(1), 12)
    TestRunner:assertTrue(document:getTextBoxes(1) ~= document:getTextBoxes(1))
end)

TestRunner:test("nothing holds on to a list KOReader has let go of", function()
    start({ provider = "djvulibre" })
    pages[1] = rows(1, { strip = true })
    local weak = setmetatable({}, { __mode = "k" })
    local own = document.getPageTextBoxes
    document.getPageTextBoxes = function(...)
        local made = own(...)
        weak[made] = true
        return made
    end
    document:getTextBoxes(1)
    document:getTextBoxes(1)
    -- (the page last asked about is held for the next question about its neighbours, weakly too)
    collectgarbage()
    collectgarbage()
    TestRunner:assertEqual(next(weak), nil)
end)

-- On the line in the margin ----------------------------------------------------------------------------

TestRunner:test("a finger on the address selects there, and a drag along it takes its words", function()
    start()
    pages[1] = rows(1, { strip = true })
    local strip = pages[1][13]
    local lines = document:getTextBoxes(1)
    TestRunner:assertEqual(Kopt:getWordFromBoxes(lines, middle(strip, 1)).word, "ferry-press.example/books")
    TestRunner:assertEqual(dragged(middle(strip, 1), middle(strip, 2)), "ferry-press.example/books 12:")
    TestRunner:assertEqual(dragged(middle(strip, 3), middle(strip, 1)), STRIP, "backwards")
    -- half its thickness beside it is on it too: 345 is its edge
    TestRunner:assertEqual(Kopt:getWordFromBoxes(lines, { x = 341, y = middle(strip, 1).y }).word, "ferry-press.example/books")
    TestRunner:assertEqual(Kopt:getWordFromBoxes(lines, { x = 339, y = middle(strip, 1).y }).word, "costs", "and no more")
end)

TestRunner:test("a drag from one line in the margin to the next takes both, and what stands there between them", function()
    start()
    -- as a journal has them: its address, the page's number, the citation, three lines of the file
    local address, study
    for p = 1, 6 do
        pages[p] = rows(p)
        address, study = upward("ferry-press.example/books", 345, 280), upward("Ferry Studies 12: 4", 345, 130)
        for _i, l in ipairs({ address, line(tostring(p + 10), 345, 140), study }) do table.insert(pages[p], l) end
    end
    TestRunner:assertEqual(#document:getTextBoxes(6), 12, "none of the three is among the words of the text")
    TestRunner:assertEqual(dragged(middle(address, 1, 6), middle(study, 2, 6)), "ferry-press.example/books 16 Ferry Studies")
    TestRunner:assertEqual(dragged(middle(study, 1, 6), middle(address, 1, 6)), "ferry-press.example/books 16 Ferry", "backwards")
    TestRunner:assertEqual(dragged(middle(study, 1, 6), middle(study, 2, 6)), "Ferry Studies", "and along one of them that one alone")
end)

TestRunner:test("from the text onto it, or from it into the text: the text alone", function()
    start()
    pages[1] = rows(1, { strip = true })
    local strip = pages[1][13]
    local there = { x = 350, y = middle(pages[1][7]).y, page = 1 }
    TestRunner:assertEqual(dragged(middle(pages[1][7], 1), there), said(1, 7))
    TestRunner:assertEqual(dragged(there, middle(pages[1][7], 1)), said(1, 7))
    TestRunner:assertTrue(there.y > strip.y0 and there.y < strip.y1, "the finger was on it")
end)

TestRunner:test("a line of the text that reaches up to it keeps its words", function()
    start()
    pages[1] = rows(1, { strip = true })
    local strip = pages[1][13]
    -- (a wide line: its last word ends two points from the strip, within half its thickness)
    pages[1][8] = line("the keeper of the far shore had this to say of the tolls the boat", 46, 200)
    TestRunner:assertEqual(pages[1][8].x1, 343)
    TestRunner:assertTrue(strip.y0 < 200 and strip.y1 > 210, "the strip runs past it")
    TestRunner:assertEqual(Kopt:getWordFromBoxes(document:getTextBoxes(1), { x = 342, y = 205 }).word, "boat")
end)

-- Over a page's end ---------------------------------------------------------------------------------------

TestRunner:test("a highlight over a page's end: the two texts and a space between them", function()
    local opts = { head = true, foot = true, strip = true }
    start({ not_installed = true })
    for p = 1, 6 do pages[p] = rows(p, opts) end
    local from, to = middle(pages[3][13], 1, 3), middle(pages[4][2], 2, 4)
    TestRunner:assertEqual(over(3, 4, from, to), said(3, 12) .. " 13 " .. STRIP .. "THE FERRY BOOK row tva", "KOReader by itself")
    start()
    for p = 1, 6 do pages[p] = rows(p, opts) end
    TestRunner:assertEqual(over(3, 4, from, to), said(3, 12) .. " row tva")
    local whole = { said(3, 12) }
    for r = 1, 12 do whole[r + 1] = said(4, r) end
    TestRunner:assertEqual(over(3, 5, from, middle(pages[5][2], 2, 5)), table.concat(whole, " ") .. " row tva", "with a whole page between")
end)

TestRunner:test("a word the page's end cut in two is one again", function()
    start()
    for p = 1, 6 do pages[p] = rows(p, { foot = true, last = p == 3 and "of which nobody had heard a sin-" or nil }) end
    pages[4][1] = line("gle word", 40, 60)
    TestRunner:assertEqual(over(3, 4, middle(pages[3][12], 6, 3), middle(pages[4][1], 2, 4)), "a single word")
end)

TestRunner:test("how a page's text goes on in the next one", function()
    start()
    for text, goes_on in pairs({ ["a word"] = "a word ", ["a sin-"] = "a sin", ["a sin\194\173"] = "a sin", ["with a space "] = "with a space ",
            [""] = "", ["\230\188\162"] = "\230\188\162", ["caf\195\169"] = "caf\195\169 ", ["\237\149\156"] = "\237\149\156 " }) do
        TestRunner:assertEqual(PageSelection.goesOn(text), goes_on)
    end
end)

TestRunner:test("KOReader puts together what it can where a page cannot be told, and the next page is told as ever", function()
    start({ breaks = true })
    pages[1] = rows(1, { strip = true })
    local ok, why = pcall(over, 1, 1, middle(pages[1][1]), middle(pages[1][2]))
    TestRunner:assertFalse(ok)
    holds(why, "no such page", "its own error, once more")
    TestRunner:assertEqual(#document:getTextBoxes(1), 12, "and no longer as for a highlight over pages")
end)

-- What stays KOReader's -----------------------------------------------------------------------------------

TestRunner:test("the switch is asked each time: off, everything is KOReader's own", function()
    start()
    for p = 1, 6 do pages[p] = rows(p, { head = true, foot = true, strip = true }) end
    TestRunner:assertTrue(PageSelection.isOn())
    TestRunner:assertTrue(document:getTextBoxes(3) ~= pages[3])
    features.skip_margin_text = false
    TestRunner:assertFalse(PageSelection.isOn())
    TestRunner:assertEqual(document:getTextBoxes(3), pages[3])
    holds(over(3, 4, middle(pages[3][13], 1, 3), middle(pages[4][2], 2, 4)), "13 " .. STRIP .. "THE FERRY BOOK")
    features.skip_margin_text = nil
    TestRunner:assertEqual(#document:getTextBoxes(3), 14)
end)

TestRunner:test("a page read from its picture, a text KOReader lays out itself, a page of nothing else", function()
    start()
    pages[1] = { { { x0 = 10, x1 = 20, y0 = 10, y1 = 200 } }, { { x0 = 40, x1 = 90, y0 = 10, y1 = 20 } } }
    TestRunner:assertEqual(document:getTextBoxes(1), pages[1], "boxes without words")
    pages[2] = { upward(STRIP, 345, 280), upward(STRIP, 330, 390) }
    TestRunner:assertEqual(document:getTextBoxes(2), pages[2], "two strips and no text")
    TestRunner:assertEqual(document:getTextBoxes(7), nil, "no list at all")
    start({ is_reflowable = true })
    pages[1] = rows(1, { strip = true })
    TestRunner:assertEqual(document:getTextBoxes(1), pages[1])
end)

TestRunner:test("where it cannot be told KOReader's own list comes, and the log says so", function()
    start()
    pages[1] = rows(1, { strip = true })
    FixedPage.notOfText = function() error("no idea") end
    TestRunner:assertEqual(document:getTextBoxes(1), pages[1])
    TestRunner:assertEqual(warned, 1)
end)

TestRunner:test("nothing is put on KOReader for a book whose text flows, and nothing twice", function()
    start({ flowing = true })
    pages[1] = rows(1, { strip = true })
    TestRunner:assertEqual(document:getTextBoxes(1), pages[1])
    start()
    local once = Kopt.getTextBoxes
    PageSelection.install({ ui = { paging = {} }, settings = { readSetting = function() return features end } })
    TestRunner:assertEqual(Kopt.getTextBoxes, once)
end)

putBack()
return TestRunner:summary()
