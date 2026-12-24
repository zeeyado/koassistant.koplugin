--[[
The pictures and the judge of `lua tests/model_audit.lua --vision` (B085):

- a picture of an invented word and a number, drawn here, new for every
  request: a model that did not see it cannot answer
- how close an answer that should repeat a page's text comes to that text
- which of the facts asked for an answer holds

Pure Lua: no network, no KOReader, no picture library.
Tests: tests/unit/test_vision_probe.lua
]]

local VisionProbe = {}

--------------------------------------------------------------------------------
-- The drawn word
--------------------------------------------------------------------------------

-- Five by seven dots each. Only letters and digits that no reader takes for
-- another one (no O and 0, no I, 1 and L, no S and 5, no B and 8, no Z and 2).
local GLYPHS = {
    A = { ".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#" },
    E = { "#####", "#....", "#....", "####.", "#....", "#....", "#####" },
    U = { "#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###." },
    F = { "#####", "#....", "#....", "####.", "#....", "#....", "#...." },
    H = { "#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#" },
    K = { "#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#" },
    M = { "#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#" },
    N = { "#...#", "##..#", "#.#.#", "#.#.#", "#..##", "#...#", "#...#" },
    P = { "####.", "#...#", "#...#", "####.", "#....", "#....", "#...." },
    R = { "####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#" },
    T = { "#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.." },
    X = { "#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#" },
    ["3"] = { "#####", "....#", "...#.", "..##.", "....#", "#...#", ".###." },
    ["4"] = { "...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#." },
    ["6"] = { ".###.", "#....", "#....", "####.", "#...#", "#...#", ".###." },
    ["7"] = { "#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..." },
    ["9"] = { ".###.", "#...#", "#...#", ".####", "....#", "....#", ".###." },
    [" "] = { ".....", ".....", ".....", ".....", ".....", ".....", "....." },
}
local CONSONANTS, VOWELS, DIGITS = "FHKMNPRTX", "AEU", "34679"

local function pick(random, set)
    local n = random(#set)
    return set:sub(n, n)
end

--- An invented word and a number.
--- @param random function|nil  math.random's contract
--- @return string word, string number
function VisionProbe.newWord(random)
    random = random or math.random
    local word = pick(random, CONSONANTS) .. pick(random, VOWELS) .. pick(random, CONSONANTS)
        .. pick(random, VOWELS) .. pick(random, CONSONANTS)
    local number = ""
    for _i = 1, 4 do number = number .. pick(random, DIGITS) end
    return word, number
end

-- 32-bit exclusive or, in whatever Lua this runs
local bxor = (function()
    local ok, bit = pcall(require, "bit")
    if ok and type(bit) == "table" and type(bit.bxor) == "function" then
        return function(a, b) return bit.bxor(a, b) % 4294967296 end
    end
    return load("return function(a, b) return a ~ b end")()
end)()

local crc_table
local function crc32(data)
    if not crc_table then
        crc_table = {}
        for n = 0, 255 do
            local c = n
            for _k = 1, 8 do
                if c % 2 == 1 then
                    c = bxor(0xEDB88320, (c - 1) / 2)
                else
                    c = c / 2
                end
                c = math.floor(c)
            end
            crc_table[n] = c
        end
    end
    local c = 0xFFFFFFFF
    for i = 1, #data do
        c = bxor(crc_table[bxor(c % 256, data:byte(i))], math.floor(c / 256))
    end
    return bxor(c, 0xFFFFFFFF)
end

local function adler32(data)
    local a, b = 1, 0
    for i = 1, #data do
        a = (a + data:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return b * 65536 + a
end

local function u32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end

local function chunk(kind, data)
    return u32(#data) .. kind .. data .. u32(crc32(kind .. data))
end

--- A PNG file (grey, 8 bits, stored without packing) from rows of grey bytes.
--- @param w number, h number
--- @param rows table  h strings of w bytes
--- @return string
function VisionProbe.png(w, h, rows)
    local lines = {}
    for y = 1, h do lines[y] = "\0" .. rows[y] end
    local raw = table.concat(lines)
    local packed = { "\120\1" }
    for from = 1, #raw, 65535 do
        local part = raw:sub(from, from + 65534)
        local n = #part
        packed[#packed + 1] = string.char(from + 65535 > #raw and 1 or 0,
            n % 256, math.floor(n / 256), 255 - n % 256, 255 - math.floor(n / 256)) .. part
    end
    packed[#packed + 1] = u32(adler32(raw))
    return "\137PNG\r\n\26\n"
        .. chunk("IHDR", u32(w) .. u32(h) .. "\8\0\0\0\0")
        .. chunk("IDAT", table.concat(packed))
        .. chunk("IEND", "")
end

--- A line of the letters above as a picture, black on white.
--- @param text string
--- @param dot number|nil  one dot's side in pixels
--- @return string png, number w, number h
function VisionProbe.draw(text, dot)
    dot = dot or 6
    local margin = 4 * dot
    local w, h = #text * 6 * dot - dot + 2 * margin, 7 * dot + 2 * margin
    local blank = string.rep("\255", w)
    local rows = {}
    for y = 1, h do
        local row = math.floor((y - 1 - margin) / dot) + 1
        if row < 1 or row > 7 then
            rows[y] = blank
        elseif y > 1 and (y - 1 - margin) % dot ~= 0 then
            rows[y] = rows[y - 1]
        else
            local line = { string.rep("\255", margin) }
            for i = 1, #text do
                local glyph = assert(GLYPHS[text:sub(i, i)], "no such letter: " .. text:sub(i, i))
                for x = 1, 5 do
                    line[#line + 1] = string.rep(glyph[row]:sub(x, x) == "#" and "\0" or "\255", dot)
                end
                if i < #text then line[#line + 1] = string.rep("\255", dot) end
            end
            line[#line + 1] = string.rep("\255", margin)
            rows[y] = table.concat(line)
        end
    end
    return VisionProbe.png(w, h, rows), w, h
end

-- (defined with the judge below)
local distance

--- Whether an answer shows that the picture was seen: the word or the number is
--- in it, or the two come back with a letter or two wrong. All of it is
--- invented, so none of this happens by chance.
--- @return boolean seen, boolean exact
function VisionProbe.seen(answer, word, number)
    if type(answer) ~= "string" then return false, false end
    local flat = answer:upper():gsub("[^A-Z0-9]", "")
    local has_word = flat:find(word, 1, true) ~= nil
    local has_number = flat:find(number, 1, true) ~= nil
    local near = #flat <= 2 * #(word .. number) and distance(flat, word .. number) <= 3
    return has_word or has_number or near, has_word and has_number
end

--------------------------------------------------------------------------------
-- The judge of a page
--------------------------------------------------------------------------------

local function codepoints(text)
    local list = {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do list[#list + 1] = ch end
    return list
end

-- Arabic vowel marks (fathatan to sukun, the small alef). A letter's own two
-- marks (a shadda and its vowel) are written in either order.
local function isMark(ch)
    return (ch >= "\217\139" and ch <= "\217\146") or ch == "\217\176"
end

local SAME = {
    ["\226\128\152"] = "'", ["\226\128\153"] = "'", ["\226\128\156"] = '"', ["\226\128\157"] = '"',
    ["\226\128\147"] = "-", ["\226\128\148"] = "-", ["\226\128\144"] = "-", ["\226\128\145"] = "-",
    ["\194\160"] = " ", ["\194\173"] = "", ["\226\128\143"] = "", ["\226\128\142"] = "",
    ["\217\128"] = "",                              -- the Arabic stretch
    ["\194\185"] = "1", ["\194\178"] = "2", ["\194\179"] = "3",
}

--- A text as two readers of the same page would agree on it: one space between
--- words, straight quotes and dashes, a word cut at a line's end put together,
--- no Markdown marks, no \left and \right before a formula's brackets, Arabic
--- marks in one order.
--- @param text string
--- @param bare boolean|nil  true = without the Arabic marks
--- @return string
function VisionProbe.fold(text, bare)
    text = text:gsub("<sup>(.-)</sup>", "%1"):gsub("```%w*", ""):gsub("[%*#`_]", "")
    text = text:gsub("\\left%f[%A]", ""):gsub("\\right%f[%A]", "")
    text = text:gsub("(%a)%-%s*\n%s*(%l)", "%1%2")
    local out, marks = {}, {}
    local function settle()
        table.sort(marks)
        for _i, mark in ipairs(marks) do out[#out + 1] = mark end
        marks = {}
    end
    for _i, ch in ipairs(codepoints(text)) do
        if isMark(ch) then
            if not bare then marks[#marks + 1] = ch end
        else
            settle()
            out[#out + 1] = SAME[ch] or ch
        end
    end
    settle()
    text = table.concat(out):gsub("%s+", " ")
    return (text:gsub("^ ", ""):gsub(" $", ""))
end

--- How many letters have to be changed, added or taken out to make one text
--- the other.
distance = function(a, b)
    local s, t = codepoints(a), codepoints(b)
    if #s == 0 or #t == 0 then return math.max(#s, #t) end
    local before = {}
    for j = 0, #t do before[j] = j end
    for i = 1, #s do
        local now, ch = { [0] = i }, s[i]
        for j = 1, #t do
            local cost = ch == t[j] and before[j - 1] or before[j - 1] + 1
            if before[j] + 1 < cost then cost = before[j] + 1 end
            if now[j - 1] + 1 < cost then cost = now[j - 1] + 1 end
            now[j] = cost
        end
        before = now
    end
    return before[#t]
end
VisionProbe.distance = distance

-- The best place of `expect` in a longer answer would need a search; the prompt
-- asks for the text alone, so the two are held against each other whole.
local function wrongShare(expect, answer, bare)
    local want, got = VisionProbe.fold(expect, bare), VisionProbe.fold(answer, bare)
    return VisionProbe.distance(want, got) / math.max(1, #codepoints(want))
end

--- Judge one answer.
--- @param case table  `expect` = the page's text, or `facts` = strings (or lists of
---        accepted spellings) that a right answer holds
--- @param answer string|nil
--- @return number right  0 to 1
--- @return string note   what was wrong, in short
function VisionProbe.judge(case, answer)
    if type(answer) ~= "string" or answer == "" then return 0, "no answer" end
    if case.expect then
        local wrong = wrongShare(case.expect, answer)
        local note = string.format("%.1f%% of the letters wrong", wrong * 100)
        if case.expect:find("[\217\218]") then
            note = note .. string.format(", %.1f%% without the marks", wrongShare(case.expect, answer, true) * 100)
        end
        return math.max(0, 1 - wrong), note
    end
    local text = VisionProbe.fold(answer):lower():gsub("[%s\\{}$]", "")
    local missing, found = {}, 0
    for _i, fact in ipairs(case.facts) do
        local ways = type(fact) == "table" and fact or { fact }
        local hit = false
        for _j, way in ipairs(ways) do
            if text:find((VisionProbe.fold(way):lower():gsub("[%s\\{}$]", "")), 1, true) then hit = true end
        end
        if hit then found = found + 1 else missing[#missing + 1] = ways[1] end
    end
    return found / #case.facts, #missing == 0 and "every fact" or ("lacks " .. table.concat(missing, "; "))
end

-- (for the tests)
VisionProbe._crc32, VisionProbe._adler32 = crc32, adler32

return VisionProbe
