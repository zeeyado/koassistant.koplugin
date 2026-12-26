-- The letters of a PDF's page in the order they are read (koassistant/request/print_order.lua, B1041):
-- lines that run from right to left, which KOReader's engine hands over with letters that have changed
-- places, signs on the wrong letter and words in the wrong order.
--
-- First an invented page as three programs set it, in the letters two versions of the engine give for
-- it (tests/fixtures/right_to_left_letters.txt), two lines of a scan with the text an OCR program put
-- under it, and short lines in fonts that make it hard. Then a small line drawn by hand for each of the
-- rule's cases. The rule was measured on printed books and on a bench of such pages
-- (docs/research/2026-12-26/arabic_pdf_order/README.md; its fixture/mutate.lua takes each part of the
-- rule out and says which of the lines notice).
--
-- Run: lua tests/unit/test_print_order.lua  (or lua tests/run_tests.lua --unit)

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
    return tests_dir
end
local tests_dir = setupPaths()

local TestRunner = require("test_runner"):new()
local PrintOrder = require("koassistant.request.print_order")

print("")
print(string.rep("=", 50))
print("  Unit Tests: a line that runs from right to left, as it is read")
print(string.rep("=", 50))

local CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local function code(ch)
    local a, b, c = ch:byte(1, 3)
    if a < 0x80 then return a end
    if a < 0xe0 then return (a - 0xc0) * 64 + b - 0x80 end
    return (a - 0xe0) * 4096 + (b - 0x80) * 64 + c - 0x80
end
local function isSign(c) return c >= 0x64b and c <= 0x65f or c == 0x670 or c >= 0x591 and c <= 0x5c2 and c ~= 0x5be end

-- A text with the signs of each letter in one order: which of two comes first says nothing
local function settled(text)
    local out, signs = {}, {}
    local function put()
        table.sort(signs, function(a, b) return code(a) < code(b) end)
        for _i, ch in ipairs(signs) do out[#out + 1] = ch end
        signs = {}
    end
    for ch in text:gmatch(CHAR) do
        if isSign(code(ch)) then signs[#signs + 1] = ch else put() out[#out + 1] = ch end
    end
    put()
    return table.concat(out)
end

-- A page's lines after the rule, each as its words with a space between. `> ` before one that was read
-- anew; one that needed nothing is the caller's own table. `told` as right_to_left.lua asks for it.
local function read(said, stands)
    local doubts = PrintOrder.doubts(said)
    local told = stands and doubts and PrintOrder.settled(doubts, said, stands)
    local lines = PrintOrder.page(said, stands, told)
    if not lines then return nil end
    local out = {}
    for _i, line in ipairs(lines) do
        local words = {}
        for _k, word in ipairs(PrintOrder.words(line)) do words[#words + 1] = word.word end
        out[#out + 1] = (line.read and "> " or "") .. table.concat(words, " ")
    end
    return out
end
local function show(lines) return lines and settled(table.concat(lines, "\n")) or "nil" end
local function expect(got, want) TestRunner:assertEqual(show(got), settled(table.concat(want, "\n"))) end

-- An invented page ------------------------------------------------------------------------------------

local function loadPages(path)
    local pages, reading = {}, nil
    for row in io.lines(path) do
        local name, engine = row:match("^=(%S+) (%S+)$")
        if name then
            pages[#pages + 1] = { name = name, engine = engine }
        elseif row == "said" or row == "stands" then
            reading = {}
            pages[#pages][row] = reading
        elseif not row:find("^#") then
            local line, y, size = { block = tonumber(row:match("^%d+")), across = row:find("^%d+a") and true or nil }, nil, nil
            for field in row:gmatch("%S+") do
                local c, b, x0, width, more = field:match("^(%x+)%.(%d):(%-?%d+):(%-?%d+)(.*)$")
                if c then
                    local on, high = tonumber(more:match("@(%d+)") or y) / 1000, tonumber(more:match("%*(%d+)") or size) / 1000
                    local from, to = tonumber(x0) / 1000, (tonumber(x0) + tonumber(width)) / 1000
                    line[#line + 1] = { c = tonumber(c, 16), b = tonumber(b), x0 = math.min(from, to), x1 = math.max(from, to),
                        y = on, size = high, y0 = on - 0.8 * high, y1 = on + 0.3 * high,
                        back = more:find("b") and true or nil, made = more:find("m") and true or nil }
                elseif field:find("^%d+$") then
                    if y then size = field else y = field end
                end
            end
            table.insert(reading, line)
        end
    end
    return pages
end

local PRINTED = {
    "وَصَلَ الْأَوْلَادُ إِلَى الْمَدِينَةِ",
    "ولد الشاعر في عام 1895 (قبل LibreOffice) في الأحساء.",
    "The word (الأسماء) means names in Arabic.",
    "הַיַּלְדָּה קָנְתָה בַּשּׁוּק תַּפּוּחַ גָּדוֹל.",
    "to Create خَلَقَ",
    "نَعَمْ", "Yes",
}
-- (one line each, in fonts that draw the dots of a letter apart, let the letters of a word climb, or draw a
-- hamza apart, by the last part of the page's name)
local SHORT = {
    urdu = "بچوں نے لاہور میں پرانی کتابیں پڑھیں۔",
    ar = "قرأ الأولاد الاسم ثلاث مرات في المدينة.",
    vowels = "كَتَبَ الْمُعَلِّمُ رِسَالَةً لِابْنِهِ فِي الْحَدِيقَةِ، ثُمَّ قَرَأَهَا.",
    persian = "بچه\226\128\140ها کتاب\226\128\140های زیادی از کتابخانه گرفتند.",
}
local SCANNED = {
    "ولد الشاعر في عام 1895 وتوفي في عام 1962 في القاهرة.",
    "ولد الشاعر في عام \217\161890 وتوفي في عام \217\161977 في القاهرة.",
}

local pages = loadPages(tests_dir .. "/fixtures/right_to_left_letters.txt")

local function linesOf(page)
    local short = SHORT[page.name:match("_([^_]+)$")]
    return short and { short } or page.name == "tess" and SCANNED or PRINTED
end

TestRunner:test("the fixture holds the page from three programs in two engines, a scan's two lines, and short ones", function()
    local names, short = {}, 0
    for _i, page in ipairs(pages) do
        if page.name:find("_") then short = short + 1 else names[#names + 1] = page.name .. " " .. page.engine end
    end
    TestRunner:assertEqual(table.concat(names, ", "), "chromium 2026-11, office 2026-11, quartz 2026-11, "
        .. "chromium 2026.07, office 2026.07, quartz 2026.07, tess 2026-11")
    TestRunner:assertEqual(short, 10)
end)

for _i, page in ipairs(pages) do
    TestRunner:test("every line reads as it is printed: " .. page.name .. ", KOReader " .. page.engine, function()
        -- (read a second time only where the letters say that there is more to know)
        TestRunner:assertEqual(PrintOrder.doubts(page.said) ~= nil, page.stands ~= nil)
        local got = {}
        for _k, line in ipairs(read(page.said, page.stands)) do got[#got + 1] = (line:gsub("^> ", "")) end
        local text = settled(table.concat(got, " "))
        for _k, line in ipairs(linesOf(page)) do
            TestRunner:assertTrue(text:find(settled(line), 1, true) ~= nil, line .. "\n   not in\n" .. text)
        end
    end)

    TestRunner:test("as the engine gives them they do not: " .. page.name .. ", KOReader " .. page.engine, function()
        local got = {}
        for _k, line in ipairs(page.said) do
            for _j, word in ipairs(PrintOrder.words(line)) do got[#got + 1] = word.word end
        end
        local text, right = settled(table.concat(got, " ")), 0
        local wanted = linesOf(page)
        for k = 1, math.min(4, #wanted) do
            local line = wanted[k]
            if text:find(settled(line), 1, true) then right = right + 1 end
        end
        TestRunner:assertEqual(right, 0)
    end)
end

-- Lines drawn by hand ----------------------------------------------------------------------------------

-- A line as it is printed, from the left: each letter 5 wide, a sign without a width where the letter
-- before it ends, a space 3 wide. As the file draws it: from the left, nothing turned.
--   "_" = a gap as wide as opts.gap (20), no letter
--   opts.block, opts.y (100), opts.size (10), opts.x (50)
local function draw(printed, opts)
    opts = opts or {}
    local line = { block = opts.block or 1, across = true }
    local x, y, size = opts.x or 50, opts.y or 100, opts.size or 10
    for ch in printed:gmatch(CHAR) do
        if ch == "_" then
            x = x + (opts.gap or 20)
        else
            local c = code(ch)
            local width = isSign(c) and 0 or c == 0x20 and 3 or 5
            line[#line + 1] = { c = c, b = 0, x0 = x, x1 = x + width, y = y, size = size, y0 = y - 8, y1 = y + 3 }
            x = x + width
        end
    end
    return line
end
-- Right-to-left text as it is printed from the left: its letters in the other order, each before its signs
local function mirrored(text)
    local out, group = {}, nil
    for ch in text:gmatch(CHAR) do
        if group and isSign(code(ch)) then group[#group + 1] = ch else group = { ch } table.insert(out, 1, group) end
    end
    for i, letters in ipairs(out) do out[i] = table.concat(letters) end
    return table.concat(out)
end
local M = mirrored

TestRunner:test("a page without right-to-left letters is not read, and a line without them stays the caller's", function()
    TestRunner:assertEqual(PrintOrder.page({ draw("The river stood high.") }), nil)
    TestRunner:assertEqual(PrintOrder.page({}), nil)
    local latin = draw("The river stood high.", { y = 120, block = 2 })
    local got = PrintOrder.page({ draw(M("ولد الشاعر")), latin })
    TestRunner:assertTrue(got[1].read and not got[2].read)
    TestRunner:assertEqual(got[2], latin)
end)

TestRunner:test("a number is read from the left, with its point and its sign", function()
    expect(read({ draw("." .. M("كتابا") .. " 1,250.5 " .. M("في عام") .. " 1895 " .. M("اشترى")) }),
        { "> اشترى 1895 في عام 1,250.5 كتابا." })
    expect(read({ draw(M("قبل") .. " -1") }), { "> 1- قبل" })
end)

TestRunner:test("one shape of two letters keeps their order, whatever way the engine turned the line", function()
    -- (the engine's own order, from the right: alef, then hamza and lam of one shape, reh, dad)
    local function ch(c, x0, x1) return { c = c, b = 3, x0 = x0, x1 = x1, y = 100, size = 10, y0 = 92, y1 = 103 } end
    local line = { block = 1, across = true,
        ch(0x627, 80, 84), ch(0x623, 80, 80), ch(0x644, 72, 80), ch(0x631, 66, 72), ch(0x636, 54, 66) }
    expect(read({ line }), { "> الأرض" })
end)

TestRunner:test("the vowel signs go to their letters: drawn behind them, or before them", function()
    -- behind: كَتَبَ drawn from the left as ب, its sign, ت, its sign, ك, its sign
    expect(read({ draw(M("كَتَبَ الدَّرْسَ وَنَامَ")) }), { "> كَتَبَ الدَّرْسَ وَنَامَ" })
    -- before: a sign, then the letter it stands on
    local printed = {}
    for ch in M("كَتَبَ الدَّرْسَ وَنَامَ"):gmatch(CHAR) do printed[#printed + 1] = ch end
    local before, i = {}, 1
    while i <= #printed do
        local j = i
        while printed[j + 1] and isSign(code(printed[j + 1])) do j = j + 1 end
        for k = i + 1, j do before[#before + 1] = printed[k] end
        before[#before + 1] = printed[i]
        i = j + 1
    end
    expect(read({ draw(table.concat(before)) }), { "> كَتَبَ الدَّرْسَ وَنَامَ" })
end)

TestRunner:test("brackets, as they are drawn and as they are read", function()
    -- as drawn: "(" stands at the left of the word
    expect(read({ draw(M("في الأحساء") .. " (" .. M("رسل") .. ") " .. M("رسول")) }), { "> رسول (رسل) في الأحساء" })
    -- as read: the file names the left one ")"
    expect(read({ draw(M("في الأحساء") .. " )" .. M("رسل") .. "( " .. M("رسول")) }), { "> رسول (رسل) في الأحساء" })
    -- around a phrase in a line from the left, named as they are read in the phrase
    expect(read({ draw("The word )" .. M("الأسماء") .. "( means names.") }), { "> The word (الأسماء) means names." })
end)

TestRunner:test("a word of the other script stands where it is printed, and the brackets around it", function()
    expect(read({ draw("The word (" .. M("الأسماء") .. ") means names.") }), { "> The word (الأسماء) means names." })
    expect(read({ draw("." .. M("عام") .. " (LibreOffice) " .. M("ولد الشاعر في")) }), { "> ولد الشاعر في (LibreOffice) عام." })
    -- the end of a line's phrase: its full stop belongs to the line
    expect(read({ draw("Then he said to all of them: " .. M("السلام عليكم") .. ".") }),
        { "> Then he said to all of them: السلام عليكم." })
end)

TestRunner:test("a phrase that ends in brackets keeps both of them", function()
    expect(read({ draw("Messenger (messengers) (" .. M("رسل") .. ") " .. M("رسول")) }),
        { "> Messenger (messengers) رسول (رسل)" })
    expect(read({ draw("Messenger (messengers) )" .. M("رسل") .. "( " .. M("رسول")) }),
        { "> Messenger (messengers) رسول (رسل)" })
end)

TestRunner:test("a table's row is read cell by cell, each in its own direction", function()
    expect(read({ draw("Messenger_(" .. M("رسل") .. ") " .. M("رسول")) }), { "> Messenger", "> رسول (رسل)" })
end)

TestRunner:test("in a page from the right the right cell comes first, and a phrase is not cut in two", function()
    expect(read({ draw(M("وصل القطار إلى المدينة"), { y = 80, block = 2 }), draw("Yes_" .. M("نعم")) }),
        { "> وصل القطار إلى المدينة", "> نعم", "> Yes" })
    expect(read({ draw("The train came to the city", { y = 80, block = 2 }), draw("Yes_" .. M("نعم")) }),
        { "The train came to the city", "> Yes", "> نعم" })
    -- (a wide gap inside the phrase that goes against the line)
    expect(read({ draw("Then he said to all: " .. M("عليكم") .. "_" .. M("السلام") .. " and went.") }),
        { "> Then he said to all: السلام عليكم and went." })
end)

TestRunner:test("a cell the engine gives as a line of its own is read in its own direction", function()
    local block = { draw("the messengers of the town"), draw(".(" .. M("رسل") .. ") " .. M("رسول"), { x = 300 }) }
    expect(read(block), { "the messengers of the town", "> رسول (رسل)." })
    -- the same letters below that line, the end of its paragraph: from the left, as the paragraph is
    expect(read({ draw("and then he said to them"), draw(M("عليكم") .. ".", { y = 114 }) }),
        { "and then he said to them", "> عليكم." })
end)

TestRunner:test("the parts of a printed line the engine gives apart are one line again", function()
    expect(read({ draw(M("في الأحساء"), { x = 50 }), draw(M("ولد الشاعر"), { x = 101 }) }), { "> ولد الشاعر في الأحساء" })
    -- not two columns, and not the line below
    expect(read({ draw(M("في الأحساء"), { x = 50 }), draw(M("ولد الشاعر"), { x = 200, block = 4 }) }),
        { "> في الأحساء", "> ولد الشاعر" })
    expect(read({ draw(M("ولد الشاعر")), draw(M("في الأحساء"), { y = 114 }) }), { "> ولد الشاعر", "> في الأحساء" })
end)

TestRunner:test("a file that calls its signs letters: nothing here holds, the page stays", function()
    -- (each letter with another one over it)
    local line = { block = 1, across = true }
    for _k, ch in ipairs(draw(M("ولدالشاعرفيالأحساء"))) do
        line[#line + 1] = ch
        line[#line + 1] = { c = 0x647, b = 0, x0 = ch.x0 + 0.5, x1 = ch.x1, y = ch.y, size = ch.size, y0 = ch.y0, y1 = ch.y1 }
    end
    TestRunner:assertEqual(PrintOrder.page({ line }), nil)
end)

TestRunner:test("a letter named for one that is drawn alike: the page's language decides", function()
    -- a Persian yeh and keheh in an Arabic page (it has ة and ي)
    expect(read({ draw(M("المدينة الكبيرة هي مدينة قديمة")), draw(M("علیکم"), { y = 114 }) }),
        { "> المدينة الكبيرة هي مدينة قديمة", "> عليكم" })
    -- (in one that names every yeh so: its hamzas say it)
    expect(read({ draw(M("أول الأدب")), draw(M("علیکم"), { y = 114 }) }), { "> أول الأدب", "> عليكم" })
    -- the same letters in a Persian one
    expect(read({ draw(M("پسر گفت که این چای است")), draw(M("علیکم"), { y = 114 }) }),
        { "> پسر گفت که این چای است", "> علیکم" })
    -- at a word's end the Persian yeh has no dots: in an Arabic page it is an alef maqsura
    expect(read({ draw(M("المدينة الكبيرة إلی علی.")) }), { "> المدينة الكبيرة إلى على." })
end)

TestRunner:test("a space drawn under a letter keeps two letters of a Persian word apart, and is nothing in an Arabic one", function()
    -- (under the k-th letter from the left)
    local function under(line, k)
        local ch = line[k]
        table.insert(line, k, { c = 0x20, b = 0, x0 = ch.x0, x1 = ch.x0 + 3, y = ch.y, size = ch.size, y0 = ch.y0, y1 = ch.y1 })
        return line
    end
    expect(read({ draw(M("پسر گفت که این چای است")), under(draw(M("میشود"), { y = 114 }), 4) }),
        { "> پسر گفت که این چای است", "> می\226\128\140شود" })
    expect(read({ draw(M("المدينة الكبيرة هي مدينة قديمة")), under(draw(M("الصلاة"), { y = 114 }), 4) }),
        { "> المدينة الكبيرة هي مدينة قديمة", "> الصلاة" })
    -- (a Persian page may name its "ی" a "ي")
    expect(read({ draw(M("پسر گفت که اين چاي است")), under(draw(M("ميشود"), { y = 114 }), 4) }),
        { "> پسر گفت که اين چاي است", "> مي\226\128\140شود" })
end)

TestRunner:test("a word's box stands where most of it is printed, and a joiner does not end a word", function()
    local got = PrintOrder.page({ draw(M("في الأحساء")) })
    local words = PrintOrder.words(got[1])
    TestRunner:assertEqual(#words, 2)
    TestRunner:assertEqual(words[1].word, "في")
    TestRunner:assertEqual(words[1].x0 .. " " .. words[1].x1, "88 98")
    TestRunner:assertEqual(words[2].x0 .. " " .. words[2].x1, "50 85")
    TestRunner:assertEqual(words[1].y0 .. " " .. words[1].y1 .. " " .. words.y0 .. " " .. words.y1, "92 103 92 103")
    TestRunner:assertEqual(words.x0 .. " " .. words.x1, "50 98")
    -- "می‌شود" has a joiner in it, that is one word; a direction mark is no letter
    local line = draw(M("می\226\128\140شود"))
    table.insert(line, 1, { c = 0x200f, b = 0, x0 = 50, x1 = 50, y = 100, size = 10, y0 = 92, y1 = 103 })
    expect(read({ line }), { "> می\226\128\140شود" })
end)

TestRunner:test("a tab that a program writes as another control character is a gap", function()
    expect(read({ draw("\8" .. M("في الأحساء")) }), { "> في الأحساء" })
end)

TestRunner:test("a hamza or madda drawn as a sign of its own is part of its letter, not the madda that lengthens an a", function()
    local HAMZA, MADDA = "\217\148", "\217\147"
    expect(read({ draw(M("سا" .. HAMZA .. "ل ا" .. MADDA .. "خر")) }), { "> سأل آخر" })
    expect(read({ draw(M("إِلَّا" .. MADDA .. " مَا" .. MADDA)) }), { "> إِلَّا" .. MADDA .. " مَا" .. MADDA })
end)

-- Shapes where they stand, in the order they are drawn: { letters, x0, x1, y (100) }. The first letter has
-- the shape's width, a further one none, at its right end; "?" = a shape whose font has no name for it.
local function at(shapes)
    local line = { block = 1, across = true }
    for _i, shape in ipairs(shapes) do
        local first, y = true, shape[4] or 100
        for ch in shape[1]:gmatch(CHAR) do
            line[#line + 1] = { c = ch == "?" and 0xfffd or code(ch), b = 0, x0 = first and shape[2] or shape[3], x1 = shape[3],
                y = y, size = 10, y0 = y - 8, y1 = y + 3 }
            first = false
        end
    end
    return line
end

TestRunner:test("one shape of two letters: each its vowel, and a long vowel's short one before it", function()
    expect(read({ at({ { "فيِ", 60, 68 }, { " ", 57, 60 }, { "لمَْ", 48, 57 } }) }), { "> فِي لَمْ" })
end)

TestRunner:test("letters of a word that climb are in its line, others at that height are not", function()
    expect(read({ at({ { "م", 50, 55 }, { "ل", 55, 60 } }), at({ { "ع", 60, 65, 94 } }) }), { "> علم" })
    expect(read({ at({ { "م", 50, 55 }, { "ل", 55, 60 } }), at({ { "ع", 66, 71, 94 } }) }), { "> لم", "> ع" })
end)

TestRunner:test("a page read twice whose file tells no letters: what the second reading has more of", function()
    -- (the hamza of a pair is a shape of its own here, named "أ": such a letter without a width asks for it)
    local pair = { { "ب", 50, 55 }, { "د", 55, 60 }, { "أ", 62, 62, 92 }, { "ل", 60, 68 } }
    local said = { at({ { "م", 50, 55 }, { "ل", 55, 62 }, { "س", 62, 70 } }), at(pair) }
    said[2].block = 2
    pair[4] = { "لا", 60, 68 }
    local stands = { at({ { "م", 50, 55 }, { "لا", 55, 62 }, { "س", 62, 70 } }), at(pair) }
    stands[2].block = 2
    for _i, ch in ipairs(said[2]) do ch.y = ch.y + 20 end
    for _i, ch in ipairs(stands[2]) do ch.y = ch.y + 20 end
    TestRunner:assertFalse(PrintOrder.settled(PrintOrder.doubts(said), said, stands))
    expect(read(said, stands), { "> سلام", "> لأدب" })
    -- an alef right behind the pair, which the engine takes for the pair's own
    said = { at({ { "ب", 50, 55 }, { "ل", 55, 62 }, { "ا", 62, 62 } }) }
    stands = { at({ { "ب", 50, 55 }, { "لا", 55, 62 }, { "ا", 62, 65 } }) }
    TestRunner:assertFalse(PrintOrder.settled(PrintOrder.doubts(said), said, stands))
    expect(read(said, stands), { "> الاب" })
end)

TestRunner:test("letters a file tells beside its shapes: the last one told twice, two for one shape, one whose shape is lost", function()
    expect(read({ at({ { "ن", 50, 55 }, { "ب", 55, 60 }, { "ل", 62, 62, 101 }, { "ا", 60, 60 }, { "ا", 60, 60 } }) },
        { at({ { "ن", 50, 55 }, { "ب", 55, 60 }, { "لا", 60, 68 } }) }), { "> لابن" })
    expect(read({ at({ { "ا", 98.9, 103.3 }, { "ه", 104.4, 104.4, 101 }, { "ت", 110.2, 110.2, 97 }, { "ن", 113.5, 113.5, 99 },
            { "ب", 118.5, 118.5, 101 }, { "لا", 123.2, 123.2, 97 } }) },
        { at({ { "ا", 98.9, 103.3 }, { "?", 103.3, 109.6 }, { "?", 109.6, 114.1 }, { "?", 114.1, 118.5 }, { "?", 118.5, 123 },
            { "?", 121.3, 129.1 } }) }), { "> لابنتها" })
    expect(read({ at({ { "م", 51, 51 }, { "ل", 56, 56 }, { "ع", 61, 61 } }) }, { at({ { "?", 50, 55 }, { "?", 60, 65 } }) }), { "> علم" })
end)

TestRunner:test("a shape without a name is the letters' whose dots stand over it, and so is its room: no gap in the word", function()
    -- (two letters in one shape the file names nothing for, their dots shapes of their own)
    expect(read({ at({ { "؟", 40, 44 }, { "ز", 50, 57.7 }, { "و", 56.6, 65.2 }, { "ج", 70.5, 70.5 }, { "ي", 76.4, 76.4 },
        { "?", 65.2, 78.6 }, { "ا", 82, 85 } }) }), { "> ا يجوز ؟" })
    -- (two letters in one shape named for the first of them, the second by its dot)
    expect(read({ at({ { "ر", 50, 56 }, { "و", 55, 62 }, { "ر", 62, 68 }, { "ج", 71.4, 71.4 }, { "م", 68, 78 } }) }), { "> مجرور" })
end)

TestRunner:test("which texts have right-to-left letters", function()
    for text, want in pairs({ ["The word"] = false, ["1895"] = false, ["الأسماء"] = true, ["word שלום"] = true,
        ["\239\187\187"] = true, ["Ünlü é ß"] = false, ["Москва"] = false, ["漢字"] = false, [""] = false }) do
        TestRunner:assertEqual(PrintOrder.isRightToLeft(text), want, text)
    end
end)

return TestRunner:summary()
