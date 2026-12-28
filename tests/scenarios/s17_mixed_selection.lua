--[[
A finger on a word of a line that mixes Arabic and English, in the chat
window's Markdown view, through KOReader's real HTML widget and MuPDF (B821,
B828).

Two faults of KOReader's widget meet in such lines. Its hit test joins the
gaps between a line's words as if they ran one way. And the page gives a word
ONE box, around all of its letters, while a bracket or a comma typed against
a word of an Arabic phrase is drawn on the far side of the phrase: in
"(مضاف إليه, genitive complement)" the box of "(مضاف" spans the whole phrase,
and so does the box of "إليه,". A reader could not mark إليه at all.

The unit tests hold the arithmetic on measured letters. This holds what they
cannot: that this KOReader hands the page's letters over (the selection
module reads them from MuPDF itself), that the chat window's text widget has
the corrected selection, and that a finger on every stretch of letters of
every word then gives that word.

And a table (B1190): each cell is a line of the page of its own, and KOReader's
walk stayed in the first one that is as high as the finger. Beside a cell of
two lines every word of the next column gave the last word of the one before.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = require("ui/uimanager")
local util = require("util")
local Viewer = require("koassistant.ui.chatgptviewer")
local MessageHistory = require("koassistant.request.message_history")
local HtmlSelection = require("koassistant.ui.html_selection")

local ANSWER = table.concat({
    "The term muḍāf ilayhi (مضاف إليه, genitive complement) is the second noun.",
    "Two words in brackets (مضاف إليه) and three (في سبيل الله, in the way of God) here.",
    "One word (مضاف) alone, then مضاف إليه. And a verse (البقرة 2:255) too.",
    "المضاف إليه (genitive complement)، وهو الاسم الثاني في التركيب.",
    "The word كتاب means book and the phrase بيت كبير جدا means a very big house.",
    "هذا النص العربي يحتوي على كلمتين English words ثم يستمر الكلام العربي بعدهما قليلا.",
    "A plain English line with no other script in it at all.",
}, "\n\n")

local function open(title, answer)
    local h = MessageHistory:new("system prompt")
    h:addUserMessage("ctx", true)
    h:addUserMessage("What is it called?", false)
    h:addAssistantMessage(answer, "model-x")
    local config = { features = {} }
    local v = Viewer:new{
        title = title,
        text = h:createResultText(nil, config),
        configuration = config,
        original_history = h,
        _message_history = h,
        render_markdown_override = true,
    }
    UIManager:show(v)
    S.settle()
    UIManager:forceRePaint()
    return v, v.scroll_text_w and v.scroll_text_w.htmlbox_widget
end
local v, box = open("mixed lines", ANSWER)
if not S.check(box ~= nil and box.document ~= nil, "the chat opens in the Markdown view") then
    S.finish()
    return
end
S.check(box._koassistant_selection_fixed == true, "its text widget has the corrected selection")

-- The page's letters, as the selection module reads them
local char_lines = HtmlSelection.readChars(box)
if not S.check(type(char_lines) == "table" and #char_lines >= 7, "this KOReader hands the page's letters over") then
    S.finish()
    return
end
-- the stretches of characters between spaces ("runs": what the page calls a
-- word), each with its letters' places
local runs = {}
for _i, chars in ipairs(char_lines) do
    local run
    for _j, ch in ipairs(chars) do
        if ch.c <= 32 then
            run = nil
        else
            if not run then
                run = { text = "", chars = {} }
                runs[#runs + 1] = run
            end
            run.text = run.text .. util.unicodeCodepointToUtf8(ch.c)
            run.chars[#run.chars + 1] = ch
        end
    end
end
local function stretches(run)
    local boxes = {}
    for _i, ch in ipairs(run.chars) do
        if ch.x1 > ch.x0 then boxes[#boxes + 1] = { x0 = ch.x0, x1 = ch.x1, y0 = ch.y0, y1 = ch.y1 } end
    end
    table.sort(boxes, function(a, b) return a.x0 < b.x0 end)
    local out = {}
    for _i, b in ipairs(boxes) do
        local last = out[#out]
        if last and b.x0 <= last.x1 + 1 then
            last.x1 = math.max(last.x1, b.x1)
        else
            out[#out + 1] = b
        end
    end
    return out
end
local function hold(a, b)
    box.hold_start_pos, box.hold_end_pos = a, b or a
    box:updateHighlight()
    return box.highlight_text, box.highlight_rects
end
local function middle(part)
    return { x = math.floor((part.x0 + part.x1) / 2), y = math.floor((part.y0 + part.y1) / 2) }
end

-- 1. Every stretch of every word gives its own word
local tried, wrong, split, detail = 0, 0, 0, {}
for _i, run in ipairs(runs) do
    local parts = stretches(run)
    if #parts > 1 then split = split + 1 end
    for _j, part in ipairs(parts) do
        tried = tried + 1
        local got = hold(middle(part))
        if got ~= run.text then
            wrong = wrong + 1
            detail[#detail + 1] = run.text .. " -> " .. tostring(got)
        end
    end
end
S.note(string.format("%d words, %d drawn in two pieces, %d stretches tried, %d give another word", #runs, split, tried, wrong))
for _i, d in ipairs(detail) do S.note("    " .. d) end
S.check(split >= 8, "the page has words whose letters stand apart (" .. split .. ")")
S.check(wrong == 0, "a finger on each of the " .. tried .. " stretches gives its own word (" .. wrong .. " give another)")

-- 2. The reported line: the two words of the phrase
local function lettersOf(word, letters)
    for _i, run in ipairs(runs) do
        if run.text == word then
            local from = run.text:find(letters, 1, true)
            local seen, x0, x1, y0, y1 = 0, nil, nil, nil, nil
            for _j, ch in ipairs(run.chars) do
                local s = util.unicodeCodepointToUtf8(ch.c)
                if from and seen + 1 >= from and seen + #s <= from + #letters - 1 and ch.x1 > ch.x0 then
                    x0, x1 = math.min(x0 or ch.x0, ch.x0), math.max(x1 or ch.x1, ch.x1)
                    y0, y1 = math.min(y0 or ch.y0, ch.y0), math.max(y1 or ch.y1, ch.y1)
                end
                seen = seen + #s
            end
            if x0 then return middle({ x0 = x0, x1 = x1, y0 = y0, y1 = y1 }) end
        end
    end
end
local first, second = lettersOf("(مضاف", "مضاف"), lettersOf("إليه,", "إليه")
if S.check(first ~= nil and second ~= nil, "the letters of مضاف and of إليه in the first line") then
    local text = hold(second)
    S.check(text == "إليه,", "a finger on إليه takes that word (" .. tostring(text) .. ")")
    local rects
    text, rects = hold(first, second)
    S.check(text == "(مضاف إليه,", "a drag from مضاف to إليه takes the two words (" .. tostring(text) .. ")")
    S.check(rects ~= nil and #rects == 4, "with four marks: the bracket, مضاف, إليه, the comma (" .. tostring(rects and #rects) .. ")")
    UIManager:setDirty(v, "ui")
    S.settle(1)
    S.shot("mixed_selection")
    -- KOReader's own answer for the same finger, for the record (when it
    -- reads إليه, too, KOReader has corrected its widget)
    local Own = require("ui/widget/htmlboxwidget")
    box.hold_start_pos, box.hold_end_pos = second, second
    Own.updateHighlight(box)
    S.note("KOReader's own hit test for a finger on إليه: " .. tostring(box.highlight_text))
end
box:clearHighlight()
UIManager:close(v)
S.settle(1)

-- 3. A table with cells of two and more lines: a finger on each word
v, box = open("a table", table.concat({
    "| Name | Meaning | Where it stands |", "|---|---|---|",
    "| Ferry | a boat that takes people and carts over the water | the harbour in the north, below the old bridge |",
    "| Toll | money for the way | beside the bridge |",
}, "\n"))
hold({ x = 1, y = 1 }) -- (KOReader reads the page's words at the first hold)
local words, others = 0, {}
for _i, line in ipairs(box.page_boxes or {}) do
    for _j, word in ipairs(line) do
        words = words + 1
        local text = hold({ x = math.floor((word.x0 + word.x1) / 2), y = math.floor((line.y0 + line.y1) / 2) })
        if text ~= word.word then others[#others + 1] = word.word .. " -> " .. tostring(text) end
    end
end
S.check(words > 30 and #others == 0, "a table: a finger on each of its " .. words .. " words gives that word"
    .. (#others > 0 and " (" .. table.concat(others, ", ") .. ")" or ""))
UIManager:setDirty(v, "ui")
S.settle(1)
S.shot("table")
box:clearHighlight()
UIManager:close(v)
S.settle(1)

S.finish()
