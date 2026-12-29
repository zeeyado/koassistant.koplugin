--[[
A pair of brackets behind words of the other direction, as KOReader's MuPDF
draws it (B981).

MuPDF's direction rules are older than the one that keeps a pair of brackets
together: "(1969)" behind an Arabic title in an English line, and "(ML)" behind
"Machine Learning" in an Arabic one, came out in two halves on the two sides of
the words. The direction pass puts invisible marks beside such brackets
(Bidi.holdBrackets); the unit tests hold which mark each case gets. This holds
what they cannot: where the letters then stand on a page MuPDF made.

  1. sentences through the whole Markdown pipeline: every pair in one piece,
     the year on the reading side of its title
  2. four hundred random lines of both directions, straight quotes among them:
     no pair in pieces (about four in ten had one without the marks)
  3. the chat window: a finger on the bracket gives the words without a mark
  4. the X-Ray card's footnote panel, a page KOReader draws
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = require("ui/uimanager")
local util = require("util")
local Mupdf = require("ffi/mupdf")
local Bidi = require("koassistant.ui.bidi")
local HtmlSelection = require("koassistant.ui.html_selection")
local MessageHistory = require("koassistant.request.message_history")
local Viewer = require("koassistant.ui.chatgptviewer")
local XrayCard = require("koassistant.xray.xray_card")

-- The rows of letters a page of this HTML shows, top to bottom; a row = its
-- characters left to right { ch, x }, spaces and invisible ones left out
local function rowsOf(html, css, font_dir, height)
    local doc = Mupdf.openDocumentFromText("<html><head><style>" .. css .. "</style></head><body>" .. html .. "</body></html>",
        "html", font_dir)
    doc:layoutDocument(3000, height or 4000, 20)
    local lines = HtmlSelection.readChars({ document = doc, page_number = 1 })
    doc:close()
    local chars = {}
    for _i, line in ipairs(lines or {}) do
        for _j, c in ipairs(line) do
            if c.c > 32 and c.c ~= 0xA0 and c.c ~= 0x200E and c.c ~= 0x200F then
                chars[#chars + 1] = { ch = util.unicodeCodepointToUtf8(c.c), x = (c.x0 + c.x1) / 2, y = (c.y0 + c.y1) / 2 }
            end
        end
    end
    table.sort(chars, function(a, b) return a.y < b.y end)
    local rows, last = {}, nil
    for _i, c in ipairs(chars) do
        if not last or c.y - last > 11 then rows[#rows + 1] = {} end
        last = c.y
        table.insert(rows[#rows], c)
    end
    for _i, row in ipairs(rows) do table.sort(row, function(a, b) return a.x < b.x end) end
    return rows
end
local function split(s)
    local t = {}
    for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if c:find("%S") and c ~= "\226\128\142" and c ~= "\226\128\143" then t[#t + 1] = c end
    end
    return t
end
local function spelled(chars)
    local t = {}
    for i, c in ipairs(chars) do t[i] = c.ch or c end
    return table.concat(t)
end
local function sorted(chars)
    local t = {}
    for i, c in ipairs(chars) do t[i] = c.ch or c end
    table.sort(t)
    return table.concat(t)
end
--- What stands between the two brackets on the page is what stands between
--- them in the text (one pair of a kind in a line)
local function inOnePiece(row, text, open, close)
    local letters, a, b = split(text), nil, nil
    for i, c in ipairs(letters) do if c == open then a = i elseif c == close then b = i end end
    if not (a and b) then return nil end
    local from, to
    for i, c in ipairs(row) do
        if c.ch == open or c.ch == close then from, to = from or i, i end
    end
    if not from or from == to then return false end
    local inside, drawn = {}, {}
    for i = a + 1, b - 1 do inside[#inside + 1] = letters[i] end
    for i = from + 1, to - 1 do drawn[#drawn + 1] = row[i] end
    return sorted(inside) == sorted(drawn)
end
local function xOf(row, ch)
    for _i, c in ipairs(row) do if c.ch == ch then return c.x end end
end

-- ── 1. Sentences through the pipeline ───────────────────────────────────────
local HAIFA = "عائد إلى حيفا"
local ENGLISH = {
    "Kanafani's novel " .. HAIFA .. " (1969) is set in one day.",
    "His novel \"" .. HAIFA .. "\" (1969) is set in one day.",
    "The title \"" .. HAIFA .. " (1969)\" stands in quotes here.",
    "In **" .. HAIFA .. "** (1969) a man returns to his house.",
    "He wrote " .. HAIFA .. "[1] and more than that.",
    "The author غسان كنفاني (أبو فايز) wrote it in one year.",
    "The novel (رواية) " .. HAIFA .. " is short and well known.",
    "The novel of Amos Oz, מיכאל שלי (1968), is well known.",
    "It says المادة (5) من القانون in the text of the law.",
}
local ARABIC = {
    "التعلم الآلي Machine Learning (ML) هو فرع من فروع العلوم.",
    "قيمة الدالة f(2) تساوي أربعة في هذا المثال.",
    "كتب Edward Said[1] عن ذلك في كتابه المعروف.",
    "تعد رواية Returning to Haifa (novel, 1969) من أشهر أعماله.",
    "تدور الرواية (Haifa) Returning to Haifa في يوم واحد فقط.",
    "نشرت الرواية في بيروت عام النكسة (1969) لأول مرة.",
}
local HEBREW = { "למידה עמוקה Deep Learning (DL) היא תחום במדעי המחשב." }
local rows_by_line = {}
local function sentences(name, list)
    local html = Viewer.markdownHtml(table.concat(list, "\n\n"), { features = {} })
    local css, font_dir = Viewer.viewerCSS("auto", {}, html)
    local rows = rowsOf(html, css, font_dir)
    if not S.check(#rows == #list, name .. ": each sentence on a row of its own (" .. #rows .. " of " .. #list .. ")") then return end
    local torn = {}
    for i, text in ipairs(list) do
        rows_by_line[text] = rows[i]
        local round, square = inOnePiece(rows[i], text, "(", ")"), inOnePiece(rows[i], text, "[", "]")
        if round == false or square == false then torn[#torn + 1] = i .. ": " .. spelled(rows[i]) end
    end
    for _i, t in ipairs(torn) do S.note("    in pieces, " .. t) end
    S.check(#torn == 0, name .. ": every pair of brackets in one piece (" .. #torn .. " of " .. #list .. " in pieces)")
end
sentences("an English answer", ENGLISH)
sentences("an Arabic answer", ARABIC)
sentences("a Hebrew answer", HEBREW)
for _i, k in ipairs({ 1, 2, 4 }) do
    local row = rows_by_line[ENGLISH[k]]
    if row then
        local title, year = xOf(row, "ع"), xOf(row, "9")
        S.check(title and year and year > title, "the year stands behind the title, as the line is read: " .. spelled(row))
    end
end

-- ── 2. Random lines ─────────────────────────────────────────────────────────
-- Every letter once in a line, and one pair of a kind, so a letter on the page
-- says which it is
local KINDS = { { "(", ")" }, { "[", "]" }, { "{", "}" } }
math.randomseed(981)
local function randomLine()
    local pool = {
        L = split("abcdefghijklmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ"), H = split("אבגדהוזחטיכלמנסעפצקרשת"),
        A = split("دذرزو"), N = split("123456789"), I = split("٣٤٥٦٧٨"),
    }
    local kinds, quotes = { 1, 2, 3 }, 0
    local function take(kind, n)
        local out = {}
        for _i = 1, math.min(n, #pool[kind]) do out[#out + 1] = table.remove(pool[kind], math.random(#pool[kind])) end
        return table.concat(out)
    end
    local function phrase(depth, quoted)
        local out = {}
        for _i = 1, math.random(1, depth == 0 and 5 or 3) do
            local r, word = math.random(100), nil
            if r <= 28 then word = take("L", math.random(2))
            elseif r <= 46 then word = take("H", math.random(2))
            elseif r <= 56 then word = take("A", 1)
            elseif r <= 66 then word = take("N", math.random(2))
            elseif r <= 69 then word = take("I", 1)
            elseif r <= 90 and #kinds > 0 then
                local k = KINDS[table.remove(kinds, math.random(#kinds))]
                word = k[1] .. phrase(depth + 1, quoted) .. k[2]
            elseif r <= 96 and not quoted and quotes < 1 then
                quotes = quotes + 1
                word = '"' .. phrase(depth + 1, true) .. '"'
            else word = ({ ",", ".", ":", "-" })[math.random(4)] end
            out[#out + 1] = word
            if math.random(4) > 1 then out[#out + 1] = " " end
        end
        return (table.concat(out):gsub("%s+$", ""))
    end
    return phrase(0, false)
end
local random = {}
while #random < 400 do
    local s = randomLine()
    if s:find("[%(%[{]") and Bidi.hasRTL(s) and s:find("%w") then random[#random + 1] = { s = s, rtl = math.random(2) == 1 } end
end
local PLAIN_CSS = "@page { margin: 0; font-family: 'Noto Sans'; } body { margin: 0; line-height: 1.3; } p { margin: 0; }"
-- (punctuation takes its own side beside a bracket: the letters say it all)
local function letters(chars)
    local out = {}
    for _i, c in ipairs(chars) do if not (c.ch or c):find("^[,.:\"-]$") then out[#out + 1] = c end end
    return out
end
local function tornLines(hold)
    local html = {}
    for i, c in ipairs(random) do html[i] = (c.rtl and '<p dir="rtl">' or "<p>") .. hold(c.s, c.rtl and "R" or "L") .. "</p>" end
    local rows = rowsOf(table.concat(html), PLAIN_CSS, nil, 26 * #random + 200)
    if #rows ~= #random then return nil, #rows end
    local torn, first = 0, nil
    for i, c in ipairs(random) do
        local row, text = letters(rows[i]), spelled(letters(split(c.s)))
        for _k, kind in ipairs(KINDS) do
            if inOnePiece(row, text, kind[1], kind[2]) == false then
                torn = torn + 1
                first = first or (c.rtl and "right-to-left: " or "left-to-right: ") .. c.s
                break
            end
        end
    end
    return torn, first
end
local without = tornLines(function(s) return s end)
local with, first = tornLines(Bidi._holdLine or function(s) return s end)
S.check(without ~= nil and without > 80, "random lines without the marks: a pair in pieces in " .. tostring(without) .. " of 400")
S.check(with == 0, "with them: in " .. tostring(with) .. (with ~= 0 and " (" .. tostring(first) .. ")" or ""))

-- ── 3. The chat window ──────────────────────────────────────────────────────
local ANSWER = ENGLISH[1] .. "\n\n" .. ENGLISH[5] .. "\n\n" .. ENGLISH[6] .. "\n\n" .. ARABIC[1] .. "\n\n" .. ARABIC[2]
local h = MessageHistory:new("system prompt")
h:addUserMessage("ctx", true)
h:addUserMessage("Which novel is it?", false)
h:addAssistantMessage(ANSWER, "model-x")
local config = { features = {} }
local v = Viewer:new{
    title = "brackets",
    text = h:createResultText(nil, config),
    configuration = config,
    original_history = h,
    _message_history = h,
    render_markdown_override = true,
}
UIManager:show(v)
S.settle()
UIManager:forceRePaint()
S.shot("bracket_pairs")
local box = v.scroll_text_w and v.scroll_text_w.htmlbox_widget
if S.check(box ~= nil and box.document ~= nil, "the chat opens in the Markdown view") then
    S.check(not v.text:find("\226\128[\142\143]"), "the chat's own text holds no mark")
    -- a finger on the bracket's first letter: what the widget hands over
    local function fingerOn(letters_before, letter)
        for _i, line in ipairs(HtmlSelection.readChars(box) or {}) do
            local run = {}
            for _j, c in ipairs(line) do
                local ch = util.unicodeCodepointToUtf8(c.c)
                run[#run + 1] = ch
                if ch == letter and table.concat(run):find(letters_before, 1, true) then
                    local at = { x = math.floor((c.x0 + c.x1) / 2), y = math.floor((c.y0 + c.y1) / 2) }
                    box.hold_start_pos, box.hold_end_pos = at, at
                    box:updateHighlight()
                    return box.highlight_text
                end
            end
        end
    end
    for _i, c in ipairs({ { "(196", "6", "(1969)" }, { "(ML", "M", nil }, { "(ML", "L", "(ML)" }, { "f(2", "2", "f(2)" }, { "[1", "1", "[1]" } }) do
        if c[3] then
            local got = fingerOn(c[1], c[2])
            S.check(got == c[3], "a finger on " .. c[3] .. " gives it, with no mark in it ("
                .. tostring(got):gsub("\226\128[\142\143]", "{mark}") .. ")")
        end
    end
    box:clearHighlight()
end
UIManager:close(v)
S.settle(1)

-- ── 4. The X-Ray card's footnote panel ──────────────────────────────────────
local body = "The author غسان كنفاني (أبو فايز) wrote " .. HAIFA .. " [1969] in one year."
local html, css, font_dir = XrayCard._footnotePage({ name = "Kanafani", kind = "Author", body = body, hint = "Tap for the entry's page" }, {})
local rows = rowsOf(html, "body { margin: 0; line-height: 1.3; font-family: 'Noto Sans'; } " .. css, font_dir)
local row
for _i, r in ipairs(rows) do if spelled(r):find("wrote", 1, true) then row = r end end
S.check(row ~= nil and inOnePiece(row, body, "(", ")") and inOnePiece(row, body, "[", "]"),
    "the X-Ray card's panel keeps its brackets in one piece: " .. (row and spelled(row) or "no such row"))

S.finish()
