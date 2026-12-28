--[[
A model's page (B892), drawn by KOReader's own list: what KOAssistant knows about the model,
whom each value is from, and what Test Model found.

- seven rows on one page under the words on top, each as high as its two lines; a tap on a
  row, and a long press, show its whole message; its menu has the test, and Quick Settings;
- no value is cut, whatever model it is of: every row the page can have for the models we
  list, and for an unknown one at every provider, drawn once; nor is whom the value is from;
- a long name stands whole in the title, where two models of one host differ at their end;
- on a turned screen the same rows, their words whole, and the page's place kept;
- a test that ends while the page is open changes its words in place.

What the values are: tests/unit/test_model_about.lua. The words: tests/unit/test_model_page.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local UIManager, Screen = S.UIManager, S.Screen
local FullPage = require("koassistant.ui.full_page")
local ListRows = require("koassistant.ui.list_rows")
local ModelAbout = require("koassistant.request.model_about")
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")
local ModelPage = require("koassistant.ui.model_page")

S.features({ provider = "anthropic", model = "claude-sonnet-5-6", api_keys = { anthropic = "fixture-key", fireworks = "fixture-key" },
    custom_providers = { { id = "custom_lm_studio", name = "LM Studio", base_url = "192.168.1.20:1234", api_key_required = false } },
    _emoji_font_offered = true })
S.open("Mock Series 3")
local plugin = S.plugin

-- Every text drawn on the page the list shows, row by row: { { text, cut }, ... }
local function drawn(menu)
    local out = {}
    for _idx, item in ipairs(menu.item_group) do
        local shown, seen = {}, {}
        local function walk(w, depth)
            if type(w) ~= "table" or seen[w] or depth > 12 then return end
            seen[w] = true
            if type(w.text) == "string" and w.getSize and w.face then
                shown[#shown + 1] = { text = w.text, cut = w.isTruncated and w:isTruncated() or false }
            end
            for i = 1, #w do walk(w[i], depth + 1) end
        end
        walk(item[1], 0)
        if #shown > 0 then out[#out + 1] = shown end
    end
    return out
end
local function cutIn(rows)
    local out = {}
    for _idx, row in ipairs(rows) do
        for _i, text in ipairs(row) do if text.cut then out[#out + 1] = text.text end end
    end
    return out
end
local function close(menu)
    menu:onCloseAllMenus()
    S.settle()
end
local function high(menu)
    return menu.item_dimen.h >= ListRows.rowHeight(menu.font_size, menu.linesize)
end

-- ── A page ──────────────────────────────────────────────────────────────────
local closed = 0
local page = ModelPage.show(plugin, "anthropic", "claude-sonnet-5-6", { on_close = function() closed = closed + 1 end })
S.settle()
UIManager:forceRePaint()
local menu = page.menu
S.shot("1_tried")
S.check(S.top() == menu and menu.page_num == 1 and #drawn(menu) == 7, "seven rows on one page (" .. #drawn(menu) .. " of " .. menu.page_num .. ")")
S.check(high(menu), "each as high as its two lines (" .. menu.item_dimen.h .. ")")
S.check(menu.title_bar.info_text ~= nil and menu.title_bar.info_text:find("^What KOAssistant knows about this model") ~= nil, "under the words on top")
local texts = {}
for i, text in ipairs(drawn(menu)[4]) do texts[i] = text.text end
-- (before them the letter that a keyboard opens the row with)
S.check(table.concat(texts, "|"):find("Text Search|  ·  |works|tested by KOAssistant", 1, true) ~= nil,
    "a row: its name, its value, whom it is from (" .. table.concat(texts, "|") .. ")")
menu:onMenuSelect(menu.item_table[3])
S.settle()
UIManager:forceRePaint()
S.shot("1_a_row")
S.check(tostring(S.top().text):find("^Reasoning: .+\n\nWhether the model thinks before it answers") ~= nil, "a tap explains it: " .. tostring(S.top().text):gsub("\n+", " / "))
UIManager:close(S.top())
menu:onMenuHold(menu.item_table[1])
S.check(tostring(S.top().text):find("^Context Window: 1M tokens %(1,000,000%)") ~= nil, "so does a long press")
UIManager:close(S.top())
menu.onLeftButtonTap()
S.settle()
S.check(table.concat(S.texts(), " | "):find("^Test Model | .*Quick Settings") ~= nil, "its menu: " .. table.concat(S.texts(), " | "))
UIManager:close(S.top())
close(menu)
S.check(closed == 1, "closed, the window it was opened from is told")

-- ── No value is cut ─────────────────────────────────────────────────────────
local function sweep(what, about)
    local items, there, longest = {}, {}, ""
    for _idx, one in ipairs(about) do
        for _i, row in ipairs(ModelPage.rows(one[1], one[2])) do
            local key = row.name .. "|" .. row.value .. "|" .. row.source
            if not there[key] then
                there[key] = true
                items[#items + 1] = { text = row.name, list_row = { beside = row.value, detail = one[3] and one[3](row.source) or row.source } }
                if #row.name + #row.value > #longest then longest = row.name .. " · " .. row.value end
            end
        end
    end
    local list = ListRows.page{ title = what, items = items, plugin = plugin, rows = function() return {} end, on_hold = function() end }
    local cut, rows = {}, 0
    for n = 1, list.page_num do
        list:onGotoPage(n)
        local on_page = drawn(list)
        rows = rows + #on_page
        for _idx, text in ipairs(cutIn(on_page)) do cut[#cut + 1] = text end
    end
    UIManager:forceRePaint()
    S.check(rows == #items and rows > 6, what .. ": " .. rows .. " different rows drawn; the longest: " .. longest)
    S.check(#cut == 0, what .. ": no value and no source is cut" .. (#cut > 0 and " (" .. table.concat(cut, " / ") .. ")" or ""))
    close(list)
end

ModelOverrides._setUserForTests(false)
ModelOverrides._setDerivedForTests(false)
local all = {}
for _idx, id in ipairs(ModelLists.getAllProviders()) do
    local name = plugin:getProviderDisplayName(id)
    for _i, model in ipairs(ModelLists[id] or {}) do all[#all + 1] = { ModelAbout.of(id, model, {}), name } end
    all[#all + 1] = { ModelAbout.of(id, "a-lab/a-model-nobody-knows", {}), name }
end
all[#all + 1] = { ModelAbout.of("custom_lm_studio", "a-model", {}), "LM Studio" }
sweep("Every model we list", all)

-- ...and with everything that a list, a test, a refusal and the reader's file can say; where two
-- are named in one line the first is whole (the second is behind a tap)
local DAY = os.time{ year = 2026, month = 12, day = 24, hour = 12 }
local LEVELS = { "minimal", "low", "medium", "high", "xhigh", "max" }
local function first(source) return (source:gsub("; .*$", "")) end
all = {}
for _idx, id in ipairs(ModelLists.getAllProviders()) do
    local name, stated = plugin:getProviderDisplayName(id), { at = DAY, context = 1048576, max_output = 131072, reasoning = true,
        can_disable = true, efforts = LEVELS, tools = true, pictures = false, temperature = true }
    local found = { at = DAY, max_output = 65536, context = 131072, reasoning = true, can_disable = false, efforts = LEVELS, tools = false,
        pictures = true, temperature = false }
    for _i, record in ipairs({ { stated = stated }, { stated = stated, tested = found }, { stated = stated, learned = found },
            { fetched = DAY, params = { tools = true, completion = true } } }) do
        ModelOverrides._setDerivedForTests({ [id] = { ["a-model"] = record } })
        all[#all + 1] = { ModelAbout.of(id, "a-model", { ollama_num_ctx = 131072 }), name, first }
    end
end
ModelOverrides._setDerivedForTests(false)
sweep("Lists, tests, refusals", all)

-- ── A long name ─────────────────────────────────────────────────────────────
local function titled(provider, model)
    local one = ModelPage.show(plugin, provider, model)
    UIManager:forceRePaint()
    local bar = one.menu.title_bar
    local said = { cut = bar.title_widget:isTruncated(), text = bar.title_widget.text, size = bar.title_widget.face.orig_size,
        height = one.menu.item_group:getSize().h, rows = one.menu.perpage, page = one.menu }
    return said
end
local short = titled("fireworks", "a-model")
close(short.page)
local ids = {}
for _idx, id in ipairs(ModelLists.getAllProviders()) do
    for _i, model in ipairs(ModelLists[id] or {}) do ids[#ids + 1] = { id, model } end
end
table.sort(ids, function(a, b) return #a[2] > #b[2] end)
for n = 1, 6 do
    local long = titled(ids[n][1], ids[n][2])
    S.check(not long.cut and long.text == ids[n][2] and long.size >= 12, ids[n][2] .. " stands whole in the title (size " .. long.size .. " of " .. short.size .. ")")
    S.check(long.rows == short.rows, "and leaves the rows where they are")
    if n == 1 then S.shot("2_long_name") end
    close(long.page)
end

-- ── A test that ends, and a turned screen ───────────────────────────────────
page = ModelPage.show(plugin, "custom_lm_studio", "a-model")
menu = page.menu
S.check(menu.title_bar.info_text:find("^Not tested%.") ~= nil, "one that nobody tested says so")
ModelOverrides._setDerivedForTests({ custom_lm_studio = { ["a-model"] = { fetched = 0, params = {},
    tested = { at = os.time(), tools = true, max_output = 8192, days = { tools = os.time(), max_output = os.time() } } } } })
ModelPage.tested(plugin, "custom_lm_studio", "a-model", { answered = true, results = {
    { id = "answers", label = "Answers", ok = true, detail = '"145"' }, { id = "streaming", label = "Streaming", ok = false,
        detail = "the answer came in one piece; if answers fail, turn off Enable Streaming" },
    { id = "reasoning", label = "Reasoning", detail = "none seen" }, { id = "search", label = "Text Search", ok = true },
} }, { page = page })
S.settle()
UIManager:forceRePaint()
S.check(S.top() == menu and menu.title_bar.info_text:find("^Tested just now: it answers, and Text Search works%.\nStreaming: ") ~= nil,
    "the open page says how the test went: " .. tostring(menu.title_bar.info_text):gsub("\n", " / "))
S.check(menu.item_table[2].list_row.beside == "8K tokens" and high(menu), "and its rows what was found, still two lines high")
S.shot("3_tested")
local function turn(mode)
    Screen:setRotationMode(mode)
    for _i, event in ipairs({ "SetDimensions", "ScreenResize", "RedrawCurrentPage" }) do
        UIManager:broadcastEvent(Event:new(event, Screen:getSize()))
    end
    S.settle()
    UIManager:forceRePaint()
end
turn(1)
S.check(menu.dimen.w == Screen:getWidth() and Screen:getWidth() > Screen:getHeight(), "it fills the turned screen")
S.check(#cutIn(drawn(menu)) == 0 and high(menu) and menu.page_num <= 3, "its rows whole there, on " .. menu.page_num .. " pages")
S.check(FullPage.shownTitle(menu.title_bar) == "a-model" and menu.title_bar.info_text ~= nil, "with its name and its words")
S.shot("4_turned")
turn(0)
S.check(menu.page_num == 1 and #drawn(menu) == 7, "and turned back one page again")
close(menu)
ModelOverrides._setDerivedForTests(false)
S.finish()
