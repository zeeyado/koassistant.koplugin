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
    TestRunner:assertTrue(HS.onMixedLine(lines, centre(lines[3], 4)))
    TestRunner:assertTrue(not HS.onMixedLine(lines, centre(lines[4], 2)))
    TestRunner:assertTrue(not HS.onMixedLine(lines, { x = 400, y = 120 }), "between two lines")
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
            if HS.onMixedLine(lines, pos) then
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

TestRunner:test("the wiring: every HTML widget of the plugin in which text can be selected gets it", function()
    local sites = {
        ["koassistant/ui/chatgptviewer.lua"] = 1,     -- the chat window's one builder (the minimal popup's text too)
        ["koassistant/quiz/quiz_viewer.lua"] = 2,
        ["koassistant/request/stream_markdown.lua"] = 0,   -- nothing is selected while an answer arrives
        ["koassistant/storage/update_checker.lua"] = 0,
    }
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
