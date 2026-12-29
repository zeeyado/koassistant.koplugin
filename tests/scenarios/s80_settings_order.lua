--[[
The settings in their order (B1077), drawn by KOReader's own menu.

What stands where is unit-tested (tests/unit/test_settings_order.lua). Here:

- in KOReader's Tools menu the first page of KOAssistant holds the ten rows a tap opens,
  the next two pages the settings;
- in the plugin's own Settings window every page is one screen (Privacy & Data has two),
  with its name whole in the bar and no row cut short, whatever the setting is on; the
  same for every list of choices;
- every row tapped as a finger does, each switch, each choice and each box before a name:
  nothing breaks, the row shows what was picked and the page keeps its name;
- a finger on the box of a bypass turns it on and off, its action untouched; a finger on
  the name beside it opens the list;
- the way back: the name in the bar is the page's again, and a tap on a panel's door opens
  its page.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = S.UIManager
local Font = require("ui/font")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local Schema = require("koassistant.ui.settings_schema")
local SettingsManager = require("koassistant.ui.settings_manager")
local SettingsWindow = require("koassistant.ui.settings_window")

-- (the providers with rows of their own are set up too: those rows stand on their pages)
S.features({ provider = "anthropic", model = "claude-sonnet-5-6",
    api_keys = { anthropic = "fixture-key", zai = "fixture-key", qwen = "fixture-key", kimi = "fixture-key", bedrock = "fixture-key" },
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
S.check(shown(menu, 2) == "Search Settings | Model & Keys | AI Answers | Answer Windows | Text Selection | Dictionary | Translate"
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
            -- (what one provider alone has, on that provider's page: its region)
            for _i, row in ipairs(item.foot_rows or {}) do
                if row.provider and row.options then
                    lists = lists + 1
                    look(row.id, false)
                end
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

-- ── Every row tapped ────────────────────────────────────────────────────────
-- A switch twice, each choice of a list (the one it was on comes last), any other row once,
-- with what it opens closed again. Left alone: what asks for the network or starts a run.
local LEFT = { search_settings = true, test_connection = true, setup_wizard = true, sync_now = true, check_updates = true }
local stack = UIManager._window_stack
local broken, unnamed, unmarked, taps, on, picks, grey, boxes = {}, {}, {}, 0, 0, 0, 0, 0
-- One tap (`box`: on the box before the name); what opened over the window is closed again
local function tapped(w, row, what, box)
    local under, name = #stack, SettingsWindow.titleOf(w)
    local ok, why = pcall(function()
        w:onMenuSelect(row, box)
        S.settle()
        UIManager:forceRePaint()
    end)
    taps = taps + 1
    if not ok then broken[#broken + 1] = what .. ": " .. tostring(why) end
    for i = #stack, under + 1, -1 do
        if stack[i] then UIManager:close(stack[i].widget) end
    end
    return name
end
local function sameName(w, name, what)
    local now = SettingsWindow.titleOf(w)
    if now ~= name then unnamed[#unnamed + 1] = what .. " (" .. tostring(now) .. ")" end
end
local function tapAll(id)
    local w = SettingsWindow.show(S.plugin, id)
    S.settle()
    for _idx, row in ipairs(w.item_table) do
        local item = Schema:getItemById(row.menu_item_id or "") or {}
        local what = tostring(SettingsWindow.titleOf(w)) .. " → " .. tostring(S.itemText(row))
        if LEFT[row.menu_item_id] or item.items then
            what = nil
        elseif row.enabled_func and not row.enabled_func() then
            grey = grey + 1 -- (a finger cannot)
        elseif row.sub_item_table or row.sub_item_table_func then
            for turn = 1, row.checkmark_callback and 2 or 0 do
                local was = row.checked_func()
                sameName(w, tapped(w, row, what, true), what)
                if row.checked_func() == was then unmarked[#unmarked + 1] = what .. " (its box, " .. turn .. ")" end
                boxes = boxes + 1
            end
            local page = tapped(w, row, what)
            local list = SettingsWindow.titleOf(w)
            local was
            for _i, one in ipairs(item.options and w.item_table or {}) do
                if one.radio and one.checked_func() then was = one end
            end
            local order = {}
            for _i, one in ipairs(item.options and w.item_table or {}) do
                if one ~= was then order[#order + 1] = one end
            end
            order[#order + 1] = was
            for _i, one in ipairs(order) do
                local choice = what .. " → " .. tostring(S.itemText(one))
                local depth = #w.item_table_stack
                tapped(w, one, choice)
                while #w.item_table_stack > depth do w:backToUpperMenu() end
                sameName(w, list, choice)
                -- ("Another model…" is a door: nothing was picked behind it)
                if one.radio and not one.checked_func() and not choice:find("…", 1, true) then unmarked[#unmarked + 1] = choice end
                picks = picks + 1
            end
            w:backToUpperMenu()
            S.settle()
            sameName(w, page, what)
        else
            local was = row.checked_func and row.checked_func()
            for turn = 1, row.checked_func and 2 or 1 do
                sameName(w, tapped(w, row, what), what)
                if row.checked_func and row.checked_func() ~= ((turn == 1) ~= was) then unmarked[#unmarked + 1] = what end
            end
            if row.checked_func then on = on + 1 end
        end
    end
    w:closeMenu()
    S.settle()
end
local function tapPages(items)
    for _idx, item in ipairs(items) do
        if item.items and not item.door then
            tapAll(item.id)
            tapPages(item.items)
        end
    end
end
tapAll(nil)
tapPages(Schema.settings)
S.check(#broken == 0 and on > 60 and picks > 250 and boxes == 6, "every row was tapped (" .. taps .. " taps, " .. on .. " switches, " .. picks .. " choices, " .. boxes .. " on a box; " .. grey .. " grey)"
    .. (#broken > 0 and "; broken: " .. table.concat(broken, " | ") or ""))
S.check(#unnamed == 0, "the page keeps its name" .. (#unnamed > 0 and "; not after: " .. table.concat(unnamed, " | ") or ""))
S.check(#unmarked == 0, "and a row shows what was picked" .. (#unmarked > 0 and "; not: " .. table.concat(unmarked, " | ") or ""))
-- A list that draws its rows anew keeps it too: a language of the reader's own is gone from
-- the list when it is unticked (a saved key, an added folder or server do the same)
SettingsManager:setSettingValue(S.plugin, "features.interaction_languages", { "English", "Ladino" })
window = SettingsWindow.show(S.plugin, "interaction_languages")
S.settle()
local function own()
    for _idx, row in ipairs(window.item_table) do
        if S.itemText(row) == "Ladino" then return row end
    end
end
local list, there = SettingsWindow.titleOf(window), own()
tapped(window, there or window.item_table[1], "Ladino")
S.check(there ~= nil and own() == nil, "a language of the reader's own, unticked, leaves the list")
S.check(list == "Your Languages" and SettingsWindow.titleOf(window) == list,
    "whose name is as it was: " .. tostring(SettingsWindow.titleOf(window)))
window:closeMenu()
S.settle()

-- ── A bypass: the box and the name ──────────────────────────────────────────
window = SettingsWindow.show(S.plugin, "highlight_settings")
S.settle()
UIManager:forceRePaint()
-- A finger on that row, on its box or on its name
local function finger(name, on_box)
    for _idx, row in ipairs(window.item_group) do
        if row.item and tostring(S.itemText(row.item)):find(name, 1, true) then
            local x = row.dimen.x + (on_box and row.checkmark_tap_width / 2 or row.checkmark_tap_width * 2)
            row:onTapSelect(nil, { ges = "tap", pos = Geom:new{ x = x, y = row.dimen.y + row.dimen.h / 2, w = 0, h = 0 } })
            S.settle()
            UIManager:forceRePaint()
            return tostring(S.itemText(row.item))
        end
    end
end
local function stored(key) return (S.plugin.settings:readSetting("features") or {})[key] end
for _idx, one in ipairs({ { "Dictionary Bypass", "dictionary", "Quick Define" }, { "Highlight Bypass", "highlight", "Translate" } }) do
    local name, kind, action = one[1], one[2], one[3]
    local before = stored(kind .. "_bypass_action")
    S.check(finger(name, true) == name .. ": " .. action and stored(kind .. "_bypass_enabled") == true,
        name .. ": a finger on the box turns it on")
    if kind == "highlight" then S.shot("a_bypass_by_its_box") end
    finger(name, true)
    S.check(stored(kind .. "_bypass_enabled") == false and stored(kind .. "_bypass_action") == before and SettingsWindow.titleOf(window) == "Text Selection",
        "and off again, the action as it was, the page still there")
    finger(name, false)
    S.check(SettingsWindow.titleOf(window) == name and tostring(S.itemText(window.item_table[1])) == "Off" and stored(kind .. "_bypass_enabled") == false,
        "a finger on the name opens the list: " .. tostring(SettingsWindow.titleOf(window)))
    window:backToUpperMenu()
    S.settle()
    UIManager:forceRePaint()
end
window:closeMenu()
S.settle()

-- ── In and out again ────────────────────────────────────────────────────────
window = SettingsWindow.show(S.plugin)
S.settle()
S.check(SettingsWindow.titleOf(window) == "KOAssistant Settings" and window.page_num == 2, "with nothing asked for, the settings' first page")
S.shot("window")
window:closeMenu()
window = SettingsWindow.show(S.plugin, "xray_marks_and_cards")
S.settle()
S.check(SettingsWindow.titleOf(window) == "Underlined Names & Cards", "a page within a page: " .. tostring(SettingsWindow.titleOf(window)))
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
