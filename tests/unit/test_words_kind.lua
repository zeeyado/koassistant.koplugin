--[[
Unit tests for koassistant/images/words_kind.lua (B1007): which words of a
picture request say how the picture is made, so that they win over the Style
setting. A table of requests as people type them, each with the words that
count, or false where none do.

Run: lua tests/run_tests.lua --unit
]]

package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")

local WordsKind = require("koassistant.images.words_kind")

local TestRunner = { passed = 0, failed = 0 }

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  ✗ %s: %s", name, tostring(err)))
    end
end

function TestRunner:assertEquals(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "Values not equal",
            tostring(expected), tostring(actual)), 2)
    end
end

-- { request, the words that say it | false }
local function each(rows)
    local wrong = {}
    for _idx, row in ipairs(rows) do
        local got = WordsKind.of(row[1])
        if got ~= (row[2] or nil) then
            wrong[#wrong + 1] = string.format("%q: expected %s, got %s", row[1], tostring(row[2]), tostring(got))
        end
    end
    if #wrong > 0 then error("\n      " .. table.concat(wrong, "\n      "), 0) end
end

print("\n=== WordsKind (B1007) ===")

TestRunner:test("the medium at the start, before what the picture is of", function()
    each({
        { "a photo of an owl on a lighthouse in a storm", "photo" },
        { "A photo of an owl.", "photo" },
        { "photo of an owl", "photo" },
        { "Photo: an owl on a lighthouse", "Photo" },
        { "a photo", "photo" },
        { "two old black and white photos of a harbour", "old black and white photos" },
        { "a black-and-white photograph of a miner", "black-and-white photograph" },
        { "a b&w photo of a miner", "b&w photo" },
        { "an oil painting of a storm at sea", "oil painting" },
        { "an oil painting, a ship in a storm", "oil painting" },
        { "a watercolor of a fox", "watercolor" },
        { "a watercolour painting of a fox", "watercolour painting" },
        { "a pencil sketch of a horse", "pencil sketch" },
        { "a pen and ink drawing of a mill", "pen and ink drawing" },
        { "a child's drawing of a house", "child's drawing" },
        { "a cartoon of an owl hunting", "cartoon" },
        { "a comic strip about a cat", "comic strip" },
        { "a comic book page of two knights fighting", "comic book page" },
        { "an illustration of a fox", "illustration" },
        { "a children's book illustration of a fox", "children's book illustration" },
        { "a woodcut print of a whale", "woodcut print" },
        { "a movie still of two men on a train", "movie still" },
        { "a cinematic film still of a soccer player", "cinematic film still" },
        { "a still from a 1970s film: a man at a phone box", "still" },
        { "a 3D render of a castle", "3D render" },
        { "pixel art of a dragon", "pixel art" },
        { "an engraving showing the siege", "engraving" },
        { "a photo taken at night of an empty road", "photo" },
        { "a photo in black and white of a miner", "photo" },
        { "a painting in the style of Vermeer of a girl reading", "painting" },
        { "a painting by a child", "painting" },
        { "an old painting", "old painting" },
        { "I'd like a photo of an owl", "photo" },
        { "please draw me a cartoon of an owl", "cartoon" },
        { "Can you make an oil painting of my street?", "oil painting" },
        { "a selfie of two hikers on a summit", "selfie" },
        { "a stained glass window showing a saint", "stained glass window" },
    })
end)

TestRunner:test("a medium before a noun", function()
    each({
        { "a cartoon fox", "cartoon" },
        { "cartoon fox riding a bicycle", "cartoon" },
        { "a cute cartoon fox", "cute cartoon" },
        { "an anime girl with blue hair", "anime" },
        { "a watercolor fox in the snow", "watercolor" },
        { "a photorealistic owl", "photorealistic" },
        { "a photo-realistic owl", "photo-realistic" },
        { "a pixel art dragon", "pixel art" },
        { "a 3d castle on a cloud", "3d" },
        { "draw a cartoon dog", "cartoon" },
    })
end)

TestRunner:test("a medium alone after a comma", function()
    each({
        { "a knight in the rain, oil painting", "oil painting" },
        { "an owl on a lighthouse, photo", "photo" },
        { "an owl on a lighthouse, black and white photo", "black and white photo" },
        { "a knight, digital art", "digital art" },
        { "a knight, anime style", "anime style" },
        { "a market in Cairo, Van Gogh style", "Van Gogh style" },
        { "a knight; pencil sketch", "pencil sketch" },
        { "a knight in the rain. Film still.", "Film still" },
        { "a dragon, highly detailed, photorealistic", "photorealistic" },
        { "a portrait of my aunt, oil on canvas", "oil on canvas" },
        { "a knight - watercolor", "watercolor" },
        { "a knight in the rain\nwoodcut", "woodcut" },
        { "An owl.\n\nStyle: 1990s anime", "1990s anime" },
    })
end)

TestRunner:test("the medium said inside the request", function()
    each({
        { "a fox in watercolor", "in watercolor" },
        { "a fox as a watercolor", "watercolor" },
        { "the ferryman as an oil painting", "oil painting" },
        { "the ferryman drawn in ink", "drawn in ink" },
        { "a portrait painted in oils", "painted in oils" },
        { "a village in the style of Van Gogh", "in the style of Van Gogh" },
        { "a village street in a cartoon style", "in a cartoon style" },
        { "a street in anime style at night", "in anime style" },
        { "a wolf in pixel art", "in pixel art" },
        { "make the fox photorealistic", "photorealistic" },
        { "a knight, style of a medieval tapestry", "style of a medieval tapestry" },
    })
end)

TestRunner:test("words that name no medium leave the Style to the setting", function()
    each({
        { "a soccer player", false },
        { "an owl on a lighthouse in a storm", false },
        { "a map of the island", false },
        { "a poster that says HOLLOWMERE", false },
        { "a portrait of the captain", false },
        { "a storyboard of a cat stealing a fish", false },
        { "a picture of a fox", false },
        { "an image of a fox in the snow", false },
        { "a silhouette of a man against the sunset", false },
        { "", false },
        { "   ", false },
        { "...", false },
    })
end)

TestRunner:test("a medium that is part of the scene is no medium of the picture", function()
    each({
        { "a man with a photo of his wife", false },
        { "a girl holding a photo of her brother", false },
        { "a photo album on a table", false },
        { "a photo booth with two girls in it", false },
        { "a photographer on a cliff", false },
        { "a painting hanging on a wall", false },
        { "a painting on a wall", false },
        { "a fallen drawing on the floor", false },
        { "a boy painting a fence", false },
        { "a girl drawing with chalk on the pavement", false },
        { "a woman painting by the river", false },
        { "a woman by the window, painting", false },
        { "a monk in the scriptorium, quietly drawing", false },
        { "on the desk: a lamp, a photo, a letter", false },
        { "a room with books, photographs, letters", false },
        { "a comic actor on stage", false },
        { "a comic book hero on a roof", false },
        { "a cartoon artist at work", false },
        { "a manga shop in Tokyo", false },
        { "an anime convention", false },
        { "a 3d printer in a workshop", false },
        { "a watercolor set on a desk", false },
        { "the still water of a lake", false },
        { "a church in the Gothic style", false },
        { "a dress in the style of the 1920s", false },
        { "a couple dancing in style", false },
        { "a letter in ink", false },
    })
end)

TestRunner:test("the app's other languages, by their words for it", function()
    each({
        { "ein Foto von einem Fuchs im Schnee", "Foto" },
        { "ein altes Schwarz-Weiß-Foto von einem Hafen", "Foto" },
        { "eine Bleistiftzeichnung von einer Mühle", "Bleistiftzeichnung" },
        { "ein Cartoon von einer Eule", "Cartoon" },
        { "et foto av en rev i snøen", "foto" },
        { "et oljemaleri av en storm", "oljemaleri" },
        { "en tegneserie om en katt", "tegneserie" },
        { "ett gammalt foto av en hamn", "foto" },
        { "een foto van een vos", "foto" },
        { "une photo d'un renard", "photo" },
        { "une peinture d'un orage", "peinture" },
        { "una foto de un zorro", "foto" },
        { "una fotografia di una volpe", "fotografia" },
        { "uma aquarela de uma raposa", "aquarela" },
        { "zdjęcie lisa na śniegu", "zdjęcie" },
        { "fotka lišky ve sněhu", "fotka" },
        { "фото лисы на снегу", "фото" },
        { "фотографія лисиці на снігу", "фотографія" },
        { "valokuva ketusta lumessa", "valokuva" },
        { "ketun valokuva", "valokuva" },
        { "foto seekor rubah di salju", "foto" },
        { "một bức ảnh chụp con cáo", "bức ảnh" },
        { "صورة فوتوغرافية لثعلب في الثلج", "صورة فوتوغرافية" },
        { "عکس یک روباه در برف", "عکس" },
        { "karda bir tilkinin fotoğrafı", "fotoğrafı" },
        { "बर्फ में लोमड़ी की फोटो", "फोटो" },
        { "তুষারে শেয়ালের ফটো", "ফটো" },
        { "برف میں لومڑی کی فوٹو", "فوٹو" },
        { "눈 속의 여우 사진", "사진" },
        { "雪の中の狐の写真", "写真" },
        { "一张狐狸在雪中的照片", "照片" },
        { "狐狸在雪中,水彩画", "水彩画" },
        { "ภาพถ่ายของสุนัขจิ้งจอกในหิมะ", "ภาพถ่าย" },
        -- and words that only sound like them, or stand in the scene
        { "ein Fuchs im Schnee", false },
        { "ein Fotograf in Paris", false },
        { "ein Mann mit einem Foto von seiner Frau", false },
        { "eine Auszeichnung für den Sieger", false },
        { "en handtekening op een brief", false },
        { "et bilde av en rev", false },
        { "un zorro en la nieve", false },
        { "лиса на снегу", false },
        { "写真を持つ少女", false },
        { "صورة ثعلب في الثلج", false },
    })
end)

TestRunner:test("anything that is no text", function()
    TestRunner:assertEquals(WordsKind.of(nil), nil)
    TestRunner:assertEquals(WordsKind.of(7), nil)
    TestRunner:assertEquals(WordsKind.of("a photo of \255\254 broken bytes"), "photo")
end)

print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
