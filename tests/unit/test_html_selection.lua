-- A finger on a word in the Markdown view, in a line that mixes directions (B821).
--
-- A reader's report: Arabic words were hard to select in the Markdown view
-- where the line also held English, and easy in the Plain Text view. The
-- cause is the hit test of KOReader's HTML text widget, which joins the gaps
-- between a line's words on the assumption that they run one way. Measured in
-- the real app (a finger on each word): an English line with an Arabic phrase
-- inside gave the phrase's first word for every word of the phrase, an Arabic
-- line with English inside gave the line's last word for 8 words of 11.
--
-- Here: the corrected hit test on those very lines (their words' places as
-- the app's page gave them), the selection built from it, KOReader's own
-- functions cut from the installed app as the control (wrong on the mixed
-- lines, and the same as ours everywhere else), the wrapper a widget gets,
-- and the three widgets of the plugin that get it. The real widget is run by
-- the local real-app scenario.
--
-- A third fault (B1190): in a table, and in a row that MuPDF took apart, the words of the later
-- pieces could not be marked; a finger there gave the last word of the first piece.
--
-- A second report (B828): in "muḍāf ilayhi (مضاف إليه, genitive complement)"
-- the word إليه could not be marked at all. The page gives each word one box
-- around all of its letters, and the bracket glued to مضاف is drawn on the far
-- side of the phrase, so that word's box spans the whole phrase (and the box
-- of "إليه," does too). The letters' own places, measured in the real app, are
-- the fixture here; the words are made from them as KOReader's page makes
-- them.
--
-- Run: lua tests/unit/test_html_selection.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  A finger on a word of a line that mixes directions")
print(string.rep("=", 50))

local HS = require("koassistant.ui.html_selection")

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

-- A line as KOReader's page gives it: its words in READING order, each with
-- its place. { y0, y1, { word, x0, x1 }, ... }
local function line(y0, y1, words)
    local l = { y0 = y0, y1 = y1 }
    for i, w in ipairs(words) do
        l[i] = { word = w[1], x0 = w[2], x1 = w[3], y0 = y0, y1 = y1 }
        l.x0 = math.min(l.x0 or w[2], w[2])
        l.x1 = math.max(l.x1 or w[3], w[3])
    end
    return l
end
-- The page of the real-app measurement (the left edges are the app's own)
local function page()
    return {
        -- 1: English with an Arabic phrase inside
        line(13, 55, { { "The", 0, 60 }, { "word", 71, 155 }, { "كتاب", 167, 230 }, { "means", 241, 352 },
            { "book", 364, 448 }, { "and", 459, 522 }, { "the", 533, 586 }, { "phrase", 597, 712 },
            { "بيت", 840, 890 }, { "كبير", 780, 830 }, { "جدا", 723, 770 } }),
        -- 2: English alone
        line(60, 102, { { "means", 0, 112 }, { "a", 123, 141 }, { "very", 152, 222 }, { "big", 233, 285 }, { "house.", 296, 400 } }),
        -- 3: Arabic with English inside
        line(125, 167, { { "هذا", 897, 960 }, { "النص", 822, 887 }, { "العربي", 734, 812 }, { "يحتوي", 638, 724 },
            { "على", 578, 628 }, { "كلمتين", 485, 568 }, { "English", 240, 362 }, { "words", 372, 475 },
            { "ثم", 201, 230 }, { "يستمر", 115, 191 }, { "الكلام", 35, 105 } }),
        -- 4: Arabic alone
        line(172, 214, { { "العربي", 860, 960 }, { "بعدهما", 768, 850 }, { "قليلا.", 694, 758 } }),
    }
end
local function centre(l, i)
    return { x = math.floor((l[i].x0 + l[i].x1) / 2), y = math.floor((l.y0 + l.y1) / 2) }
end

-- KOReader's own two functions, cut from the installed app (nil without it)
local function koreaderOwn()
    local h = io.open("/Applications/KOReader.app/Contents/koreader/frontend/ui/widget/htmlboxwidget.lua", "r")
    if not h then return nil end
    local src = h:read("*a")
    h:close()
    local a = src:find("local function getLineTextDirection(line)", 1, true)
    local b = src:find("local function getSelectedText(", 1, true)
    if not (a and b and a < b) then return nil end
    local chunk = (loadstring or load)(src:sub(a, b - 1) .. "\nreturn getLineTextDirection, getWordIndices")
    if not chunk then return nil end
    local ok, direction, word_indices = pcall(chunk)
    if ok and type(direction) == "function" and type(word_indices) == "function" then
        return direction, word_indices
    end
end

TestRunner:test("the direction of a line: one way, the other, or mixed", function()
    local lines = page()
    TestRunner:assertEqual(HS.direction(lines[1]), 0, "English with an Arabic phrase inside")
    TestRunner:assertEqual(HS.direction(lines[2]), 1, "English alone")
    TestRunner:assertEqual(HS.direction(lines[3]), 0, "Arabic with English inside")
    TestRunner:assertEqual(HS.direction(lines[4]), -1, "Arabic alone")
    TestRunner:assertEqual(HS.direction(line(0, 10, { { "one", 5, 20 } })), 1)
    TestRunner:assertTrue(HS.corrects(lines, centre(lines[3], 4)))
    TestRunner:assertTrue(not HS.corrects(lines, centre(lines[4], 2)))
    TestRunner:assertTrue(not HS.corrects(lines, { x = 400, y = 120 }), "between two lines")
end)

TestRunner:test("a finger on a word gives that word, in every kind of line", function()
    local lines = page()
    for li, l in ipairs(lines) do
        for wi = 1, #l do
            local got_line, got_word = HS.wordAt(lines, centre(l, wi))
            TestRunner:assertEqual(got_line .. ":" .. got_word, li .. ":" .. wi, "line " .. li .. ", the word " .. l[wi].word)
        end
    end
    -- beside a word of a mixed line: the nearest one
    local l = lines[3]
    local _li, wi = HS.wordAt(lines, { x = 233, y = 140 })   -- the gap between "ثم" (to 230) and "English" (from 240)
    TestRunner:assertEqual(l[wi].word, "ثم")
    _li, wi = HS.wordAt(lines, { x = 990, y = 140 })         -- right of the line's first word
    TestRunner:assertEqual(l[wi].word, "هذا")
    _li, wi = HS.wordAt(lines, { x = 2, y = 140 })           -- left of its last word
    TestRunner:assertEqual(l[wi].word, "الكلام")
end)

TestRunner:test("KOReader's own hit test: wrong on the lines that mix directions, and ours is the same everywhere else", function()
    local their_direction, their_word = koreaderOwn()
    if not their_word then
        print("    (no KOReader app at /Applications/KOReader.app: its own functions are not compared)")
        return
    end
    local lines = page()
    -- the control: what the real app showed, a finger on each word
    local wrong = {}
    for li, l in ipairs(lines) do
        wrong[li] = 0
        for wi = 1, #l do
            local got_line, got_word = their_word(lines, centre(l, wi))
            if got_line ~= li or got_word ~= wi then wrong[li] = wrong[li] + 1 end
        end
    end
    TestRunner:assertEqual(wrong[2], 0, "English alone: KOReader's is right")
    TestRunner:assertEqual(wrong[4], 0, "Arabic alone: KOReader's is right")
    -- (should KOReader correct its hit test, these two fail: then this module can go)
    TestRunner:assertEqual(wrong[1], 2, "English with an Arabic phrase: two words of the phrase give its first word")
    TestRunner:assertEqual(wrong[3], 8, "Arabic with English inside: 8 words of 11 give another word")

    -- everywhere but on a mixed line the two agree, point for point
    local points, on_mixed = 0, 0
    for y = 0, 230, 3 do
        for x = -20, 1000, 7 do
            local pos = { x = x, y = y }
            if HS.corrects(lines, pos) then
                on_mixed = on_mixed + 1
            else
                points = points + 1
                local a_line, a_word = their_word(lines, pos)
                local b_line, b_word = HS.wordAt(lines, pos)
                if a_line ~= b_line or a_word ~= b_word then
                    error(string.format("at %d,%d KOReader's gives %s:%s and ours %s:%s", x, y,
                        tostring(a_line), tostring(a_word), tostring(b_line), tostring(b_word)), 0)
                end
            end
        end
    end
    TestRunner:assertTrue(points > 5000 and on_mixed > 2000, points .. " points compared, " .. on_mixed .. " on mixed lines")
    for _i, l in ipairs(lines) do
        TestRunner:assertEqual(HS.direction(l), their_direction(l), "the direction rule is KOReader's own")
    end
end)

-- One row to the eye, several lines of the page (their words' places are the app's own): a table's
-- row whose second cell takes two lines, KOReader having joined what follows each other; and a line
-- that starts with "(البقرة 2:255) too.", which MuPDF ends where the bracket goes back to the right
local function rows()
    return {
        line(182, 209, { { "Name", 11, 71 }, { "Meaning", 92, 180 }, { "Where", 289, 354 }, { "it", 359, 374 }, { "stands", 379, 446 } }),
        line(221, 248, { { "Ferry", 11, 59 }, { "a", 92, 103 }, { "boat", 108, 151 }, { "that", 156, 194 } }),
        line(247, 274, { { "crosses", 92, 161 } }),
        line(221, 248, { { "the", 289, 320 }, { "harbour", 325, 402 }, { "in", 407, 425 }, { "the", 430, 461 } }),
        line(247, 274, { { "north", 289, 342 } }),
        line(286, 313, { { "Toll", 11, 43 }, { "money", 92, 156 }, { "for", 161, 188 } }),
    }, {
        line(339, 385, { { "One", 0, 51 }, { "word", 58, 120 }, { "alone,", 212, 287 }, { "verse", 545, 611 } }),
        line(373, 419, { { "2:255", 9, 75 } }),
        line(375, 410, { { ")", 132, 140 }, { "too.", 147, 195 } }),
        line(419, 466, { { "The", 0, 60 }, { "word", 71, 155 } }),
    }
end

TestRunner:test("a finger in a table's later column, and behind a phrase that was drawn backwards, gives its own word", function()
    local _direction, their_word = koreaderOwn()
    local given = {}
    for n, lines in ipairs({ rows() }) do
        local wrong = {}
        for li, l in ipairs(lines) do
            for wi = 1, #l do
                -- (a third from the top: the rows of the second page reach into each other)
                local pos = { x = math.floor((l[wi].x0 + l[wi].x1) / 2), y = l.y0 + math.floor((l.y1 - l.y0) * 0.4) }
                local got_line, got_word = HS.wordAt(lines, pos)
                TestRunner:assertEqual(lines[got_line][got_word].word .. " " .. got_line, l[wi].word .. " " .. li)
                if their_word then
                    got_line, got_word = their_word(lines, pos)
                    if got_line ~= li or got_word ~= wi then wrong[#wrong + 1] = l[wi].word .. ">" .. lines[got_line][got_word].word end
                end
            end
        end
        given[n] = table.concat(wrong, " ")
    end
    -- the control (should KOReader correct its own, these fail)
    if their_word then
        TestRunner:assertEqual(given[1], "the>that harbour>that in>that the>that north>crosses", "KOReader's own in the table")
        TestRunner:assertEqual(given[2], ")>2:255 too.>2:255", "and behind the phrase")
    end
    -- from one cell to the next, dragged either way; and what stays KOReader's
    local lines = rows()
    local text, rects = HS.select(lines, centre(lines[2], 3), centre(lines[4], 2))
    TestRunner:assertEqual(text, "boat that crosses the harbour", "in the order of the page")
    TestRunner:assertEqual(#rects, 3)
    TestRunner:assertEqual(HS.select(lines, centre(lines[4], 2), centre(lines[2], 3)), text)
    TestRunner:assertEqual(HS.corrects(lines, centre(lines[2], 3)), false)
    TestRunner:assertEqual(HS.corrects(lines, { x = 210, y = 230 }), false, "between two cells, nearer to the first")
    TestRunner:assertEqual(HS.corrects(lines, { x = 280, y = 230 }), true, "and nearer to the second")
    TestRunner:assertEqual(HS.corrects(lines, { x = 30, y = 265 }), false, "under a cell of one line")
end)

TestRunner:test("a selection between two words is the text between them, in reading order", function()
    local lines = page()
    local function between(la, wa, lb, wb)
        return HS.select(lines, centre(lines[la], wa), centre(lines[lb], wb))
    end
    -- Arabic words of an Arabic line with English inside, dragged the way the text runs and back
    local text, rects = between(3, 2, 3, 5)
    TestRunner:assertEqual(text, "النص العربي يحتوي على")
    TestRunner:assertEqual(#rects, 4, "a mixed line marks each word by itself")
    TestRunner:assertEqual(rects[1].x .. "," .. rects[1].y .. " " .. rects[1].w .. "x" .. rects[1].h, "822,125 65x42")
    local back = between(3, 5, 3, 2)
    TestRunner:assertEqual(back, text, "dragged the other way: the same words")
    -- across the English inside it
    TestRunner:assertEqual(between(3, 6, 3, 9), "كلمتين English words ثم")
    -- the Arabic phrase of an English line, each of its words reachable
    TestRunner:assertEqual(between(1, 9, 1, 11), "بيت كبير جدا")
    TestRunner:assertEqual(between(1, 10, 1, 10), "كبير")
    TestRunner:assertEqual(between(1, 11, 1, 10), "كبير جدا")
    -- from a mixed line into a line of one direction: that line's words share a rectangle
    text, rects = between(1, 8, 2, 3)
    TestRunner:assertEqual(text, "phrase بيت كبير جدا means a very")
    TestRunner:assertEqual(#rects, 5, "four words of the mixed line, one rectangle for the English line")
    TestRunner:assertEqual(rects[5].x .. "," .. rects[5].y .. " " .. rects[5].w .. "x" .. rects[5].h, "0,60 222x42")
    -- a line of Arabic alone: one rectangle, grown leftwards
    text, rects = between(4, 1, 4, 3)
    TestRunner:assertEqual(text, "العربي بعدهما قليلا.")
    TestRunner:assertEqual(#rects, 1)
    TestRunner:assertEqual(rects[1].x .. " " .. rects[1].w, "694 266")
    TestRunner:assertEqual(HS.select({}, { x = 1, y = 1 }, { x = 2, y = 2 }), nil, "a page with no text")
end)

TestRunner:test("a widget gets the corrected selection for the holds that touch a mixed line, and KOReader's own for the rest", function()
    local lines = page()
    local own_calls = 0
    -- KOReader's widget, as far as the wrapper knows it
    local class = {}
    class.__index = class
    function class:updateHighlight()
        own_calls = own_calls + 1
        if self.hold_start_pos and self.hold_end_pos then
            self.page_boxes = lines
            local changed = self.highlight_text ~= "KOREADER'S"
            self.highlight_text = "KOREADER'S"
            self.highlight_rects = { { x = 1, y = 1, w = 1, h = 1 } }
            return changed
        end
        local changed = self.highlight_rects ~= nil
        self.highlight_text, self.highlight_rects = nil, nil
        return changed
    end
    local box = setmetatable({}, class)
    TestRunner:assertEqual(HS.install(box), true)
    TestRunner:assertEqual(HS.install(box), true, "a second call wraps nothing more")

    -- a hold on a word of the Arabic line with English inside
    box.hold_start_pos, box.hold_end_pos = centre(lines[3], 4), centre(lines[3], 4)
    TestRunner:assertEqual(box:updateHighlight(), true, "the selection changed")
    TestRunner:assertEqual(own_calls, 1, "KOReader's own ran once: it reads the page's lines")
    TestRunner:assertEqual(box.highlight_text, "يحتوي", "the word under the finger")
    TestRunner:assertEqual(#box.highlight_rects, 1)
    TestRunner:assertEqual(box.highlight_rects[1].x, 638)
    -- the finger rests: nothing changed, nothing is drawn again
    TestRunner:assertEqual(box:updateHighlight(), false, "the same selection is no change")
    TestRunner:assertEqual(box.highlight_text, "يحتوي")
    -- it moves on to another word
    box.hold_end_pos = centre(lines[3], 2)
    TestRunner:assertEqual(box:updateHighlight(), true)
    TestRunner:assertEqual(box.highlight_text, "النص العربي يحتوي")
    -- a hold on lines of one direction alone: KOReader's answer, as it gave it
    box.hold_start_pos, box.hold_end_pos = centre(lines[2], 1), centre(lines[4], 2)
    TestRunner:assertEqual(box:updateHighlight(), true)
    TestRunner:assertEqual(box.highlight_text, "KOREADER'S")
    TestRunner:assertEqual(box.highlight_rects[1].x, 1)
    -- cleared
    box.hold_start_pos, box.hold_end_pos = nil, nil
    TestRunner:assertEqual(box:updateHighlight(), true)
    TestRunner:assertEqual(box.highlight_text, nil)
    TestRunner:assertEqual(box.highlight_rects, nil)

    -- a KOReader whose widget has no such function is left as it is
    local old = {}
    TestRunner:assertEqual(HS.install(old), false)
    TestRunner:assertEqual(next(old), nil)
    TestRunner:assertEqual(HS.install(nil), false)
end)

local LETTERS = {
    -- 1: the maintainer's line: "The term muḍāf ilayhi (مضاف إليه, genitive complement) is the second noun."
        "54 0 20 14 63;68 20 42 14 63;65 42 63 14 63;20 63 72 14 63;74 72 85 14 63;65 85 105 14 63;" ..
        "72 105 120 14 63;6D 120 154 14 63;20 154 163 14 63;6D 163 197 14 63;75 197 219 14 63;" ..
        "1E0D 219 241 14 63;101 241 261 14 63;66 261 274 14 63;20 274 283 14 63;69 283 292 14 63;" ..
        "6C 292 302 14 63;61 302 322 14 63;79 322 340 14 63;68 340 362 14 63;69 362 372 14 63;" ..
        "20 372 381 14 63;28 381 393 10 64;645 515 531 14 75;636 487 515 14 75;627 478 487 14 75;" ..
        "641 447 478 14 75;20 439 447 14 75;625 430 439 14 75;644 423 430 14 75;64A 410 423 14 75;" ..
        "647 393 410 14 75;2C 531 541 14 75;20 541 550 14 63;67 550 573 14 63;65 573 593 14 63;" ..
        "6E 593 615 14 63;69 615 624 14 63;74 624 637 14 63;69 637 647 14 63;76 647 665 14 63;" ..
        "65 665 685 14 63;20 685 695 14 63;63 695 712 14 63;6F 712 734 14 63;6D 734 767 14 63;" ..
        "70 767 789 14 63;6C 789 799 14 63;65 799 819 14 63;6D 819 853 14 63;65 853 873 14 63;" ..
        "6E 873 895 14 63;74 895 908 14 63;29 908 919 14 63;",
    -- 2: "Two words in brackets (مضاف إليه) and three (في سبيل الله,"
        "54 0 20 125 174;77 19 48 125 174;6F 48 69 125 174;20 69 79 125 174;77 79 107 125 174;" ..
        "6F 107 129 125 174;72 129 144 125 174;64 143 165 125 174;73 165 182 125 174;20 182 192 125 174;" ..
        "69 192 201 125 174;6E 201 223 125 174;20 223 233 125 174;62 233 255 125 174;72 255 270 125 174;" ..
        "61 269 289 125 174;63 289 306 125 174;6B 306 326 125 174;65 326 346 125 174;74 346 359 125 174;" ..
        "73 359 376 125 174;20 376 385 125 174;28 385 398 122 175;645 519 536 125 187;636 491 519 125 187;" ..
        "627 482 491 125 187;641 452 482 125 187;20 444 452 125 187;625 435 444 125 187;644 427 435 125 187;" ..
        "64A 414 427 125 187;647 398 414 125 187;29 536 548 122 175;20 548 557 125 174;61 557 577 125 174;" ..
        "6E 577 600 125 174;64 600 622 125 174;20 622 631 125 174;74 631 644 125 174;68 644 666 125 174;" ..
        "72 666 681 125 174;65 681 701 125 174;65 701 721 125 174;20 721 731 125 174;28 731 743 122 175;" ..
        "641 895 910 125 187;64A 870 895 125 187;20 862 870 125 187;633 838 862 125 187;628 828 838 125 187;" ..
        "64A 815 828 125 187;644 794 815 125 187;20 786 794 125 187;627 777 786 125 187;644 743 777 125 187;" ..
        "644 777 777 125 187;647 777 777 125 187;2C 910 919 125 187;",
    -- 3: an Arabic sentence with an English phrase in brackets: "المضاف إليه (genitive complement)، وهو ..."
        "627 932 941 349 410;644 925 932 349 410;645 910 925 349 410;636 882 910 349 410;627 873 882 349 410;" ..
        "641 842 873 349 410;20 834 842 349 410;625 825 834 349 410;644 817 825 349 410;64A 805 817 349 410;" ..
        "647 788 805 349 410;20 779 788 349 398;28 768 779 349 398;67 410 432 349 398;65 432 452 349 398;" ..
        "6E 452 475 349 398;69 475 484 349 398;74 484 497 349 398;69 497 506 349 398;76 506 524 349 398;" ..
        "65 524 545 349 398;20 545 554 349 398;63 554 572 345 399;6F 572 593 345 399;6D 593 627 345 399;" ..
        "70 627 649 345 399;6C 649 659 345 399;65 659 679 345 399;6D 679 713 345 399;65 713 733 345 399;" ..
        "6E 733 755 345 399;74 755 768 345 399;29 398 410 345 399;60C 390 398 349 410;20 382 390 349 410;" ..
        "648 365 382 349 410;647 347 365 349 410;648 330 347 349 410;20 322 330 349 410;627 314 322 349 410;" ..
        "644 295 314 349 410;627 295 295 349 410;633 271 295 349 410;645 252 271 349 410;20 244 252 349 410;" ..
        "627 236 244 349 410;644 228 236 349 410;62B 215 228 349 410;627 206 215 349 410;646 196 206 349 410;" ..
        "64A 171 196 349 410;20 163 171 349 410;641 148 163 349 410;64A 124 148 349 410;20 116 124 349 410;" ..
        "627 107 116 349 410;644 99 107 349 410;62A 87 99 349 410;631 72 87 349 410;643 57 72 349 410;" ..
        "64A 44 57 349 410;628 15 44 349 410;2E 7 15 349 410;",
}

-- The letters of a line, as the selection module's reader hands them over
local function letters(n)
    local chars = {}
    for c, x0, x1, y0, y1 in LETTERS[n]:gmatch("(%x+) (%d+) (%d+) (%d+) (%d+);") do
        chars[#chars + 1] = { c = tonumber(c, 16), x0 = tonumber(x0), x1 = tonumber(x1), y0 = tonumber(y0), y1 = tonumber(y1) }
    end
    return chars
end
local function utf8(c)
    if c < 0x80 then return string.char(c) end
    if c < 0x800 then return string.char(0xC0 + math.floor(c / 0x40), 0x80 + c % 0x40) end
    return string.char(0xE0 + math.floor(c / 0x1000), 0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40)
end
-- The line KOReader's page makes of those letters (ffi/mupdf.lua, getPageText):
-- a space ends a word, and a word's box is the box around its letters
local function lineOf(chars)
    local l = {}
    local word
    for _i, ch in ipairs(chars) do
        if ch.c == 0x20 then
            word = nil
        else
            if not word then
                word = { word = "" }
                l[#l + 1] = word
            end
            word.word = word.word .. utf8(ch.c)
            if ch.x1 > ch.x0 and ch.y1 > ch.y0 then
                word.x0, word.x1 = math.min(word.x0 or ch.x0, ch.x0), math.max(word.x1 or ch.x1, ch.x1)
                word.y0, word.y1 = math.min(word.y0 or ch.y0, ch.y0), math.max(word.y1 or ch.y1, ch.y1)
                l.x0, l.x1 = math.min(l.x0 or ch.x0, ch.x0), math.max(l.x1 or ch.x1, ch.x1)
                l.y0, l.y1 = math.min(l.y0 or ch.y0, ch.y0), math.max(l.y1 or ch.y1, ch.y1)
            end
        end
    end
    return l
end
local function bracketPage()
    local lines, chars = {}, {}
    for n = 1, #LETTERS do
        chars[n] = letters(n)
        lines[n] = lineOf(chars[n])
    end
    return lines, chars
end
local function wordIndex(l, text)
    for i, w in ipairs(l) do
        if w.word == text then return i end
    end
end
local function at(l, x) return { x = x, y = math.floor((l.y0 + l.y1) / 2) } end
local function spans(word)
    local t = {}
    for _i, part in ipairs(word.parts or {}) do t[#t + 1] = part.x0 .. "-" .. part.x1 end
    return table.concat(t, " ")
end

TestRunner:test("a bracket glued to a phrase: two words' boxes cover each other, and the line looks like plain English", function()
    local lines = bracketPage()
    local l = lines[1]
    local first, second = l[wordIndex(l, "(مضاف")], l[wordIndex(l, "إليه,")]
    TestRunner:assertEqual(first.x0 .. "-" .. first.x1, "381-531", "the bracket's word spans the whole phrase")
    TestRunner:assertEqual(second.x0 .. "-" .. second.x1, "393-541", "and so does the comma's")
    TestRunner:assertEqual(HS.direction(l), 1, "the boxes start one after the other: no sign of a mixed line")
    TestRunner:assertEqual(HS.corrects(lines, at(l, 416)), false)
    -- so the hit test is KOReader's, and a finger on إليه (393 to 439) gives the other word
    local _line, word = HS.wordAt(lines, at(l, 416))
    TestRunner:assertEqual(l[word].word, "(مضاف", "without the letters' places: the report")
    local _direction, own = koreaderOwn()
    if own then
        local _own_line, own_word = own(lines, at(l, 416))
        TestRunner:assertEqual(l[own_word].word, "(مضاف", "KOReader's own hit test gives the same wrong word")
    end
    -- the same in an Arabic sentence with an English phrase in brackets
    TestRunner:assertEqual(HS.direction(lines[3]), -1)
end)

TestRunner:test("with the letters' places a finger on a word of the phrase gives that word", function()
    local lines, chars = bracketPage()
    TestRunner:assertEqual(HS.hasRightToLeft(lines), true)
    local count = HS.attachParts(lines, chars)
    TestRunner:assertEqual(count, #lines[1] + #lines[2] + #lines[3], "every word of a line with such letters got its place")
    local l = lines[1]
    TestRunner:assertEqual(spans(l[wordIndex(l, "(مضاف")]), "381-393 447-531", "the bracket, and the word at the phrase's right end")
    TestRunner:assertEqual(spans(l[wordIndex(l, "إليه,")]), "393-439 531-541", "the word at its left end, and the comma")
    TestRunner:assertEqual(spans(l[wordIndex(l, "genitive")]), "550-685", "a word in one piece: one stretch")
    TestRunner:assertEqual(l.apart, true)
    TestRunner:assertEqual(HS.isMixed(l), true, "a line with a word in two pieces is a mixed one")
    TestRunner:assertEqual(HS.corrects(lines, at(l, 416)), true)
    local function word(line, x)
        local _i, w = HS.wordAt(lines, at(line, x))
        return line[w].word
    end
    -- the maintainer's line
    TestRunner:assertEqual(word(l, 416), "إليه,", "a finger on إليه")
    TestRunner:assertEqual(word(l, 490), "(مضاف", "a finger on مضاف")
    TestRunner:assertEqual(word(l, 387), "(مضاف", "on the bracket: the word it is typed against")
    TestRunner:assertEqual(word(l, 536), "إليه,", "on the comma")
    TestRunner:assertEqual(word(l, 441), "إليه,", "in the space between the two (439 to 447): the nearer one")
    TestRunner:assertEqual(word(l, 445), "(مضاف")
    TestRunner:assertEqual(word(l, 330), "ilayhi", "the words around the phrase are themselves")
    TestRunner:assertEqual(word(l, 600), "genitive")
    -- two words in brackets, and three: the middle one and both ends
    local m = lines[2]
    TestRunner:assertEqual(word(m, 420), "إليه)")
    TestRunner:assertEqual(word(m, 500), "(مضاف")
    TestRunner:assertEqual(word(m, 890), "(في")
    TestRunner:assertEqual(word(m, 828), "سبيل")
    TestRunner:assertEqual(word(m, 765), "الله,")
    -- an Arabic sentence with an English phrase in brackets: the same, mirrored
    local r = lines[3]
    TestRunner:assertEqual(HS.isMixed(r), true)
    TestRunner:assertEqual(word(r, 480), "(genitive")
    TestRunner:assertEqual(word(r, 660), "complement)،")
    TestRunner:assertEqual(word(r, 773), "(genitive", "its bracket stands right of the phrase")
    TestRunner:assertEqual(word(r, 404), "complement)،")
    TestRunner:assertEqual(word(r, 810), "إليه")
    TestRunner:assertEqual(word(r, 356), "وهو")
    -- every stretch of every word gives its own word
    local wrong = 0
    for _i, line in ipairs(lines) do
        for _j, w in ipairs(line) do
            for _k, part in ipairs(w.parts) do
                if word(line, math.floor((part.x0 + part.x1) / 2)) ~= w.word then wrong = wrong + 1 end
            end
        end
    end
    TestRunner:assertEqual(wrong, 0)
end)

TestRunner:test("what is marked is what is selected: a word in two pieces gets a mark on each", function()
    local lines, chars = bracketPage()
    HS.attachParts(lines, chars)
    local l = lines[1]
    -- a drag from مضاف to إليه: both words, with the bracket and the comma they are typed against
    local text, rects = HS.select(lines, at(l, 490), at(l, 416))
    TestRunner:assertEqual(text, "(مضاف إليه,")
    local xs = {}
    for i, r in ipairs(rects) do xs[i] = r.x .. "+" .. r.w end
    TestRunner:assertEqual(table.concat(xs, " "), "381+12 447+84 393+46 531+10", "four marks, none over a letter of another word")
    -- إليه alone
    text, rects = HS.select(lines, at(l, 416), at(l, 416))
    TestRunner:assertEqual(text, "إليه,")
    TestRunner:assertEqual(#rects, 2)
    TestRunner:assertEqual(rects[1].x .. "+" .. rects[1].w, "393+46", "the mark is on إليه, not on the whole phrase")
    -- a word in one piece keeps one mark
    text, rects = HS.select(lines, at(l, 600), at(l, 600))
    TestRunner:assertEqual(text, "genitive")
    TestRunner:assertEqual(#rects, 1)
end)

TestRunner:test("the widget reads the letters once for a page with such letters, and goes by the boxes where it cannot", function()
    local function widget(lines)
        local class = {}
        class.__index = class
        function class:updateHighlight()
            if self.hold_start_pos and self.hold_end_pos then
                self.page_boxes = lines
                self.highlight_text, self.highlight_rects = "KOREADER'S", { { x = 1, y = 1, w = 1, h = 1 } }
                return true
            end
            self.highlight_text, self.highlight_rects = nil, nil
            return true
        end
        local box = setmetatable({}, class)
        HS.install(box)
        return box
    end
    local real_reader = HS.readChars
    local ok, problem = pcall(function()
        local lines, chars = bracketPage()
        local reads = 0
        HS.readChars = function()
            reads = reads + 1
            return chars
        end
        local box = widget(lines)
        local l = lines[1]
        box.hold_start_pos, box.hold_end_pos = at(l, 416), at(l, 416)
        box:updateHighlight()
        TestRunner:assertEqual(box.highlight_text, "إليه,", "the word under the finger, on a line that looked like plain English")
        TestRunner:assertEqual(reads, 1)
        box.hold_start_pos, box.hold_end_pos = at(l, 490), at(l, 416)
        box:updateHighlight()
        TestRunner:assertEqual(box.highlight_text, "(مضاف إليه,")
        TestRunner:assertEqual(reads, 1, "once for a page, not once for a touch")

        -- a page with no such letter: nothing is read, KOReader's answer stands
        reads = 0
        local english = { line(60, 102, { { "means", 0, 112 }, { "a", 123, 141 }, { "(very", 152, 222 } }) }
        box = widget(english)
        box.hold_start_pos, box.hold_end_pos = centre(english[1], 2), centre(english[1], 2)
        box:updateHighlight()
        TestRunner:assertEqual(box.highlight_text, "KOREADER'S")
        TestRunner:assertEqual(reads, 0)

        -- the letters cannot be read (an older KOReader): asked once, then by the boxes as before
        local plain = bracketPage()
        HS.readChars = function()
            reads = reads + 1
            return nil
        end
        box = widget(plain)
        box.hold_start_pos, box.hold_end_pos = at(plain[2], 828), at(plain[2], 828)
        box:updateHighlight()
        box:updateHighlight()
        TestRunner:assertEqual(reads, 1)
        TestRunner:assertEqual(plain[2][1].parts, nil)
        TestRunner:assertTrue(box.highlight_text ~= "KOREADER'S", "a line that mixes directions by its boxes is still ours")
        box.hold_start_pos, box.hold_end_pos = at(plain[1], 416), at(plain[1], 416)
        box:updateHighlight()
        TestRunner:assertEqual(box.highlight_text, "KOREADER'S", "and a line that does not look mixed is KOReader's")
    end)
    HS.readChars = real_reader
    if not ok then error(problem, 0) end
    -- the real reader, where there is no page to read: nothing, and no error
    TestRunner:assertEqual(HS.readChars({}), nil)
    TestRunner:assertEqual(HS.readChars(nil), nil)
end)

TestRunner:test("a held word comes without the direction marks the window put beside its bracket (B981)", function()
    local LRM, RLM = "\226\128\142", "\226\128\143"
    local lines = { line(10, 40, { { "عن", 300, 340 }, { "(ML)" .. LRM, 200, 260 }, { "حيفا" .. RLM, 100, 160 } }) }
    TestRunner:assertEqual(HS.dropMarks(lines), true)
    TestRunner:assertEqual(lines[1][2].word .. "|" .. lines[1][3].word .. "|" .. lines[1][1].word, "(ML)|حيفا|عن")
    TestRunner:assertEqual(HS.dropMarks(lines), false, "nothing left to take out")

    -- the widget: KOReader's own answer for a line that runs one way is asked
    -- for again once its words are clean, so the first hold has it already
    local own_calls = 0
    local page = { line(10, 40, { { "كلمة", 300, 340 }, { "f(2)" .. LRM, 200, 260 }, { "هنا", 100, 160 } }) }
    local class = {}
    class.__index = class
    function class:updateHighlight()
        own_calls = own_calls + 1
        self.page_boxes = page
        self.highlight_text, self.highlight_rects = page[1][2].word, { { x = 200, y = 10, w = 60, h = 30 } }
        return true
    end
    local box = setmetatable({}, class)
    HS.install(box)
    local real_reader = HS.readChars
    HS.readChars = function() return nil end
    local ok, problem = pcall(function()
        box.hold_start_pos, box.hold_end_pos = centre(page[1], 2), centre(page[1], 2)
        TestRunner:assertEqual(box:updateHighlight(), true)
        TestRunner:assertEqual(box.highlight_text, "f(2)")
        TestRunner:assertEqual(own_calls, 2)
        box:updateHighlight()
        TestRunner:assertEqual(own_calls, 3, "once for a page")
    end)
    HS.readChars = real_reader
    if not ok then error(problem, 0) end
end)

TestRunner:test("the wiring: every HTML widget of the plugin in which text can be selected gets it", function()
    local sites = {
        ["koassistant/ui/chatgptviewer.lua"] = 1,     -- the chat window's one builder (the minimal popup's text too)
        ["koassistant/quiz/quiz_viewer.lua"] = 2,
        ["koassistant/request/stream_markdown.lua"] = 0,   -- nothing is selected while an answer arrives
        ["koassistant/storage/update_checker.lua"] = 0,
    }
    -- KOReader's own three windows get it through one helper of the selection
    -- patch, while Selection Menu in KOReader's Windows is on (tests/unit/test_window_selection.lua)
    local _m, in_main = read("main.lua"):gsub('require%("koassistant%.ui%.html_selection"%)%.install%(', "")
    TestRunner:assertEqual(in_main, 1, "main.lua: one place")
    for file, expected in pairs(sites) do
        local src = read(file)
        local _b, installs = src:gsub('require%("koassistant%.ui%.html_selection"%)%.install%(', "")
        TestRunner:assertEqual(installs, expected, file)
        if expected > 0 then
            local _c, widgets = src:gsub("ScrollHtmlWidget:new", "")
            TestRunner:assertEqual(widgets, expected, file .. ": one for each HTML widget it builds")
        end
    end
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    local a = assert(viewer:find("function ChatGPTViewer:_htmlWidget(", 1, true))
    local body = viewer:sub(a, assert(viewer:find("\nend\n", a, true)))
    TestRunner:assertTrue(body:find('require("koassistant.ui.html_selection").install(widget.htmlbox_widget)', 1, true) ~= nil,
        "the chat window's builder installs it on the widget it returns")
end)

return TestRunner:summary()
