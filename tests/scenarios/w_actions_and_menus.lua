-- Wiki shots for the Actions and Menus page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    favorite_models = { { provider = "anthropic", model = "claude-opus-5-5" },
        { provider = "anthropic", model = "claude-haiku-5-5" } } })
-- One action made in the plugin (★, a book action that reads the position:
-- [reading]) and one built-in book action with an edit (⚙), so the three
-- marks share a page of Manage Actions
W.preSetting("custom_actions", { {
    text = "Where Was I?", context = "book", use_reading_progress = true,
    prompt = "In a few lines, remind me where I am in {title}: {reading_progress}.",
} })
W.preSetting("builtin_action_overrides", { ["book:xray"] = { temperature = 0.4 } })

local ui = S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose(12)
local PromptsManager = require("koassistant.ui.prompts_manager")

-- Manage Actions: the page with the ★ action (and the ⚙ one before it)
local pm = PromptsManager:new(S.plugin)
pm:show()
S.settle()
local list = S.top()
local star_page
for i, it in ipairs(list.item_table or {}) do
    if type(it.text) == "string" and it.text:find("★", 1, true) and not it.text:find("= custom", 1, true) then
        star_page = math.floor((i - 1) / list.perpage) + 1
        break
    end
end
if star_page then list:onGotoPage(star_page) end
S.settle()
S.note("manage actions page", tostring(star_page), ":", table.concat(S.texts(), " | "):sub(1, 400))
S.wiki("actionmanager.png")

-- Hold a built-in: its page, with one thing changed (⚙ on its row)
local ActionEditor = require("koassistant.ui.action_editor")
local service = S.plugin.action_service
local explain = service:getAction("highlight", "explain")
service:setBuiltinEdits(explain, { enable_web_search = true })
ActionEditor.open(pm, service:getAction("highlight", "explain"))
S.settle()
S.note("a built-in's page:", table.concat(S.texts(), " | "))
S.wiki("action_page.png")
service:setBuiltinEdits(explain, nil)   -- the menus below show it as it ships
S.closeAll()

-- An action of the reader's own: the same page, with its name and its prompt
local own = service:addUserAction({
    text = "Explain for a Child", context = "highlight", enabled = true,
    description = "For reading together.", include_book_context = true,
    prompt = "Explain this passage in words a ten-year-old knows:\n\n{highlighted_text}",
})
service:addToHighlightMenu(own)
ActionEditor.open(pm, service:getAction("highlight", own))
S.settle()
S.note("an own action's page:", table.concat(S.texts(), " | "))
S.wiki("action_page_own.png")
service:removeFromHighlightMenu(own)
service:deleteUserAction(own)
S.closeAll()

-- Settings → Menus & Buttons → Highlight Menu Actions
S.menuPath({ "KOAssistant", "Menus & Buttons", "Highlight Menu Actions" })
S.note("highlight menu actions:", table.concat(S.texts(), " | "):sub(1, 400))
S.wiki("highlight_menu_manager.png")
S.closeAll()

-- The highlight menu, then a long-press on one of its actions
W.select(2, 14)
W.highlightMenu()
require("koassistant.ui.action_hold").show(S.plugin, explain,
    { surface = "highlight", run = function() end })
S.settle()
S.note("hold menu:", table.concat(S.texts(), " | "))
S.wiki("action_hold_menu.png")
S.closeAll()

-- The model button first in the highlight menu, its list open
W.select(2, 14)
W.highlightMenu()
S.tap({ "^🤖 " })
S.note("model list:", table.concat(S.texts(), " | "))
S.wiki("model_button_list.png")
S.closeAll()

-- The Quick Answer button beside it, turned on: the marks of the actions that
-- take it (put back as it was: the next page may share this home)
S.plugin.action_service:addToHighlightMenu("quick_switch")
W.select(2, 14)
W.highlightMenu()
S.tap({ "Quick Answer: Off$" })
S.note("Quick Answer on:", table.concat(S.texts(), " | "))
S.wiki("quick_answer_button.png")
S.tap({ "Quick Answer: On$" })
S.plugin.action_service:removeFromHighlightMenu("quick_switch")
S.closeAll()

S.finish()
