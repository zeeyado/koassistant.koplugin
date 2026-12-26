-- Wiki shots for the Types of Text page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    -- two words typed for other texts
    own_work_types = { "Lecture notes", "Sermon" } })
local BookSettings = require("koassistant.books.book_settings")

-- The Type picker from Book Settings, a listed Type picked for this text
S.open(S.shotsBook("nonfiction") or "Mock Series 3")
W.prose(70)
W.bookDS():saveSetting(BookSettings.KEY_TYPE, "article")
BookSettings.show({ plugin = S.plugin, ui = S.ui })
S.settle()
S.tap({ "^Type: Article" })
S.settle()
S.note("type picker:", table.concat(S.texts(), " | "))
S.wiki("type-picker.png")
S.finish()
