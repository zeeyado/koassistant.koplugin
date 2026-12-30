--[[
Russian case endings for the X-Ray's name matcher.

An X-Ray names an entry in the nominative ("Путь мага огня"); the book
declines it ("Путём мага огня", "Михаилу"). The matcher compares whole words,
so without this every declined mention is missed.

A name is compiled once into tokens: each Russian word becomes the word itself
plus a few { stem, endings } pairs picked by how the word ends. No dictionary:
the paradigm tables below are the school ones, with the common fleeting vowels
(огонь - огня, клинок - клинка, Соловей - Соловья). A word with any letter
that Russian has not (Latin, digits, the Ukrainian ones) stays literal, so other
scripts match exactly as before. A name of another Cyrillic language written in
letters Russian has too (Bulgarian "Иван") is read as a Russian one.

A stem that changes in another way (ребёнок - дети) is missed; IRREGULAR holds
the few that are common in names. Pure Lua, no KOReader modules.
]]

local WordForms = {}

WordForms.YE, WordForms.YO = "е", "ё"

-- A run of Cyrillic letters, those of other languages too (Kazakh қ, Ukrainian ґ)
local WORD = "^[\208-\211][\208-\211\128-\191]*()"

local function endings(s)
    local e = { list = {}, set = {} }
    for ending in s:gmatch("%S+") do
        local w = ending == "-" and "" or ending -- "-" is the bare stem
        if not e.set[w] then
            e.set[w] = true
            e.list[#e.list + 1] = w
        end
    end
    return e
end

local ADJ = endings("ый ий ой ая яя ое ее ые ие ого его ому ему ым им ом ем ую юю ою ею ей ых их ыми ими")
local ADJ_POSSESSIVE = endings("ий ья ье ьи ьего ьему ьим ьем ьей ью ьих ьими") -- лисий, волчий
local MASC = endings("а у ом е ы ов ам ами ах")
local MASC_VELAR = endings("а у ом е и ов ам ами ах")
local MASC_SIBILANT = endings("а у ом ем е и ей ам ами ах")
local MASC_TS = endings("а у ом ем е ы ов ев ам ами ах")
local SURNAME = endings("а у ым е ом ы ых ыми")
local SOFT = endings("я ю ем е и ей ью ям ями ях ам ами ах")
local YOT = endings("я ю ем е и ев ям ями ях")
local LOVE = endings("и ам ами ах") -- любовь, церковь
local FEM = endings("ы е у ой ою ам ами ах")
local FEM_HUSH = endings("и е у ой ою ей ею ам ами ах") -- after г к х ж ш ч щ
local FEM_TS = endings("ы е у ой ою ей ею ам ами ах")
local FEM_SOFT = endings("и е ю ей ею ь ям ями ях")
local FEM_MYA = endings("и е ю ей ею ям ями ях") -- without the bare ь: семя - семь
local FEM_YOT = endings("и е ю ей ею й ям ями ях")
local NEUT_MYA = endings("ени енем ена ен енам енами енах") -- пламя, имя
local NEUT = endings("а у ом е ам ами ах -")
local NEUT_SOFT = endings("я ю ем и й ям ями ях ей")
local NEUT_TS = endings("а у ем ам ами ах")
local PLURAL = endings("- а о я у ю ь й ом ем е ой ей ов ев ам ям ами ями ах ях")
local BARE = endings("-")
local CITIZENS = endings("е ам ами ах -") -- горожанин - горожане

local IRREGULAR = {
    ["лев"] = { "льв", MASC }, ["лед"] = { "льд", MASC }, ["пес"] = { "пс", MASC },
    ["лоб"] = { "лб", MASC }, ["рот"] = { "рт", MASC }, ["сон"] = { "сн", MASC },
    ["ров"] = { "рв", MASC }, ["мать"] = { "матер", SOFT }, ["дочь"] = { "дочер", SOFT },
}

local function chars(s)
    local t = {}
    for c in s:gmatch("%S+") do t[c] = true end
    return t
end
local VELAR, SIBILANT = chars("г к х"), chars("ж ш ч щ")
local VOWEL = chars("а е ё и о у ы э ю я")
local CONSONANT = chars("б в г д ж з к л м н п р с т ф х ц ч ш щ")

local function isRussian(w)
    return (w:gsub("\208[\144-\191]", ""):gsub("\209[\128-\143]", "")
        :gsub("\208\129", ""):gsub("\209\145", "")) == ""
end

--- The { stem, endings } pairs of one lowercase Russian word.
--- @param w string
--- @param single boolean the name is this one word: shorter stems and bare
---   stems are refused, a short word alone meets too many others ("Света" -
---   "свет")
local function wordAlts(w, single)
    local alts = {}
    local n = #w / 2 -- letters: every Russian letter is two bytes
    local function add(stem, e, min)
        if #stem / 2 >= (min or 2) then alts[#alts + 1] = { stem, e } end
    end
    local last, prev, third = w:sub(-2), w:sub(-4, -3), w:sub(-6, -5)
    local s1, s2 = w:sub(1, -3), w:sub(1, -5) -- without the last letter, the last two
    if n < 2 then return alts end
    local irr = IRREGULAR[w]
    if irr then add(irr[1], irr[2]) end
    if CONSONANT[last] then
        local e = VELAR[last] and MASC_VELAR or SIBILANT[last] and MASC_SIBILANT
            or last == "ц" and MASC_TS or MASC
        add(w, e)
        if n > 4 and ((last == "в" and (prev == "о" or prev == "е"))
                or (last == "н" and (prev == "и" or prev == "ы"))) then
            add(w, SURNAME)
        end
        if last == "н" and prev == "и" and third == "н" and n > 5 then add(w:sub(1, -5), CITIZENS) end
        -- Fleeting vowels
        if n >= 4 and (prev == "е" or prev == "ё" or prev == "о") then
            if last == "к" then
                add(s2 .. "к", MASC_VELAR, 3)
                if prev ~= "о" then add(s2 .. (VOWEL[third] and "йк" or "ьк"), MASC_VELAR, 3) end
            elseif last == "ц" and prev ~= "о" then
                add(s2 .. (VOWEL[third] and "йц" or third == "л" and "ьц" or "ц"), MASC_TS)
            elseif last == "л" or (last == "р" and prev ~= "о") then
                add(s2 .. last, MASC)
            end
        end
    elseif last == "ь" then
        add(s1, SOFT)
        local vowel = w:sub(-6, -5)
        if (vowel == "о" or vowel == "е") and n >= 4 then
            local stem = w:sub(1, -7) .. prev
            if prev == "н" or prev == "т" or prev == "л" then
                add(stem, SOFT)
            elseif prev == "в" and vowel == "о" then
                add(stem, LOVE)
            end
        end
    elseif last == "й" then
        add(s1, YOT)
        if prev == "ы" or prev == "и" or prev == "о" then add(s2, ADJ, 3) end
        if prev == "и" then add(s2, ADJ_POSSESSIVE, 3) end
        if prev == "е" and n >= 5 then add(s2 .. "ь", YOT) end
    elseif last == "а" then
        local hush = VELAR[prev] or SIBILANT[prev]
        add(s1, hush and FEM_HUSH or prev == "ц" and FEM_TS or FEM)
        -- The bare stem: a genitive plural ("сил"), a call by name ("Миш,").
        -- A short name alone takes it only after a letter that makes no other
        -- word of it ("Света" - "свет", "Тома" - "том")
        if not single or n >= 6 or SIBILANT[prev] or prev == "х" then add(s1, BARE) end
        if prev == "к" and CONSONANT[third] and n >= 5 then -- перчатка - перчаток
            add(s2 .. "ок", BARE)
            add(s2 .. "ек", BARE)
        end
    elseif last == "я" then
        add(s1, VOWEL[prev] and FEM_YOT or prev == "м" and FEM_MYA or FEM_SOFT)
        if prev == "а" or prev == "я" then add(s2, ADJ, 3) end
        if prev == "м" then add(s1, NEUT_MYA) end
    elseif last == "о" then
        -- "Мико", "Юко" do not decline; "Перо", "Ядро" do
        if n >= 5 or (n == 4 and prev ~= "к") then add(s1, NEUT, 3) end
    elseif last == "е" or last == "ё" then
        if prev == "о" or prev == "е" or prev == "ы"
            or (prev == "и" and (VELAR[third] or SIBILANT[third] or third == "н")) then add(s2, ADJ, 3) end
        if prev == "и" or prev == "ь" or prev == "л" or prev == "р" then
            add(s1, NEUT_SOFT, 3)
        elseif prev == "ц" or SIBILANT[prev] then
            add(s1, NEUT_TS, 3)
        end
    elseif last == "ы" or last == "и" then
        -- "Духи", "Ноды" are plurals; a short "Лиси" is a name of its own
        local name_like = single and last == "и" and not (VELAR[prev] or SIBILANT[prev])
        add(s1, PLURAL, name_like and 4 or 3)
        if prev == "к" and CONSONANT[third] and n >= 5 then
            add(s2 .. "ок", BARE)
            add(s2 .. "ек", BARE)
        end
    end
    return alts
end

local function commonPrefix(a, b)
    local i = 0
    while i < #a and i < #b and a:sub(i + 1, i + 2) == b:sub(i + 1, i + 2) do i = i + 2 end
    return a:sub(1, i)
end

local memo, memo_n = {}, 0
local MEMO_MAX = 6000

--- A name compiled for the matcher, or false when it has nothing to decline.
--- @param name string a normalized (case-folded) name
--- @return table|false { anchor = text every form starts with, [i] = string | { word, alts } }
function WordForms.compile(name)
    local c = memo[name]
    if c ~= nil then return c end
    c = false
    if name:find("[\208\209]") then
        local tokens, i, n, words = {}, 1, #name, 0
        while i <= n do
            local e = name:match(WORD, i)
            if e then
                words = words + 1
            else
                e = name:match("^[^\208-\211]+()", i) or i + 1
            end
            tokens[#tokens + 1] = name:sub(i, e - 1)
            i = e
        end
        local declined = false
        for k, t in ipairs(tokens) do
            if t:find("^[\208\209]") and isRussian(t) then
                local alts = wordAlts(t, words == 1 and #tokens == 1)
                if #alts > 0 then
                    tokens[k] = { t, alts }
                    declined = true
                end
            end
        end
        if declined then
            local first = tokens[1]
            local anchor = first
            if type(first) == "table" then
                anchor = first[1]
                for _i, a in ipairs(first[2]) do anchor = commonPrefix(anchor, a[1]) end
            end
            if anchor ~= "" then
                tokens.anchor = anchor
                c = tokens
            end
        end
    end
    if memo_n >= MEMO_MAX then memo, memo_n = {}, 0 end
    memo[name], memo_n = c, memo_n + 1
    return c
end

--- The text every form of a name starts with (the name itself when it does
--- not decline): the matcher's cheap "is it on this page at all" test.
function WordForms.anchor(name)
    local c = WordForms.compile(name)
    return c and c.anchor or name
end

local function wordIs(w, token)
    if w == token[1] then return true end
    for _i, a in ipairs(token[2]) do
        local stem = a[1]
        if w:sub(1, #stem) == stem and a[2].set[w:sub(#stem + 1)] then return true end
    end
    return false
end

--- Where a compiled name ends when it starts at byte s; nil when it does not.
local function matchAt(text, c, s)
    local p = s
    for _i, t in ipairs(c) do
        if type(t) == "string" then
            if text:sub(p, p + #t - 1) ~= t then return nil end
            p = p + #t
        else
            local e = text:match(WORD, p)
            if not (e and wordIs(text:sub(p, e - 1), t)) then return nil end
            p = e
        end
    end
    return p - 1
end

--- Every occurrence of a compiled name, in any case: { {start, end}, ... }.
--- @param text string normalized text
--- @param c table WordForms.compile
--- @param is_word function(text, pos, scan_back): the matcher's word test
function WordForms.spans(text, c, is_word)
    local out, pos = {}, 1
    while true do
        local s = text:find(c.anchor, pos, true)
        if not s then break end
        local e = (s == 1 or not is_word(text, s - 1, true)) and matchAt(text, c, s)
        if e and (e >= #text or not is_word(text, e + 1, false)) then
            out[#out + 1] = { s, e }
            pos = e + 1
        else
            pos = s + #c.anchor
        end
    end
    return out
end

--- Whether `query` is `name` in some case (both normalized).
function WordForms.same(name, query)
    if name == query then return true end
    local c = WordForms.compile(name)
    return c and matchAt(query, c, 1) == #query or false
end

-- Endings a word loses for the link key, longest first
local STRIP = { "ыми", "ими", "ого", "его", "ому", "ему", "ами", "ями", "ах", "ях", "ам", "ям",
    "ом", "ем", "ой", "ей", "ый", "ий", "ая", "яя", "ое", "ее", "ые", "ие", "ую", "юю", "ых", "их",
    "ов", "ев", "ью", "а", "я", "о", "е", "и", "ы", "у", "ю", "ь", "й" }
local ADJECTIVE = chars("ый ий ой ая яя ое ее ые ие ого его ому ему ую юю ых их ыми ими")

--- One key for the case and number forms of a NAME OF SEVERAL WORDS ("Пути
--- мага огня" and "Путь мага огня"): the head noun and the adjectives before
--- it lose their endings, the words after it stay as they are ("Дар мага" is
--- not "Дар магов"). A single word is returned as it is: "Александра" is a
--- form of "Александр" and a name of her own.
function WordForms.linkKey(name)
    if not name:find("^[\208\209]") or not name:find(" ", 1, true) then return name end
    local out, head = {}, false
    for w in name:gmatch("[^ ]+") do
        local cut = w
        if not head and isRussian(w) then
            for _i, e in ipairs(STRIP) do
                if #w - #e >= 6 and w:sub(-#e) == e then
                    cut = w:sub(1, -#e - 1)
                    head = not ADJECTIVE[e]
                    break
                end
            end
            if cut == w then head = true end
        else
            head = true
        end
        out[#out + 1] = cut
    end
    return table.concat(out, " ")
end

--- A regular expression for KOReader's search that finds a name in any case;
--- nil when it does not decline.
--- @param name string normalized name
--- @param emit function(s, word|nil): the pattern of a piece of text; word =
---   the number of the word the piece starts, for its capital
--- @param upper function(s)|nil the capitals of a text, for a case-sensitive
---   search: the endings are then found in capitals too
function WordForms.regex(name, emit, upper)
    local c = WordForms.compile(name)
    if not c then return nil end
    local out, word = {}, 1
    for i, t in ipairs(c) do
        if type(t) == "string" then
            local starts = i == 1 or (type(c[i - 1]) == "string" and c[i - 1]:sub(-1) == " ")
            out[#out + 1] = emit(t, starts and word or nil)
            local _s, spaces = t:gsub(" ", "")
            word = word + spaces
        else
            local starts = i == 1 or c[i - 1]:sub(-1) == " "
            local alts = { emit(t[1], starts and word or nil) }
            for _i, a in ipairs(t[2]) do
                local ends = table.concat(a[2].list, "|")
                if upper then ends = ends .. "|" .. upper(ends) end
                ends = ends:gsub("е", "[её]"):gsub("Е", "[ЕЁ]")
                alts[#alts + 1] = emit(a[1], starts and word or nil) .. "(?:" .. ends .. ")"
            end
            out[#out + 1] = "(?:" .. table.concat(alts, "|") .. ")"
        end
    end
    local letters = "[\\u0400-\\u04FF]"
    return "(?<!" .. letters .. ")" .. table.concat(out) .. "(?!" .. letters .. ")"
end

return WordForms
