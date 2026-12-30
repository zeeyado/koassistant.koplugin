-- Wiki shots for the Setup, Gestures and Panels page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = true, enable_emoji_panel_icons = true })

-- KOReader's default gestures (its Gestures plugin's own table) with Quick
-- Settings on a file browser corner and Quick Actions on a reader corner
do
    local DataStorage = require("datastorage")
    local defaults = dofile("plugins/gestures.koplugin/defaults.lua")
    defaults.gesture_fm.tap_right_bottom_corner = { koassistant_ai_settings = true }
    defaults.gesture_reader.tap_right_bottom_corner = { koassistant_quick_actions = true }
    local gs = require("luasettings"):open(DataStorage:getSettingsDir() .. "/gestures.lua")
    gs:saveSetting("gesture_fm", defaults.gesture_fm)
    gs:saveSetting("gesture_reader", defaults.gesture_reader)
    gs:flush()
end

-- Quick Settings in the file browser, emoji on
S.fileManager()
S.plugin:onKOAssistantAISettings()
S.settle()
S.note("quick settings:", table.concat(S.texts(), " | "))
S.wiki("quick-settings-panel.png")
S.closeAll()

-- Settings → Menus & Buttons → Gestures, and the slot picker of Quick Settings
S.plugin:showGesturesScreen()
S.settle()
S.note("gestures:", table.concat(S.texts(), " | "))
S.wiki("shortcuts-screen.png")
S.tap({ "Quick Settings" })
S.tap({ "^Add a gesture %(file browser%)" })
S.note("slot picker:", table.concat(S.texts(), " | "))
S.wiki("shortcut-slot-picker.png")
S.closeAll()

-- Three questions of the Setup Wizard as a first setup asks them, on its page:
-- what a long press on a word brings up (a home of the tests holds no
-- dictionary of KOReader's: it is told that there is one), the gestures (none
-- given yet), the icons (off, and no font for them)
do
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local function question(name, at, step)
        local page = require("koassistant.ui.question_window").page("KOAssistant Setup Wizard")
        S.UIManager:show(page)
        step(S.plugin, { force = true, page = page, step = { at = at, of = 7 }, back = function() end }, function() end)
        S.settle()
        S.note("the wizard's question", name .. ":", table.concat(S.texts(), " | "))
        S.wiki("setup-wizard-" .. name .. ".png")
        S.closeAll()
    end
    local dictionariesInUse, readFontState = SetupWizard.dictionariesInUse, SetupWizard.readFontState
    SetupWizard.dictionariesInUse = function() return 1 end
    question("word", 4, SetupWizard.stepDictionary)
    SetupWizard.dictionariesInUse = dictionariesInUse

    local gestures = require("koassistant.ui.gesture_picker").access(S.plugin)
    local fm, reader = gestures.gesture_fm.tap_right_bottom_corner, gestures.gesture_reader.tap_right_bottom_corner
    gestures.gesture_fm.tap_right_bottom_corner, gestures.gesture_reader.tap_right_bottom_corner = nil, nil
    question("gesture-question", 5, SetupWizard.stepGestures)
    gestures.gesture_fm.tap_right_bottom_corner, gestures.gesture_reader.tap_right_bottom_corner = fm, reader

    local icons = { "enable_emoji_icons", "enable_emoji_panel_icons", "enable_data_access_indicators" }
    -- (a new reader has said neither yes nor no)
    local f = S.plugin.settings:readSetting("features")
    for _idx, key in ipairs(icons) do f[key] = nil end
    S.plugin.settings:saveSetting("features", f)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
    SetupWizard.readFontState = function() return "missing" end
    question("icons", 7, SetupWizard.stepIcons)
    SetupWizard.readFontState = readFontState
    local values = {}
    for _idx, key in ipairs(icons) do values[key] = true end
    W.features(values)
end

-- Quick Actions in a book of a group
local book = S.shotsBook("series", 1) or "Mock Series 3"
S.open(book)
W.prose(10)
if S.SHOTS then W.group(S.SHOTS.series_name or "Series", "series", W.seriesBooks()) end
S.plugin:onKOAssistantQuickActions()
S.settle()
S.note("quick actions:", table.concat(S.texts(), " | "))
S.wiki("quick-actions-panel.png")
S.closeAll()

-- A panel of the reader's own over the same page, opened by a corner of its own,
-- two of KOReader's functions on it; the page these are picked from; and the page
-- with all three panels
do
    local PanelStore = require("koassistant.ui.panel_store")
    local id
    PanelStore.change(S.plugin.settings, function(f)
        id = PanelStore.create(f, "Evening Reading")
        PanelStore.setTiles(f, id, { "model", "spoiler", "web_search", "minimal_popup", PanelStore.newLine(f, id),
            PanelStore.actionId("recap"), PanelStore.actionId("xray"), "translate_page", "new_book_chat",
            "book_overview", "notebook", PanelStore.functionEntry("toc", true), PanelStore.functionEntry("night_mode", true) })
        PanelStore.setLeft(f, id, true)
    end)
    local gestures = require("koassistant.ui.gesture_picker").access(S.plugin)
    gestures.gesture_reader.tap_left_bottom_corner = { [require("koassistant.ui.gesture_targets").forPanel(S.plugin, id).id] = true }
    S.plugin:onKOAssistantPanel(id)
    S.settle()
    S.note("a panel of one's own:", table.concat(S.texts(), " | "))
    S.wiki("own-panel.png")
    S.top().left_icon_tap_callback()
    S.settle()
    S.tap("Add a Tile…")
    S.tap("KOReader Function…")
    S.note("KOReader's functions:", table.concat(S.texts(), " | "))
    S.wiki("koreader-functions.png")
    S.closeAll()
    S.plugin:showPanels()
    S.settle()
    S.note("all panels:", table.concat(S.texts(), " | "))
    S.wiki("all-panels.png")
    S.closeAll()
end

S.finish()
