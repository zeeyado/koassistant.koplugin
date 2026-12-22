-- Wiki shots for the Privacy and Data page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)

local ui = S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose()

-- Settings → Privacy & Data open
S.menuPath({ "KOAssistant", "Privacy & Data" })
S.check((S.menuRows()[1] or ""):find("^Trusted Providers") ~= nil, "Privacy & Data opens on Trusted Providers")
S.wiki("privacy-data-menu.png")

-- The Trusted Providers dialog with Ollama ticked
S.menuTap({ "^Trusted Providers" })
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

-- The input window of a selection with its Web chip turned on: who searches,
-- and who does not (the crossed-out marks). A provider that can search, with
-- a key that never leaves the run.
W.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_web_search = false, quick_answer_default = false })
W.select(12, 9)
W.highlightMenu()
S.tap({ "^Chat/Action" })
S.tap({ "^🌐 OFF" })
S.note("the window with Web on:", table.concat(S.texts(), " | "))
S.check(S.find("Explain " .. require("koassistant.ui.mark_font").CROSSED.web) ~= nil,
    "with the Web chip on, an action that never searches carries the crossed-out mark")
S.wiki("crossed-out-marks.png")
S.closeAll()

S.finish()
