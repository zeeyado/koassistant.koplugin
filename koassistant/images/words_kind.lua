--[[--
Whether the reader's own words say how a picture is made (B1007): "a photo of
an owl", "a knight, oil painting", "a fox in watercolor", "ein Foto von einem
Fuchs". Such words win over the Style setting. An image model handed both
draws one of the two, whichever it likes, so the app settles it before it
asks: the style is left out of the request, and the picture popup's Style
button says so and can put it back for that picture.

Only the medium counts (a photo, a painting, a drawing, a cartoon). What the
picture is of or for (a map, a poster, a portrait, a storyboard) goes with a
style and decides nothing here.

English is read by its grammar: the medium at the start, before "of" or a
comma ("two old black and white photos of ..."); before a noun ("a cartoon
fox"); alone after a comma ("..., oil painting"); and in "as a ...", "in ...
style", "painted in ...". The app's other languages by their words for these
things, where a request has them: among the first three words, or the last
where the language puts them last. A miss costs little: the Style setting is
used and shown, as for any other words.

Pure: a text in, the words that say it out.
]]

local WordsKind = {}

local function set(text)
    local out = {}
    for w in text:gmatch("%S+") do out[w] = true end
    return out
end

-- English: the media, in one word and in more than one
local MEDIUM = set([[
    photo photos photograph photographs snapshot snapshots polaroid polaroids selfie headshot mugshot
    screenshot daguerreotype painting paintings watercolor watercolors watercolour watercolours gouache
    fresco mosaic tapestry drawing drawings sketch sketches doodle illustration illustrations cartoon
    cartoons caricature comic comics manga anime engraving engravings etching etchings woodcut woodcuts
    linocut linocuts lithograph lithographs collage render rendering claymation
]])
local PHRASES = { "film still", "movie still", "comic strip", "comic book", "graphic novel", "pixel art", "line art",
    "vector art", "concept art", "digital art", "pop art", "clip art", "ascii art", "stained glass",
    "woodblock print", "block print", "screen print", "oil portrait", "pencil portrait", "ink portrait",
    "charcoal portrait", "oil on canvas", "ink on paper", "charcoal on paper", "pencil on paper" }
local PLURAL = set("photos photographs snapshots polaroids paintings watercolors watercolours drawings sketches "
    .. "illustrations cartoons comics engravings etchings woodcuts linocuts lithographs")
-- What may stand between the medium and "of": "a watercolor picture of"
local CARRIER = set("print prints style picture pictures image images artwork art portrait portraits page panel "
    .. "strip cover poster postcard window")
-- What a person can also be doing: "a girl drawing with chalk" is no drawing
local DOING = set("painting drawing engraving etching rendering")
local DOING_MODS = set([[
    oil acrylic watercolor watercolour gouache ink pen pencil charcoal chalk crayon pastel line digital hand
    finger cave wall miniature landscape portrait botanical scientific technical architectural anatomical
    old antique ancient vintage simple detailed beautiful dark small large big quick rough medieval renaissance
    baroque rococo romantic impressionist impressionistic expressionist surreal surrealist cubist abstract
    classical realistic photorealistic colorful colourful monochrome minimal minimalist japanese chinese dutch
    flemish italian french spanish persian indian russian victorian gothic modern naive moody dramatic soft fine
    childish famous original wood copper steel 3d computer architect
]])
DOING_MODS["black and white"], DOING_MODS["pen and ink"] = true, true
-- Before a noun they say how it is drawn ("a cartoon fox"), unless the noun
-- is a thing or a person that deals in them ("an anime convention")
local ADJECTIVE = set("cartoon anime manga watercolor watercolour photorealistic hyperrealistic photographic claymation 3d")
local ADJECTIVE_PHRASES = { "photo realistic", "hyper realistic", "pixel art" }
local NOT_DRAWN = set([[
    artist artists painter painters illustrator fan fans club shop store studio class lesson convention festival
    exhibition gallery set box palette paper brush brushes kit book books album shirt mug printer glasses movie
    film cinema plate
]])
-- What a picture's words go on with after the medium; "in" is looked at apart
local FOLLOWS = set([[
    of showing shows depicting about from by with where that which featuring taken shot made done drawn painted
    von vom de du des d del della di da do dos av af van over om sobre
]])
local SURELY = set("of showing shows depicting von vom de du des d del della di do av af van")
local IN_LOOK = set([[
    style manner black color colors colour colours sepia monochrome grayscale greyscale oil oils ink pencil
    watercolor watercolour watercolors pastel pastels charcoal
]])
IN_LOOK["black and white"] = true
local ARTICLE = set("a an the one two three four some several another my ein eine einen une un una uno en et ett een um uma")
-- Words that end a run of adjectives
local STOP = set([[
    a an the of in on at by with from to into onto and or but is are was were be that which who whose where when
    while as like his her their my your our its this these those near under over behind beside between through
    across after before during against along around for without inside outside upon above below off up down
    holding looking having
]])
-- "I would like", "please draw me"
local LEAD = set([[
    please can could would will you i we want need like id d ll us me draw make create generate give show get do
    paint produce render design let lets have see to
]])
local MADE = set("painted drawn sketched done rendered illustrated made engraved etched")
local MATERIAL = set([[
    oil oils ink pencil pencils charcoal chalk crayon crayons watercolor watercolors watercolour watercolours
    pastel pastels gouache acrylic acrylics pen
]])
local IN_ALONE = set("watercolor watercolors watercolour watercolours oils gouache claymation")
-- "a church in the Gothic style" is a church, not a way to draw one
local BUILT = set([[
    dress dressed clothes clothing clothed costume suit hair hairstyle house houses building buildings built room
    garden church cathedral castle palace temple villa bridge furniture decorated furnished
]])

-- The other languages. Before what it shows, or after an article and an
-- adjective: among the first three words. The first list also ends a compound
-- ("Bleistiftzeichnung", "oljemaleri").
local COMPOUND = set([[
    foto fotografie schnappschuss gemälde aquarell zeichnung skizze karikatur holzschnitt linolschnitt radierung
    kupferstich lithografie lithographie
    fotografi maleri akvarell tegning skisse illustrasjon tegneserie tresnitt kobberstikk litografi
    målning teckning skiss karikatyr träsnitt etsning kopparstick
    schilderij aquarel tekening schets illustratie karikatuur houtsnede
]])
-- (an award, a signature, a note: compounds of another sense)
local NO_COMPOUND = set([[
    auszeichnung bezeichnung kennzeichnung aufzeichnung unterzeichnung betegning undertegning anteckning
    beteckning underteckning förteckning handtekening aantekening ondertekening
]])
local FIRST = set([[
    photographie peinture aquarelle dessin croquis esquisse estampe fusain
    fotografía pintura acuarela dibujo boceto ilustración caricatura cómic historieta grabado xilografía litografía
    fotografia dipinto acquerello acquarello disegno schizzo bozzetto illustrazione fumetto incisione xilografia litografia
    aquarela aguarela desenho esboço ilustração gravura xilogravura
    zdjęcie akwarela rysunek szkic ilustracja karykatura komiks drzeworyt rycina
    fotka malba olejomalba akvarel kresba skica ilustrace karikatura dřevoryt rytina
    фото фотография фотографию снимок акварель рисунок набросок эскиз иллюстрация иллюстрацию карикатура
    карикатуру комикс гравюра гравюру литография
    фотографія фотографію світлина світлину знімок малюнок начерк ілюстрація ілюстрацію комікс
    valokuva maalaus öljymaalaus akvarelli vesivärimaalaus piirros lyijykynäpiirros luonnos kuvitus sarjakuva
    lukisan sketsa ilustrasi karikatur komik
    عکس نقاشی آبرنگ کاریکاتور كاريكاتير
]])
local FIRST_PHRASES = { "bande dessinée", "banda desenhada", "obraz olejny",
    "ảnh chụp", "bức ảnh", "tranh sơn dầu", "tranh màu nước", "phác họa", "truyện tranh", "minh họa",
    "صورة فوتوغرافية", "لوحة زيتية", "لوحة مائية", "بالألوان المائية", "رسم كاريكاتوري", "رسم كرتوني",
    "رسمة كرتونية" }
-- After what it shows ("ketun valokuva", "狐狸的照片"): what a part of the
-- request ends with. Thai has it in front, with no space after it.
local LAST = { "valokuva", "maalaus", "piirros", "akvarelli", "sarjakuva",
    "fotoğraf", "fotoğrafı", "karikatürü", "suluboya", "suluboyası", "çizimi", "eskizi", "gravürü",
    "फोटो", "फ़ोटो", "पेंटिंग", "स्केच", "कार्टून", "रेखाचित्र",
    "ফটো", "ফটোগ্রাফ", "আলোকচিত্র", "পেইন্টিং", "স্কেচ", "কার্টুন",
    "فوٹو", "پینٹنگ", "خاکہ", "کارٹون",
    "사진", "유화", "수채화", "연필화", "스케치", "일러스트", "만화", "판화", "수묵화",
    "写真", "油絵", "水彩画", "鉛筆画", "スケッチ", "イラスト", "漫画", "マンガ", "版画", "水墨画", "墨絵",
    "照片", "相片", "摄影", "攝影", "油画", "油畫", "水彩畫", "素描", "速写", "插画", "插畫", "漫畫", "版畫",
    "木刻", "水墨畫" }
local THAI = { "ภาพถ่าย", "รูปถ่าย", "ภาพวาด", "ภาพสีน้ำ", "ภาพเขียน", "การ์ตูน" }

-- The other languages' words as the text's words are compared (folded once)
local others
local function foldedOthers()
    if others then return others end
    local fold = require("koassistant.xray.xray_parser").matchNormalize
    local function keys(t)
        local out = {}
        for w in pairs(t) do out[fold(w)] = true end
        return out
    end
    local function list(t)
        local out = {}
        for i, w in ipairs(t) do out[i] = fold(w) end
        return out
    end
    others = { compound = keys(COMPOUND), no_compound = keys(NO_COMPOUND), first = keys(FIRST),
        first_phrases = list(FIRST_PHRASES), last = list(LAST), thai = list(THAI) }
    return others
end

-- Marks that end a part of the request, and marks that only stand around a
-- word: each written over with as many bytes, so every place stays the text's
local BREAKS = { "،", "؛", "।", "、", "。", "，", "：", "；", "！", "？", "—", "–", "…" }
local AROUND = { "’", "‘", "“", "”", "„", "«", "»", "「", "」", "『", "』" }

-- The request in parts (between two marks of punctuation), each a list of
-- { low = the word as compared, s, e = its place in the text, n = which word
-- of the part it is, the pieces of a hyphenated one ("Schwarz-Weiß-Foto")
-- counting as one }
local function partsOf(text)
    local s = text
    for _idx, m in ipairs(BREAKS) do s = s:gsub(m, "." .. (" "):rep(#m - 1)) end
    for _idx, m in ipairs(AROUND) do s = s:gsub(m, (" "):rep(#m)) end
    s = s:gsub(" %- ", " . "):gsub("['\"/%*_#]", " "):gsub("[,;:!%?%(%)%[%]\r\n]", ".")
    local fold = require("koassistant.xray.xray_parser").matchNormalize
    local parts = {}
    for from, part in s:gmatch("()([^%.]+)") do
        local words, n = {}, 0
        for at, whole in part:gmatch("()(%S+)") do
            n = n + 1
            for in_at, w in whole:gmatch("()([^%-]+)") do
                local start = from + at + in_at - 2
                local low = fold(w)
                if low == "&" then low = "and" end
                local last = #words
                -- "black and white", "pen and ink", "b&w": one adjective
                if last >= 2 and words[last].low == "and"
                        and ((low == "white" and words[last - 1].low == "black")
                            or (low == "ink" and words[last - 1].low == "pen")) then
                    words[last] = nil
                    words[last - 1].low = words[last - 1].low .. " and " .. low
                    words[last - 1].e = start + #w - 1
                else
                    if low == "b&w" then low = "black and white" end
                    words[last + 1] = { low = low, s = start, e = start + #w - 1, n = n }
                end
            end
        end
        if #words > 0 then parts[#parts + 1] = words end
    end
    return parts
end

-- How many words from i are one of the phrases (0: none)
local function phraseAt(words, i, phrases)
    for _idx, p in ipairs(phrases) do
        local n, all = 0, true
        for w in p:gmatch("%S+") do
            if not (words[i + n] and words[i + n].low == w) then
                all = false
                break
            end
            n = n + 1
        end
        if all then return n end
    end
    return 0
end

-- The medium at i: where it ends (with what may stand behind it), and
-- whether it can also be somebody doing it. nil when there is none.
local function mediumAt(words, i)
    local n = phraseAt(words, i, PHRASES)
    local doing = false
    if n == 0 then
        local w = words[i] and words[i].low
        if not w then return nil end
        if w == "still" and words[i + 1] and words[i + 1].low == "from" then return i, false end
        if not MEDIUM[w] then return nil end
        n, doing = 1, DOING[w] == true
    end
    local last = i + n - 1
    while words[last + 1] and (CARRIER[words[last + 1].low] or MEDIUM[words[last + 1].low]) do
        last = last + 1
        doing = DOING[words[last].low] == true
    end
    return last, doing
end

-- Whether what comes after place i goes on as a picture's words do. Second
-- value: nobody could be doing it instead ("a drawing of", never "drawing with")
local function goesOn(words, i)
    local nxt = words[i + 1] and words[i + 1].low
    if not nxt then return true, false end
    if FOLLOWS[nxt] then return true, SURELY[nxt] == true end
    if nxt == "in" then
        for k = 2, 4 do
            if words[i + k] and IN_LOOK[words[i + k].low] then return true, false end
        end
    end
    return false
end

-- The medium after up to `most` adjectives from place i on: the place of its
-- first and of its last word. adjective = a medium before a noun counts too.
local function namedFrom(words, i, most, adjective)
    local known = true
    for k = i, i + most do
        local w = words[k] and words[k].low
        if not w then return nil end
        local last, doing = mediumAt(words, k)
        if last then
            local on, surely = goesOn(words, last)
            if on and (surely or not doing or known) then return i, last end
        end
        if adjective then
            local n = phraseAt(words, k, ADJECTIVE_PHRASES)
            if n == 0 and ADJECTIVE[w] then n = 1 end
            local noun = n > 0 and words[k + n] and words[k + n].low
            if noun and not STOP[noun] and not NOT_DRAWN[noun] and not FOLLOWS[noun] and not MEDIUM[noun] then
                return i, k + n - 1
            end
        end
        if STOP[w] then return nil end
        known = known and DOING_MODS[w] == true
    end
    return nil
end

local function skipArticle(words, i)
    if words[i] and ARTICLE[words[i].low] then return i + 1 end
    return i
end

-- "a photo of", "please draw me an old oil painting of", "a cartoon fox"
local function atTheStart(words)
    local i = 1
    while words[i] do
        local first, last = namedFrom(words, skipArticle(words, i), 4, true)
        if first then return first, last end
        if not LEAD[words[i].low] then return nil end
        i = i + 1
    end
    return nil
end

-- "..., black and white photo", "..., anime style": a part that is nothing
-- else. With an article it may be one more thing in the picture ("a lamp, a
-- photo"), and so may a plural; a lone "painting" may be what somebody does.
local function aloneInPart(words)
    if #words > 6 or ARTICLE[words[1].low] then return nil end
    for _idx, w in ipairs(words) do
        if PLURAL[w.low] or (w.low:find("ly$") and w.low ~= "curly") then return nil end
    end
    if #words == 1 and DOING[words[1].low] then return nil end
    if words[#words].low == "style" and #words > 1 and #words <= 5 and not STOP[words[#words - 1].low] then
        return 1, #words
    end
    if #words == 1 and ADJECTIVE[words[1].low] then return 1, 1 end
    local n = phraseAt(words, 1, ADJECTIVE_PHRASES)
    if n > 0 and n == #words then return 1, n end
    local first, last = namedFrom(words, 1, 3)
    if first and last == #words then return first, last end
    return nil
end

-- "as an oil painting", "in a cartoon style", "in the style of ...",
-- "painted in oils", "photorealistic", wherever they stand
local function anywhere(words)
    for i, w in ipairs(words) do
        local low, before = w.low, words[i - 1] and words[i - 1].low
        if low == "photorealistic" or low == "hyperrealistic" or low == "photorealism" then return i, i end
        if phraseAt(words, i, { "photo realistic", "hyper realistic" }) > 0 then return i, i + 1 end
        if low == "as" then
            local first, last = namedFrom(words, skipArticle(words, i + 1), 3)
            if first then return first, last end
        elseif low == "in" and words[i + 1] then
            if IN_ALONE[words[i + 1].low] then return i, i + 1 end
            if phraseAt(words, i + 1, { "pixel art" }) > 0 then return i, i + 2 end
            if not (before and BUILT[before]) then
                for k = i + 1, i + 5 do
                    local at = words[k] and words[k].low
                    if not at then break end
                    if at == "style" or at == "manner" then
                        -- "in the style of" and whose; "in anime style"
                        if words[k + 1] and words[k + 1].low == "of" then return i, math.min(#words, k + 4) end
                        if at == "style" and k > i + 1 and not ARTICLE[words[k - 1].low] then return i, k end
                        break
                    end
                    if STOP[at] and not ARTICLE[at] then break end
                end
            end
        elseif MADE[low] and words[i + 1] and (words[i + 1].low == "in" or words[i + 1].low == "with") then
            for k = i + 2, i + 4 do
                if words[k] and MATERIAL[words[k].low] then return i, k end
            end
        end
    end
    -- "..., style of ..."
    if phraseAt(words, 1, { "style of" }) > 0 and words[3] then return 1, math.min(#words, 5) end
    return nil
end

-- The app's other languages: the first three words, or the end of a part
local function inOthers(parts)
    local o = foldedOthers()
    local words = parts[1]
    for i = 1, #words do
        if words[i].n > 3 then break end
        local low = words[i].low
        if o.first[low] then return words, i, i end
        if not o.no_compound[low] then
            for w in pairs(o.compound) do
                if #low >= #w and low:sub(-#w) == w then return words, i, i end
            end
        end
        local n = phraseAt(words, i, o.first_phrases)
        if n > 0 then return words, i, i + n - 1 end
    end
    for _idx, w in ipairs(o.thai) do
        if words[1].low:sub(1, #w) == w then return words, 1, 1, w end
    end
    for _idx, part in ipairs(parts) do
        local low = part[#part].low
        for _j, w in ipairs(o.last) do
            if #low >= #w and low:sub(-#w) == w then return part, #part, #part, w end
        end
    end
    return nil
end

--- The words of a request that say how the picture is made, as the reader
--- typed them ("old black and white photo", "oil painting", "Foto"), or nil
--- when none do.
--- @param text string|nil what the reader typed
--- @return string|nil
function WordsKind.of(text)
    if type(text) ~= "string" or not text:find("%S") then return nil end
    local parts = partsOf(text)
    if #parts == 0 then return nil end
    local words, first, last = parts[1], atTheStart(parts[1])
    if not first then
        for i, part in ipairs(parts) do
            -- "Style: 1990s anime"
            if #part == 1 and part[1].low == "style" and parts[i + 1] and #parts[i + 1] <= 8 then
                words, first, last = parts[i + 1], 1, #parts[i + 1]
                break
            end
            if i > 1 then first, last = aloneInPart(part) end
            if not first then first, last = anywhere(part) end
            if first then
                words = part
                break
            end
        end
    end
    local short
    if not first then
        words, first, last, short = inOthers(parts)
        if not words then return nil end
    end
    -- (a word glued to what it shows, in a language without spaces: itself)
    if short then return short end
    return (text:sub(words[first].s, words[last].e):gsub("%s+", " "))
end

return WordsKind
