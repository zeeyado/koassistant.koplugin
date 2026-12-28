--[[
KOReader's own functions as tiles of a panel (B501), on KOReader's real list of them.

The plugin reads that list from the menu KOReader makes of it (koassistant/ui/koreader_functions.lua),
which no stand-in can prove: the menu is KOReader's, and so is what a function does.

  1. The whole list, with a book open: seven sections, every function with its name, every list of
     values with a value to each row, every number asked in KOReader's own box. Reading it runs nothing.
  2. Picked as a reader does it: the gear, KOReader Function…, a section, a tick, a list of values,
     a number; what is on the panel stands under its row.
  3. A tap on each kind of tile, and what KOReader then does: a bookmark, the contents, a value from a
     list, one that is a pair of numbers read back from the settings file, a number, night mode.
  4. A long press: another value, from the list and in the box, in the same place on the panel.
  5. A PDF has the functions of a PDF, the file browser its own.
  6. Over a page of ours KOReader would not hear of it: a line says so, and nothing is done.

The same rules one by one, on a stand-in: tests/unit/test_koreader_functions.lua, test_panels.lua,
test_flow_panel_editor.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local KOReaderFunctions = require("koassistant.ui.koreader_functions")
local PanelStore = require("koassistant.ui.panel_store")
local UIManager, Screen = S.UIManager, S.Screen
S.features({ setup_wizard_completed = true, enable_emoji_panel_icons = false })
do
    local s = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua")
    s:saveSetting("setup_wizard_completed", true)
    s:flush()
end

local QS = "quick_settings"
local function features() return S.plugin.settings:readSetting("features") end
local function own(id, value) return PanelStore.functionEntry(id, value == nil and true or value) end
local function arrange(...)
    local entries = { ... }
    PanelStore.change(S.plugin.settings, function(f) PanelStore.setTiles(f, QS, entries) end)
end
-- (what is on the panel, from the settings file as a restart would read it)
local function kept()
    local file = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua")
    local ids = {}
    for i, entry in ipairs(PanelStore.tiles(file:readSetting("features"), QS)) do ids[i] = PanelStore.idOf(entry) end
    return table.concat(ids, " ")
end
local function open()
    S.plugin:onKOAssistantAISettings()
    S.settle()
    UIManager:forceRePaint()
end
local function words() return table.concat(S.texts(), " | ") end
local function title() return S.top().title_bar.title_widget.text end
-- (the page a row stands on, for a picture of it)
local function turnTo(text)
    local menu = S.top()
    for i, item in ipairs(menu.item_table) do
        if item.text:find(text, 1, true) then menu:onGotoPage(math.ceil(i / menu.perpage)) break end
    end
    UIManager:forceRePaint()
end
local function same(is, should, what)
    S.check(is == should, what .. (is == should and "" or ": " .. tostring(is) .. " (expected " .. tostring(should) .. ")"))
end

-- ── 1. The whole list ───────────────────────────────────────────────────────
local ui = S.open("Mock Series 1")
do
    local bookmarks, night = #ui.annotation.annotations, Screen.night_mode
    local list = KOReaderFunctions.list()
    same(#list.sections, 7, "seven sections")
    local functions, plain, lists, values, numbers, wrong = 0, 0, 0, 0, 0, {}
    for _idx, section in ipairs(list.sections) do
        S.note(section.name .. ":", #section.functions)
        for _j, one in ipairs(section.functions) do
            functions = functions + 1
            if type(one.name) ~= "string" or one.name == "" or KOReaderFunctions.nameOf({ [one.id] = true }) == nil then
                wrong[#wrong + 1] = one.id .. ": no name"
            end
            if one.values then
                lists = lists + 1
                local seen = {}
                for _k, choice in ipairs(one.values()) do
                    values = values + 1
                    if choice.value == nil or type(choice.name) ~= "string" then
                        wrong[#wrong + 1] = one.id .. ": a choice without a value"
                    else
                        local entry = own(one.id, choice.value)
                        local name = KOReaderFunctions.nameOf(entry.run)
                        if seen[entry.id] then wrong[#wrong + 1] = entry.id .. ": twice" end
                        seen[entry.id] = true
                        if not (name and name:find(one.name, 1, true) == 1 and #name > #one.name) then
                            wrong[#wrong + 1] = entry.id .. ": " .. tostring(name)
                        end
                    end
                end
            elseif one.askNumber then
                numbers = numbers + 1
                local picked
                one.askNumber(nil, function(value) picked = value end)
                local box = S.top()
                if not (box and box.value_widget and box.title_text == one.name) then
                    wrong[#wrong + 1] = one.id .. ": no box"
                else
                    box.callback(box)
                    if type(picked) ~= "number" then wrong[#wrong + 1] = one.id .. ": no number" end
                    if box.option_text then wrong[#wrong + 1] = one.id .. ": it speaks of a gesture" end
                    UIManager:close(box)
                end
            else
                plain = plain + 1
            end
        end
    end
    S.note(functions, "functions:", plain, "with no value,", lists, "with a list,", values, "values in them,", numbers, "numbers")
    S.check(functions > 150 and lists > 40 and numbers > 10, "KOReader's list is read whole")
    S.check(#wrong == 0, "every one has its name and its values" .. (#wrong > 0 and ": " .. table.concat(wrong, "; ") or ""))
    S.check(#ui.annotation.annotations == bookmarks and Screen.night_mode == night and S.top() == ui, "reading it has run nothing")
    S.check(list.by_id.koassistant_settings == nil, "the plugin's own are not in it")
end

-- ── 2. Picked ───────────────────────────────────────────────────────────────
arrange("model")
open()
S.top().left_icon_tap_callback()
S.settle()
S.tap("Add a Tile…")
S.shot("1_kinds")
S.tap("KOReader Function…")
same(title(), "KOReader's Functions", "the page")
same(S.top().title_bar.subtitle_widget.text, "Tiles for Quick Settings", "and under it the panel")
same(#S.top().item_table, 7, "its sections")
S.shot("2_sections")
S.tap("Reader")
S.shot("3_reader")
S.tap({ "Table of contents$" })
S.tap({ "Toggle bookmark$" })
S.check(S.find("✓ Table of contents") ~= nil, "a tick")
turnTo("✓")
S.shot("4_ticked")
S.top().onReturn()
S.settle()
S.tap({ "^Reflowable documents" })
S.tap({ "L/R Margins$" })
same(title(), "L/R Margins", "a list of values has a page of its own")
S.tap({ "^\u{2003} 20$" })
S.shot("5_values")
S.top().onReturn()
S.settle()
S.check(words():find("L/R Margins | ✓ L/R Margins: 20 / 20", 1, true) ~= nil, "what is on the panel stands under its row")
turnTo("✓")
S.shot("5b_values_on_the_panel")
do
    S.tap({ "Font size$" })
    local box = S.top()
    S.check(box.value_widget ~= nil, "a number: KOReader's own box over the page")
    S.shot("6_number")
    box.value_widget.value = 30
    S.tap(box.ok_text or "OK")
    S.check(words():find("✓ Font size: 30", 1, true) ~= nil, "its OK puts it on the panel")
    S.shot("7_number_on_the_panel")
end
S.top():onClose()
S.settle()
UIManager:forceRePaint()
S.shot("8_the_panel")
same(kept(), "model koreader:toc=true koreader:toggle_bookmark=true koreader:h_page_margins=20/20 koreader:font_size=30",
    "kept in the file, in the order they were picked")
S.check(words():find(" | Table of contents | Toggle bookmark | L/R Margins: 20 / 20", 1, true) ~= nil
    and words():find("Font size: 30", 1, true) ~= nil, "on the panel in KOReader's words: " .. words())
S.closeAll()

-- ── 3. What a tap does ──────────────────────────────────────────────────────
-- (read back from the file, as after a restart: a pair of numbers is then a table of its own)
S.plugin.settings.data = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua").data
do
    local before = #ui.annotation.annotations
    open()
    S.tap("Toggle bookmark")
    S.check(S.top() == ui, "the panel is gone")
    same(#ui.annotation.annotations, before + 1, "the page has a bookmark")
    open()
    S.tap("Table of contents")
    S.check(S.top() ~= ui and ui.toc.toc_menu ~= nil, "KOReader's contents are open")
    S.closeAll()
    open()
    S.tap({ "^L/R Margins" })
    local margins = ui.document.configurable.h_page_margins
    S.check(type(margins) == "table" and margins[1] == 20 and margins[2] == 20, "the margins are the ones on the tile")
    open()
    S.tap({ "^Font size" })
    same(ui.document.configurable.font_size, 30, "the font has the size on the tile")
end
do
    arrange("model", own("night_mode"), own("set_night_mode", false))
    local night = Screen.night_mode == true
    open()
    S.tap("Toggle night mode")
    same(Screen.night_mode == true, not night, "night mode is turned over")
    open()
    S.tap("Set night mode: off")
    same(Screen.night_mode == true, false, "and off by the tile that says so")
end

-- ── 4. A long press ─────────────────────────────────────────────────────────
arrange(own("set_night_mode", false), "model", own("font_size", 30))
open()
S.hold("Set night mode: off")
S.shot("9_long_press")
S.check(words():find("^Another Value… | Move | Remove from Panel") ~= nil, "its window: " .. words())
S.tap("Another Value…")
S.shot("10_another_value")
S.tap("on")
same(kept(), "koreader:set_night_mode=true model koreader:font_size=30", "another value, in the same place")
S.check(S.find("Set night mode: on") ~= nil, "the panel is back with it")
S.hold({ "^Font size" })
S.tap("Another Value…")
do
    local box = S.top()
    same(box.value, 30, "the box starts at what the tile has")
    S.shot("11_another_number")
    box.value_widget.value = 24
    S.tap(box.ok_text or "OK")
    same(kept(), "koreader:set_night_mode=true model koreader:font_size=24", "and a number")
    S.check(S.find("Font size: 24") ~= nil, "the panel is back")
end
S.closeAll()

-- ── 5. Where each one shows ─────────────────────────────────────────────────
arrange("model", own("toc"), own("h_page_margins", { 20, 20 }), own("kopt_text_wrap", 1), own("folder_up"), own("file_search"), own("history"))
open()
local in_epub = words()
S.check(in_epub:find("Table of contents | L/R Margins: 20 / 20 | File search | History", 1, true) ~= nil, "in an EPUB: " .. in_epub)
S.closeAll()
S.close()
do
    local pages = {}
    for i = 1, 4 do pages[i] = { "Printed page " .. i, "One more line of it." } end
    ui = S.open(PagedBooks.pdf(S.BOOKS .. "/plain_pages.pdf", { title = "Plain Pages", pages = pages }))
    open()
    S.check(words():find("Table of contents | Reflow: on | File search | History", 1, true) ~= nil, "in a PDF: " .. words())
    S.shot("12_in_a_pdf")
    S.tap("Reflow: on")
    same(ui.document.configurable.text_wrap, 1, "and KOReader reflows the page")
    S.close()
end
do
    local fm = S.fileManager()
    open()
    S.check(words():find("Folder up | File search | History", 1, true) ~= nil and words():find("Table of contents", 1, true) == nil,
        "in the file browser: " .. words())
    local path = fm.file_chooser.path
    S.tap("Folder up")
    same(fm.file_chooser.path, path:match("^(.*)/[^/]+$"), "one folder up")
end

-- ── 6. Over a page of ours ──────────────────────────────────────────────────
do
    S.plugin:showPanels()
    S.settle()
    local page = S.top()
    open()
    S.tap("History")
    S.check(S.top() ~= page and tostring(S.top().text):find("Close this page first", 1, true) ~= nil,
        "over a page of ours: a line says why nothing happens")
    S.shot("13_over_a_page")
end
S.check(features().panels ~= nil, "the panels are kept")
S.finish()
