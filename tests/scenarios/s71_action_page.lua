--[[
An action's page in KOReader's own list (B571): the one page that took the place
of the details window, Quick Edit, the three steps and the settings window.

On KOReader's real widgets (what the rows say and what each pick stores is
tests/unit/test_action_editor.lua's):

- a long press in Manage Actions opens it, "Edit…" in the long press on an
  action's button does too, and its X leads back to where it was opened: the
  list with the pencil of what was edited, the highlight menu with the passage;
- the words under its title take the room they need and no more, and the rows
  keep the height every other page's have;
- the value at the right never costs a row its name, however long either is;
- a pick shows on the page at once, on the page of the list the reader is on, and
  the last line of an edited row's list puts that row back to its default; a row
  that says Yes or No turns at a tap;
- the window an answer opens in stands there whether the Minimal Popup comes first
  or not; the last heading takes a finger's tap and says what its rows are;
- it fills a turned screen and is on the same rows there;
- the prompt's box: Insert... opens above the keyboard and puts its placeholder
  into the text; a changed prompt is not thrown away without a question;
- a built-in's prompt: every default text comes out of KOReader's text box as it
  went in (opened and saved it is no change), the default opens above the
  keyboard and goes back into the box, and Reset All says that the written one goes;
- a new action: one box, then the prompt, then its page; turned off, it stands
  in no menu.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local UIManager, Screen = S.UIManager, S.Screen

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    favorite_models = { { provider = "anthropic", model = "claude-opus-5-6" } },
    _emoji_font_offered = true })
W.preSetting("custom_actions", { {
    text = "What this passage would have meant to a reader of its own time, and to one of ours",
    context = "highlight", prompt = "Who would have understood {highlighted_text}, and how?", enabled = true,
} })
S.open("Mock Series 3")
W.prose(4)
local service = S.plugin.action_service
local PENCIL = require("koassistant.core.constants").SIGNS.edited

-- The page on top, or nil
local function page()
    local top = S.top()
    return top and top.item_table and top.item_table[1] and top.item_table[1].row and top or nil
end
-- A row of it, as it is drawn: KOReader's item, and what it says
local function row(id)
    for _idx, item in ipairs(page().item_table) do
        if item.row.id == id then return item end
    end
end
local function value(id) return row(id).row.value end
local function tapRow(id)
    page():onMenuSelect(row(id))
    S.settle()
    UIManager:forceRePaint()
end
local function goTo(id)
    local p = page()
    for i, item in ipairs(p.item_table) do
        if item.row.id == id then p:onGotoPage(math.ceil(i / p.perpage)) end
    end
    S.settle()
end
-- The texts KOReader has drawn in the rows of the list on top, cut or whole
local function drawn(menu)
    local out = {}
    for _idx, item in ipairs(menu.item_group) do
        local shown, seen = {}, {}
        local function walk(w, depth)
            if type(w) ~= "table" or seen[w] or depth > 12 then return end
            seen[w] = true
            if type(w.text) == "string" and w.getSize and w.face then
                shown[#shown + 1] = { text = w.text, cut = w.isTruncated and w:isTruncated() or false, width = w:getSize().w }
            end
            for i = 1, #w do walk(w[i], depth + 1) end
        end
        walk(item[1], 0)
        if #shown > 0 then out[#out + 1] = shown end
    end
    return out
end
local function close()
    S.top():onCloseAllMenus()
    S.settle()
    UIManager:forceRePaint()
end

-- ── From Manage Actions ─────────────────────────────────────────────────────

-- KOReader opens its main menu anew at a turn, over whatever stands above it: it
-- is closed first, so that the turn below meets the page
S.menuPath({ "KOAssistant", "Actions & Prompts", "Manage Actions" })
local list = S.top()
S.closeMenu()
S.check(list.item_table ~= nil and page() == nil, "Manage Actions is a list")
local function listed(id)
    for _idx, item in ipairs(list.item_table) do
        if item.prompt and item.prompt.id == id then return item end
    end
end
local list_page
for i, item in ipairs(list.item_table) do
    if item.prompt and item.prompt.id == "explain" then list_page = math.ceil(i / list.perpage) end
end
list:onGotoPage(list_page)
S.settle()
local plain_height = list.item_dimen.h
local explain_before = listed("explain").text
list:onMenuHold(listed("explain"))
S.settle()
UIManager:forceRePaint()
local p = page()
S.check(p ~= nil and p.title == "Explain", "a long press on Explain opens its page")
S.shot("explain")
S.check(p.title_bar.info_text == service:getAction("highlight", "explain").description,
    "what it does stands under the title")
S.check(math.abs(p.item_dimen.h - plain_height) <= plain_height / 6, "the rows are as high as the list's: "
    .. p.item_dimen.h .. " and " .. plain_height)
S.check(p.dimen.w == Screen:getWidth() and p.dimen.h == Screen:getHeight(), "it fills the screen")
S.check(p.page_num <= 3, "on " .. p.page_num .. " pages")

-- Every row drawn whole: its name first of all
local function whole(what)
    local cut = {}
    for n = 1, page().page_num do
        page():onGotoPage(n)
        S.settle()
        UIManager:forceRePaint()
        for _idx, texts in ipairs(drawn(page())) do
            for _j, t in ipairs(texts) do
                if t.text ~= "" and (t.cut or t.width <= 0) then cut[#cut + 1] = t.text end
            end
        end
    end
    page():onGotoPage(1)
    S.settle()
    S.check(#cut == 0, what .. ": no row is cut by KOReader" .. (#cut > 0 and " (" .. table.concat(cut, " | ") .. ")" or ""))
end
whole("Explain")

-- A pick counts at once and shows where the reader is
S.check(value("web") == "Off" and row("web").mandatory_dim ~= true, "Web search: Off, the action's own")
S.check(value("model") == "Not set" and row("model").mandatory_dim == true, "Model: " .. value("model") .. ", in grey")
tapRow("web")
S.check(table.concat(S.texts(), " | ") == "○ Not set | ○ On | ● Off | Cancel",
    "a tap opens its choices: " .. table.concat(S.texts(), " | "))
S.shot("web")
S.tap("○ On")
S.check(page() == p and value("web") == "On" and row("web").text == PENCIL .. " Web search", "the page shows the pick, and that it is edited")
tapRow("web")
S.check(table.concat(S.texts(), " | ") == "○ Not set | ● On | ○ Off (default) | Reset to Default | Cancel",
    "now the list ends with the way back: " .. table.concat(S.texts(), " | "))
S.shot("web_edited")
S.tap("Reset to Default")
S.check(page() == p and value("web") == "Off" and row("web").text == "Web search", "one tap, and the row is its default again")
tapRow("web")
S.tap("○ On")
-- The window an answer opens in is named whether the popup comes first or not
S.check(value("window") == "Chat window" and value("popup") == "No", "Answer opens in: " .. value("window") .. ", Uses Minimal Popup: " .. value("popup"))
tapRow("popup")
S.check(page() == p and value("window") == "Chat window" and value("popup") == "Yes", "one tap, and the popup comes first: " .. value("window")
    .. ", " .. value("popup"))
S.shot("popup_first")
tapRow("window")
S.check(S.top().title:find("A tap on it there opens this window.", 1, true) ~= nil and S.find("● Chat window") ~= nil,
    "its list says what the window is then for: " .. S.top().title:gsub("\n", " / "))
S.shot("window")
S.tap("Cancel")
tapRow("popup")
S.check(value("popup") == "No", "a second tap, and it does not")
-- The last heading, tapped by a finger where it stands
goTo("may_use")
UIManager:forceRePaint()
do
    local spot
    for i = (p.page - 1) * p.perpage + 1, math.min(#p.item_table, p.page * p.perpage) do
        if p.item_table[i].row.id == "may_use" then spot = p.item_group[i - (p.page - 1) * p.perpage] end
    end
    local at = spot and spot.dimen
    S.check(at ~= nil and at.y > 0, "the heading stands on the page")
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = require("ui/time").now(),
        pos = require("ui/geometry"):new{ x = at.x + math.floor(at.w / 3), y = at.y + math.floor(at.h / 2), w = 0, h = 0 } }))
    S.settle(1)
    UIManager:forceRePaint()
    S.check(S.top() ~= p and tostring(S.top().text):find("^Yes: the action may use this, if Privacy & Data in Settings allows it too%.") ~= nil
        and S.top().text:find("What you add yourself with Ctx or Attach goes along too.", 1, true) ~= nil,
        "and says what its rows are: " .. tostring(S.top().text):gsub("\n", " / "))
    S.shot("may_use")
    UIManager:close(S.top())
    S.settle()
end
goTo("notebook")
local at = p.page
S.check(at > 1, "Notebook is on page " .. at)
tapRow("notebook")
S.check(S.top().ok_callback ~= nil, "a Yes for what the prompt has no place for asks first: " .. tostring(S.top().text))
S.shot("no_place")
UIManager:close(S.top())
S.settle()
S.check(row("notebook").text == "Notebook" and value("notebook") == "No", "and nothing is switched on without one: " .. value("notebook"))
tapRow("around")
S.check(p.page == at and row("around").text == PENCIL .. " Surrounding Context" and value("around") == "No",
    "a row turns on the page it is on: " .. row("around").text .. ", " .. value("around"))
S.shot("second")
tapRow("around")
S.check(row("around").text == "Surrounding Context" and value("around") == "Yes", "and back: " .. value("around"))

-- A turned screen, as KOReader tells it on Android
local function turn(mode)
    Screen:setRotationMode(mode)
    for _i, event in ipairs({ "SetDimensions", "ScreenResize", "RedrawCurrentPage" }) do
        UIManager:broadcastEvent(Event:new(event, Screen:getSize()))
    end
    S.settle()
    UIManager:forceRePaint()
end
goTo("notebook")
local first = p.item_table[(p.page - 1) * p.perpage + 1].row.id
turn(1)
S.check(Screen:getWidth() > Screen:getHeight() and p.dimen.w == Screen:getWidth(), "it fills the turned screen")
local here = false
for i = (p.page - 1) * p.perpage + 1, math.min(#p.item_table, p.page * p.perpage) do
    if p.item_table[i].row.id == first then here = true end
end
S.check(here, "and shows the row that was on top (" .. first .. ")")
S.check(p.title_bar.info_text ~= nil, "the words under the title too")
S.shot("turned")
turn(0)

-- Its menu, then back to the list
p.onLeftButtonTap()
S.settle()
UIManager:forceRePaint()
S.check(table.concat(S.texts(), " | "):find("^Duplicate | Reset All to Default… | "), "its ☰: " .. table.concat(S.texts(), " | "))
S.shot("menu")
UIManager:close(S.top())
S.settle()
close()
S.check(S.top() == list, "the X leads back to the list")
S.check(list.page == list_page, "on the page it was on")
local explain_after = listed("explain").text
S.check(explain_after ~= explain_before and explain_after:find(PENCIL, 1, true) ~= nil, "Explain has its pencil there: " .. explain_after)

-- A name and a prompt far longer than the row
for _idx, item in ipairs(list.item_table) do
    if item.prompt and item.prompt.source == "ui" then
        list:onMenuHold(item)
        S.settle()
        UIManager:forceRePaint()
        break
    end
end
S.check(page() ~= nil and page() ~= p, "the page of an action of the reader's own")
S.shot("own")
whole("a very long name")
S.check(row("prompt") ~= nil and row("name") ~= nil and row("context") ~= nil, "with its name, what it works on and its prompt")
close()

-- Pages with rows the others do not have
for _idx, id in ipairs({ "explain_in_context", "translate", "dictionary", "analyze_highlights", "analyze_library", "xray" }) do
    list:onMenuHold(listed(id))
    S.settle()
    page():onGotoPage(page().page_num)
    UIManager:forceRePaint()
    S.shot("page_" .. id)
    whole(page().title)
    close()
end

-- What Automatic means for an action stands above its list
list:onMenuHold(listed("thematic_connection"))
S.settle()
tapRow("web")
S.check(S.find("● Automatic") ~= nil and S.top().title:find("Automatic: off, except for a paper and for an answer made without the book's text.", 1, true) ~= nil,
    "Thematic Connection's web search: " .. S.top().title:gsub("\n", " / "))
S.shot("web_automatic")
S.tap("Cancel")
tapRow("model")
S.shot("model")
S.tap("Cancel")
close()

-- The buttons have pages too; the pictures' says a lot under its title
list:onMenuHold(listed("image_gen"))
S.settle()
UIManager:forceRePaint()
S.check(page().perpage >= 3, "Generate Image: " .. page().perpage .. " rows beside its long description")
S.shot("image")
whole("Generate Image")
close()

-- The box a prompt is written in, whatever stands above it
local function box()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w.getInputText then return w end
    end
end

-- The question on top answered with yes (KOReader's: its callback, then it closes)
local function yes()
    local question = S.top()
    question.ok_callback()
    UIManager:close(question)
    S.settle()
    UIManager:forceRePaint()
end

-- ── A built-in's prompt ─────────────────────────────────────────────────────

local Fields = require("koassistant.prompts.action_fields")
local shipped = Fields.promptText(require("koassistant.prompts.actions").getById("explain"))
list:onMenuHold(listed("explain"))
S.settle()
UIManager:forceRePaint()
S.check(value("prompt") == "Default", "Explain's prompt: " .. value("prompt"))
tapRow("prompt")
S.check(box() ~= nil and box():getInputText() == shipped, "a tap opens it in a box, the default text")
S.shot("builtin_prompt")
local other, tried = {}, 0
for _i, context in ipairs({ "highlight", "book", "library", "general" }) do
    for _j, a in ipairs(require("koassistant.prompts.actions").getForContext(context)) do
        local text = not Fields.promptIsFixed(a) and Fields.promptText(a)
        if text then
            tried = tried + 1
            box():setInputText(text)
            if box():getInputText() ~= text then other[#other + 1] = a.id end
        end
    end
end
S.check(tried > 50 and #other == 0, "each of the " .. tried .. " shipped prompts comes out of the box as it went in"
    .. (#other > 0 and ": not " .. table.concat(other, ", ") or ""))
box():setInputText("Say {highlighted_text} as a captain would.")
S.tap("Default Prompt")
S.check(table.concat(S.texts(), " | ") == "Close | Use Default Prompt", "the default opens above the box and its keyboard: "
    .. table.concat(S.texts(), " | "))
S.shot("builtin_original")
S.tap("Use Default Prompt")
S.check(S.top().ok_callback ~= nil, "what was typed is not saved: a question first")
S.shot("builtin_original_question")
yes()
S.check(S.find("Use Default Prompt") == nil and S.find("Insert...") ~= nil, "back in the box")
S.check(box():getInputText() == shipped, "with the default in it")
S.shot("builtin_original_back")
box():setInputText("Say {highlighted_text} as a captain would.")
S.tap("Save")
S.check(page() ~= nil and value("prompt") == "Edited" and row("prompt").text:find(PENCIL, 1, true) ~= nil, "saved: " .. value("prompt"))
S.shot("builtin_edited")
page().onLeftButtonTap()
S.settle()
S.tap("Reset All to Default…")
S.check(tostring(S.top().text):find("the one you wrote is deleted", 1, true) ~= nil, "Reset says so first: " .. tostring(S.top().text))
S.shot("builtin_reset")
yes()
S.check(value("prompt") == "Default" and service:getAction("highlight", "explain").prompt == nil, "reset: " .. value("prompt"))
tapRow("web")
S.tap("○ On")
close()

-- ── A new action ────────────────────────────────────────────────────────────

S.tap("+ Add Action")
S.check(S.top() ~= list, "a box opens")
box():setInputText("Where it comes from")
S.shot("new")
S.tap("Works on: Selected text ▾")
S.check(S.find("● Selected text") ~= nil, "what it works on")
S.shot("works_on")
S.tap("○ A book")
S.check(box():getInputText() == "Where it comes from", "the name stays")
S.tap("Works on: A book ▾")
S.tap("○ Selected text")
S.tap("Prompt →")
box():addTextToInput("Where does this word come from? ")
S.tap("Insert...")
S.settle()
S.check(table.concat(S.texts(), "\n"):find("^Selected Text") ~= nil, "Insert... opens above the box and its keyboard")
S.shot("insert")
S.tap({ "^Selected Text" })
S.check(box():getInputText():find("{highlighted_text}", 1, true) ~= nil, "the placeholder is in the text: " .. box():getInputText())
S.shot("prompt")
S.tap("Create")
S.check(page() ~= nil and page().title == "Where it comes from", "its page opens")
S.shot("created")
local made = service:getAction(nil, page().item_table[1].row and (function()
    for _idx, a in ipairs(S.plugin.settings:readSetting("custom_actions")) do
        if a.text == "Where it comes from" then return a.id end
    end
end)())
S.check(made ~= nil and made.prompt == "Where does this word come from? {highlighted_text}" and made.enabled ~= false, "and it is stored")

-- Its prompt changed and Cancel: a question first
tapRow("prompt")
box():setInputText("Something else entirely.")
S.tap("Cancel")
S.check(S.top().text ~= nil and S.find("Something else entirely.") == nil and S.top().ok_callback ~= nil, "a changed prompt is not thrown away without a question")
S.shot("leave")
yes()
S.check(page() ~= nil and service:getAction(nil, made.id).prompt == made.prompt, "left: the prompt is as it was")

-- Off: in no menu
tapRow("menus")
S.tap("☐ Highlight menu")
S.shot("menus")
S.tap("Close")
S.check(value("menus"):find("Highlight menu", 1, true) ~= nil, "In menus: " .. value("menus"))
tapRow("on")
S.check(value("menus") == "none while it is off", "off: " .. value("menus"))
S.shot("off")
tapRow("on")
close()
S.closeAll()

-- ── From a button of the highlight menu ─────────────────────────────────────

W.select(12, 9)
local menu = W.highlightMenu()
S.hold({ "^Explain" })
S.check(S.find("Edit…") ~= nil and S.top().text:find("\nRun once:$") ~= nil, "the long press on Explain's button: "
    .. S.top().text:gsub("\n", " / ") .. " | " .. table.concat(S.texts(), " | "))
S.shot("held")
S.tap("Edit…")
S.check(page() ~= nil and page().title == "Explain", "Edit… opens its page, over the book")
S.check(value("web") == "On", "with what was picked before")
tapRow("web")
S.tap("○ Off (default)")
close()
S.check(S.top() == menu or S.find("Where it comes from") ~= nil, "the X leads back to the menu on the passage")
S.check(S.ui.highlight.selected_text ~= nil, "and the passage is still picked")
S.shot("back")
S.closeAll()
S.finish()
