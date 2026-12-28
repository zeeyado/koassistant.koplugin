--[[
The settings in their order (B1077), drawn by KOReader's own menu.

What stands where is unit-tested (tests/unit/test_settings_order.lua). Here:

- in KOReader's Tools menu the first page of KOAssistant holds the ten rows a tap opens,
  the next two pages the settings;
- in the plugin's own Settings window every page is one screen (Privacy & Data has two),
  with its name whole in the bar and no row cut short, whatever the setting is on; the
  same for every list of choices;
- the way back: the name in the bar is the page's again, and a tap on a panel's door opens
  its page.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = S.UIManager
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local Schema = require("koassistant.ui.settings_schema")
local SettingsManager = require("koassistant.ui.settings_manager")
local SettingsWindow = require("koassistant.ui.settings_window")

S.features({ provider = "anthropic", model = "claude-sonnet-5-6", api_keys = { anthropic = "fixture-key" },
    enable_emoji_icons = true, enable_emoji_panel_icons = true, _emoji_font_offered = true })
S.open("Mock Series 3")

local function shown(menu, page)
    local out = {}
    for i = (page - 1) * menu.perpage + 1, math.min(page * menu.perpage, #menu.item_table) do
        out[#out + 1] = (tostring(S.itemText(menu.item_table[i])):gsub("^[\128-\255]+[\128-\255%s]*%s", ""))
    end
    return table.concat(out, " | ")
end
-- The rows on the screen whose words do not fit
local function cut(menu)
    local out = {}
    for _idx, row in ipairs(menu.item_group) do
        if row.text_truncated then out[#out + 1] = tostring(S.itemText(row.item)) end
    end
    return out
end
local function add(list, more)
    for _idx, one in ipairs(more) do list[#list + 1] = one end
end

-- ── KOReader's Tools menu ───────────────────────────────────────────────────
S.menuPath({ "KOAssistant" })
local menu = S.menu()
S.check(menu.page_num == 3, "KOAssistant in KOReader's menu has three pages (" .. menu.page_num .. ")")
S.check(shown(menu, 1) == "Quick Settings | Quick Actions | Book Chat/Action | Book Hub | General Chat/Action | Library Chat/Action"
    .. " | Chat History | Browse Notebooks | Browse Artifacts | Groups", "the first: what a tap opens: " .. shown(menu, 1))
S.check(shown(menu, 2) == "Search Settings | Model & Keys | How the AI Answers | Answer Windows | Text Selection | Dictionary | Translate"
    .. " | Minimal Popup | X-Ray | Images", "the second: the AI and what it does: " .. shown(menu, 2))
S.check(shown(menu, 3) == "Reading & Library | Saving & Exporting | Language | Privacy & Data | Actions & Prompts | Menus & Buttons"
    .. " | Setup Wizard | Backup, Sync & Reset | Advanced | About & Updates", "the third: the reader's things and the plugin's own: " .. shown(menu, 3))
for page = 1, 3 do
    menu:updateItems(page)
    S.settle()
    S.shot("koreader_menu_" .. page)
end
S.closeMenu()

-- ── Every page and every list, in the plugin's own window ───────────────────
local pages, lists, turned, words, names, nameless = 0, 0, {}, {}, {}, {}
local function look(id, is_page)
    local window = SettingsWindow.show(S.plugin, id)
    S.settle()
    UIManager:forceRePaint()
    local title = SettingsWindow.titleOf(window)
    local name = TextWidget:new{ text = title or "", face = Font:getFace("smalltfont") }
    if not title or title == "KOAssistant Settings" then nameless[#nameless + 1] = id end
    if name:getSize().w > window.width - 2 * window.bar.icon_widgets[1]:getSize().w then names[#names + 1] = tostring(title) end
    name:free()
    if window.page_num > 1 then turned[#turned + 1] = id .. " (" .. window.page_num .. ")" end
    for page = 1, window.page_num do
        if page > 1 then
            window:updateItems(page)
            UIManager:forceRePaint()
        end
        add(words, cut(window))
        if is_page then S.shot("page_" .. id .. (page > 1 and "_" .. page or "")) end
    end
    window:closeMenu()
    S.settle()
end
local function walk(items)
    for _idx, item in ipairs(items) do
        if not item.door then
            if item.items then
                pages = pages + 1
                look(item.id, true)
                walk(item.items)
            elseif item.options then
                lists = lists + 1
                look(item.id, false)
            end
        end
    end
end
walk(Schema.settings)
S.check(pages >= 45 and lists >= 40, "every page and every list was opened (" .. pages .. " pages, " .. lists .. " lists)")
S.check(#nameless == 0, "each says its name in the bar" .. (#nameless > 0 and "; not: " .. table.concat(nameless, ", ") or ""))
S.check(#names == 0, "and whole" .. (#names > 0 and "; too long: " .. table.concat(names, ", ") or ""))
S.check(#words == 0, "no row is cut short" .. (#words > 0 and "; cut: " .. table.concat(words, " | ") or ""))
S.check(table.concat(turned, ", ") == "bedrock_region (2), minimal_popup_font_size (2), plugin_ui_language (3), privacy_data (2)",
    "one screen each but for the long lists and Privacy & Data: " .. table.concat(turned, ", "))

-- A row says its setting's name and value: on each of the choices there are
local window = SettingsWindow.show(S.plugin, "xray_marks_and_cards")
S.settle()
UIManager:forceRePaint()
local function textIn(w)
    if type(w) ~= "table" then return nil end
    if w.text and w.max_width then return w end
    for i = 1, #w do
        local found = textIn(w[i])
        if found then return found end
    end
end
local face, room
for _idx, row in ipairs(window.item_group) do
    local text = textIn(row.item_frame)
    if text then face, room = text.face, text.max_width break end
end
window:closeMenu()
S.settle()
local rows, long = 0, {}
local function withChoices(items)
    for _idx, item in ipairs(items) do
        if item.items then withChoices(item.items) end
        for _i, option in ipairs(not item.items and not item.door and item.options or {}) do
            local before = {}
            for id, value in pairs(item.of and option.set or { [item.id] = option.value }) do
                local path = Schema:getItemPath(id)
                before[#before + 1] = { path = path, value = SettingsManager:getSettingValue(S.plugin, path) }
                SettingsManager:setSettingValue(S.plugin, path, value)
            end
            local text = tostring(S.itemText(SettingsManager:createMenuItem(S.plugin, item, Schema)))
            local drawn = TextWidget:new{ text = text, face = face }
            rows = rows + 1
            if drawn:getSize().w > room then long[#long + 1] = text end
            drawn:free()
            for _j, was in ipairs(before) do SettingsManager:setSettingValue(S.plugin, was.path, was.value) end
        end
    end
end
withChoices(Schema.settings)
S.check(rows > 250 and #long == 0, "nor on any of its other choices (" .. rows .. " read)" .. (#long > 0 and "; cut: " .. table.concat(long, " | ") or ""))

-- ── In and out again ────────────────────────────────────────────────────────
window = SettingsWindow.show(S.plugin)
S.settle()
S.check(SettingsWindow.titleOf(window) == "KOAssistant Settings" and window.page_num == 2, "with nothing asked for, the settings' first page")
S.shot("window")
window:closeMenu()
window = SettingsWindow.show(S.plugin, "xray_marks_and_cards")
S.settle()
S.check(SettingsWindow.titleOf(window) == "Marks & Cards", "a page within a page: " .. tostring(SettingsWindow.titleOf(window)))
window:backToUpperMenu()
S.settle()
S.check(SettingsWindow.titleOf(window) == "X-Ray", "one back: " .. tostring(SettingsWindow.titleOf(window)))
window:backToUpperMenu()
S.settle()
S.check(SettingsWindow.titleOf(window) == "KOAssistant Settings", "and the first: " .. tostring(SettingsWindow.titleOf(window)))
window:closeMenu()
S.settle()

S.plugin:onKOAssistantAISettings()
S.settle()
S.tap({ "More Settings…" })
local top = S.top()
top = top and top[1]
S.check(top ~= nil and top.item_table ~= nil and SettingsWindow.titleOf(top) == "KOAssistant Settings", "More Settings… on Quick Settings opens it")
S.closeAll()
S.finish()
