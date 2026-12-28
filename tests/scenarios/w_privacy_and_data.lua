-- Wiki shots for the Privacy and Data page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)

local ui = S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose()

-- Settings → Privacy & Data open
S.menuPath({ "KOAssistant", "Privacy & Data" })
S.check((S.menuRows()[1] or ""):find("^Preset") ~= nil, "Privacy & Data opens on its preset")
S.wiki("privacy-data-menu.png")

-- The Trusted Providers dialog with Ollama ticked
S.menuTap("Trusted Providers")
S.menuTap({ "^Trusted Providers: " })
S.tap("☐ Ollama")
W.scrollTo("☑ Ollama")
S.check(S.find("☑ Ollama") ~= nil, "Ollama is ticked")
S.wiki("trusted-providers-dialog.png")
S.closeAll()

-- Book Settings → Privacy & Data, one row set to Never for this book
local BookSettings = require("koassistant.books.book_settings")
W.bookDS():saveSetting(BookSettings.KEY_HIGHLIGHTS_SHARING, false)
BookSettings.showPrivacyConfig({ plugin = S.plugin, ui = ui })
S.settle()
S.note("book privacy:", table.concat(S.texts(), " | "))
S.wiki("book-privacy-overrides.png")
S.closeAll()

-- Quick Actions with Emoji Action Indicators on. The book's Never from the
-- shot above comes off first: a kind set to Never carries no mark, and this
-- picture shows the marks.
W.bookDS():delSetting(BookSettings.KEY_HIGHLIGHTS_SHARING)
W.features({ enable_emoji_icons = true, enable_emoji_panel_icons = true, enable_data_access_indicators = true })
S.plugin:onKOAssistantQuickActions()
S.settle()
S.note("quick actions:", table.concat(S.texts(), " | "))
S.wiki("data-access-indicators.png")
S.closeAll()

-- Quick Actions again with the book's text on Never for all books: the actions
-- that need it carry the crossed-out mark, the ones that can do without it no
-- mark for it.
W.features({ enable_book_text_extraction = "never" })
S.plugin:onKOAssistantQuickActions()
S.settle()
S.note("quick actions, the book's text on Never:", table.concat(S.texts(), " | "))
do
    local crossed = require("koassistant.ui.mark_font").CROSSED.book_text
    local with = {}
    for _idx, t in ipairs(S.texts()) do
        if type(t) == "string" and t:find(crossed, 1, true) then with[#with + 1] = t:gsub(" *" .. crossed, "") end
    end
    table.sort(with)
    S.check(table.concat(with, ", "):find("X%-Ray") ~= nil and S.find("Quiz") ~= nil,
        "what needs the text is crossed out, what can do without it has no mark (" .. table.concat(with, ", ") .. ")")
end
S.wiki("crossed-out-marks.png")
S.closeAll()

S.finish()
