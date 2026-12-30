--[[
The first setup, walked as a new reader walks it (B1063, B1196), in KOReader's
own dialogs: through the door that brings it (the first thing opened), a question
to a window: a tap marks an answer, Next writes it, Back shows the one before.

  1. Its page: it covers the screen, the reader's book and what they had just
     opened with it, from the first question to the last.
  2. Every window begins at one height, is whole on the screen, and scrolls
     only where it is the list of all languages. Its heading stands alone, the
     strip under it has a bar for each question.
  3. The arrow keys reach every answer, and nothing else. What a tap on one
     changes is drawn: the marks, a row that names the answer, Next.
  4. A key saved in the box between two windows; each answer stored; what the
     last window says of them. Then the page is gone and nothing is left on
     the screen but the topics. The backup that the answer Weekly begins (B1128)
     is made meanwhile, in a real child process, with nothing on the screen.
  5. The screen turned in the middle of it (an Android phone: every window is
     told): the page fills it, the question stands on it as before.
  6. The long list of languages scrolls over the three buttons, which stay.
  7. A tap that finds no question closes the page: nobody is shut in.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = S.UIManager
local Event = require("ui/event")
local Screen = require("device").screen

-- KOReader's own gestures, as its Gestures plugin writes them at its first start
do
    local gs = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/gestures.lua")
    local defaults = dofile("plugins/gestures.koplugin/defaults.lua")
    gs:saveSetting("gesture_fm", defaults.gesture_fm)
    gs:saveSetting("gesture_reader", defaults.gesture_reader)
    gs:flush()
end
S.open("Mock Series 3")
local SetupWizard = require("koassistant.ui.setup_wizard")
-- (a home of the tests holds no dictionary of KOReader's: it is told that there is one)
SetupWizard.dictionariesInUse = function() return 1 end

-- (a reader without keys: KOReader keeps no order of the buttons for the arrow keys)
local KEYS = require("device"):hasDPad()

-- The page the setup stands on, and how many windows are over it
local function page()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w.covers_fullscreen and w ~= S.ui then return w, #stack - i end
    end
end

-- The question on top: its heading, its place on the screen, what it stands on
local function question(title, name, opts)
    opts = opts or {}
    UIManager:forceRePaint()
    local w = S.top()
    S.check(type(w) == "table" and w.title == title, name .. ": \"" .. title .. "\" (" .. tostring(type(w) == "table" and w.title) .. ")")
    S.note(name .. ":", (tostring(w.text):gsub("\n", " / ")), "::", table.concat(S.texts(w), " | "))
    local box, top = w.movable.dimen, math.floor(Screen:getHeight() * 0.12)
    local whole = box.y >= 0 and box.y + box.h <= Screen:getHeight() and box.x >= 0 and box.x + box.w <= Screen:getWidth()
    S.check(whole and (math.abs(box.y - top) <= 1 or box.y < top and box.y + box.h > Screen:getHeight() - 3),
        string.format("%s: at %d of %d, %d high", name, box.y, Screen:getHeight(), box.h))
    -- (a list of everything there is, longer than some screens: opts.scrolls = it may)
    if not opts.scrolls then S.check(w.cropping_widget == nil, name .. ": nothing scrolls") end
    local p, over = page()
    S.check(p ~= nil and over == 1 and p.dimen.w == Screen:getWidth() and p.dimen.h == Screen:getHeight(),
        name .. ": over the page, and nothing else in between")
    -- the part under the heading takes no place among the arrow keys' stops
    if KEYS then
        local rows = 0
        for _i, row in ipairs(w.buttons) do rows = rows + (#row > 0 and 1 or 0) end
        S.check(#w.layout == rows, name .. ": the arrow keys stop at the answers (" .. #w.layout .. " of " .. rows .. " rows)")
    end
    S.shot(name)
    return w
end

local function features() return S.plugin.settings:readSetting("features") end

-- What a tap on an answer changes is drawn by itself: the window's part of the screen,
-- before and after a whole repaint, is the same (but for its round corners, which are
-- blended with what is under them each time)
local function drawnWell(w, name)
    UIManager:forceRePaint()
    local bb, box, corner = Screen.bb, w.movable.dimen, Screen:scaleBySize(12)
    local before = bb:copy()
    UIManager:setDirty("all", "full")
    UIManager:forceRePaint()
    local other, first = 0, nil
    for y = box.y, box.y + box.h - 1, 2 do
        local at_end = y < box.y + corner or y >= box.y + box.h - corner
        for x = box.x + (at_end and corner or 0), box.x + box.w - 1 - (at_end and corner or 0), 2 do
            if before:getPixel(x, y):getColor8().a ~= bb:getPixel(x, y):getColor8().a then
                other, first = other + 1, first or (x - box.x) .. "," .. (y - box.y)
            end
        end
    end
    before:free()
    S.check(other == 0, name .. ": drawn as it is (" .. other .. " points, the first at " .. tostring(first) .. ")")
end

-- The rows of a question, its buttons with them
local function rowsOf(w) return table.concat(S.texts(w), " | ") end

-- ── 1. to 5. The setup ──────────────────────────────────────────────────────
S.plugin:onKOAssistantBookChat()
S.settle()
local w = question("Welcome to KOAssistant", "01_welcome")
do
    -- everything outside the window and the page's own line is white
    local bb, dark = Screen.bb, 0
    local box, h, wide = w.movable.dimen, Screen:getHeight(), Screen:getWidth()
    for y = box.y + box.h + 5, h - 2, 7 do
        for x = 1, wide - 2, 7 do
            if bb:getPixel(x, y):getColor8().a < 0xF0 then dark = dark + 1 end
        end
    end
    S.check(dark == 0, "nothing of the book or the chat box shows under the window (" .. dark .. " dark points)")
end
S.tap("Start")

w = question("Connect an AI provider", "02_provider")
if KEYS then
    -- a reader with keys alone: down to the last row, and up again
    local before = w.selected.y
    for _i = 1, #w.layout - 1 do w:onFocusMove({ 0, 1 }) end
    S.check(before == 1 and w.selected.y == #w.layout and w:getFocusItem().text == "Skip", "down to Skip with the arrow keys")
    for _i = 1, #w.layout - 1 do w:onFocusMove({ 0, -1 }) end
    S.check(w.selected.y == 1, "and up again")
end
S.check(not w:getButtonById("foot1_2").enabled, "nothing is marked: Next is grey")
S.tap("○ DeepSeek")
drawnWell(w, "02_marked")
S.check(S.top() == w and w:getButtonById("foot1_2").enabled and features().provider == nil, "a mark, and nothing else")
S.tap("○ OpenAI")
drawnWell(w, "02_another")
S.check(rowsOf(w):find("○ DeepSeek", 1, true) ~= nil and rowsOf(w):find("● OpenAI |", 1, true) ~= nil, "one of them: " .. rowsOf(w))
S.tap("○ DeepSeek")
-- a tap beside the window is no answer
w:onTapClose(nil, { pos = require("ui/geometry"):new{ x = 1, y = Screen:getHeight() - 2, w = 0, h = 0 } })
S.settle()
S.check(S.top() == w, "a tap beside the window does nothing")
S.tap("Next")
local box
for i = #UIManager._window_stack, 1, -1 do
    local win = UIManager._window_stack[i].widget
    if win.setInputText and win.input_hint then box = win break end
end
S.check(box ~= nil and box.input_hint:find("platform.deepseek.com", 1, true) ~= nil, "the key box says where a key comes from")
S.shot("03_key")
S.tap("Cancel")
w = question("Connect an AI provider", "03b_cancelled")
S.check(rowsOf(w):find("● DeepSeek", 1, true) ~= nil, "as it was marked")
S.tap("Other providers…")
question("Other providers", "03c_others", { scrolls = true })
S.top():onClose()   -- the device's Back key
S.settle()
S.tap("Next")
for i = #UIManager._window_stack, 1, -1 do
    local win = UIManager._window_stack[i].widget
    if win.setInputText and win.input_hint then box = win break end
end
box:setInputText("a-made-up-key")
S.tap("Save")
question("AI provider", "04_after_key")
S.tap("Next")

question("Privacy", "05_privacy")
do
    -- as KOReader does on Android when the phone turns
    local function turn(mode)
        Screen:setRotationMode(mode)
        for _i, event in ipairs({ "SetDimensions", "ScreenResize", "RedrawCurrentPage" }) do
            UIManager:broadcastEvent(Event:new(event, Screen:getSize()))
        end
        S.settle()
    end
    local wide, high = Screen:getWidth(), Screen:getHeight()
    turn(1)
    S.check(Screen:getWidth() == high and Screen:getHeight() == wide, "the screen is turned")
    question("Privacy", "05a_turned")
    turn(0)
    question("Privacy", "05a_and_back")
end
S.tap("○ Block everything")
S.tap("Next")
question("Everything is blocked", "05b_blocked")
S.tap("Next")

-- every language at once, over buttons that stay
do
    w = question("Language", "06_languages", { scrolls = true })
    S.check(rowsOf(w):find("☑ English |", 1, true) == 1 and rowsOf(w):find("Answer Language: English | Back | Skip | Next", 1, true) ~= nil,
        "KOReader's own is ticked: " .. rowsOf(w))
    S.tap("☐ Deutsch")
    drawnWell(w, "06_ticked")
    S.tap("Answer Language: English")
    drawnWell(w, "06_answer_language")
    S.check(rowsOf(w):find("Answer Language: Deutsch", 1, true) ~= nil, "the answers' language: " .. rowsOf(w))
    S.check(w.cropping_widget ~= nil or Screen:getHeight() > 1500, "longer than this screen")
    if w.cropping_widget then
        local list, last = w.cropping_widget, w:getButtonById("foot2_3")
        local foot_at = last.dimen.y
        list:_scrollBy(0, 100000)
        drawnWell(w, "06_scrolled")
        S.check(last.dimen.y == foot_at and foot_at >= list.dimen.y + list.dimen.h, "the buttons stay under the list")
        S.shot("06b_scrolled")
        if KEYS then
            -- the arrow keys: into the list, which follows them, and out of it to the buttons
            for _i = 1, #w.layout - 1 do w:onFocusMove({ 0, 1 }) end
            UIManager:forceRePaint()
            S.check(w:getFocusItem().text == "Back" and last.dimen.y == foot_at, "down to Back: " .. tostring(w:getFocusItem().text))
            for _i = 1, #w.layout - 1 do w:onFocusMove({ 0, -1 }) end
            UIManager:forceRePaint()
            local focus = w:getFocusItem()
            S.check(focus.text:find("English", 1, true) ~= nil and focus.dimen.y >= list.dimen.y
                and focus.dimen.y + focus.dimen.h <= list.dimen.y + list.dimen.h, "and up again, to the first one: " .. tostring(focus.text))
        else
            list:_scrollBy(0, -100000)
        end
    end
    S.check(#(features().interaction_languages or {}) == 0, "nothing is written yet")
    S.tap("Next")
end

-- the question before, as it was answered, by the device's Back key
w = question("Long press on a word", "07_word")
w:onClose()
S.settle()
w = question("Language", "07b_back", { scrolls = true })
S.check(rowsOf(w):find("☑ English | ☑ Deutsch |", 1, true) == 1 and rowsOf(w):find("Answer Language: Deutsch", 1, true) ~= nil,
    "with its answer: " .. rowsOf(w))
S.tap("☑ Deutsch")
S.tap("Next")
S.tap("Another action for the bypass…")
question("Dictionary Bypass", "07c_actions", { scrolls = true })
S.tap("Back")
question("Long press on a word", "07d_word_again")
S.tap("○ KOReader's Dictionary in the Minimal Popup")
S.tap("Next")

w = question("Open it with a gesture", "08_gestures")
local CORNER = "Tap bottom-right corner for both (recommended)"
S.check(rowsOf(w) == "☑ " .. CORNER .. " | Quick Actions: Tap bottom-right corner | Quick Settings: Tap bottom-right corner | Back | Skip | Next",
    "the corner is suggested: " .. rowsOf(w))
S.tap("☑ " .. CORNER)
drawnWell(w, "08_off")
S.check(rowsOf(w):find("Quick Actions: not set | Quick Settings: not set", 1, true) ~= nil, "taken off, both rows say so")
S.tap("☐ " .. CORNER)
drawnWell(w, "08_on")
S.tap("Next")

w = question("Automatic backup", "08c_backup")
S.check(rowsOf(w) == "● Weekly (recommended) | ○ Daily | ○ Monthly | ○ No automatic backup | Back | Skip | Next",
    "Weekly is what it recommends")
S.check(features().auto_backup == nil, "nothing is on before an answer")
S.allowForks()
local function backups() return require("koassistant.storage.backup_manager"):new():listBackups() end
S.check(#backups() == 0, "and there is no backup yet")
S.tap("Next")

w = question("Icons", "09_icons")
S.check(rowsOf(w) == "● Show icons | ○ No icons | Back | Skip | Next", "the icons are suggested: " .. rowsOf(w))
S.waitFor(function() return #backups() == 1 end, 60)
do
    local made = backups()[1]
    local manifest = made and require("koassistant.storage.backup_manager"):new():validateBackup(made.path).manifest
    S.check(manifest and made.auto and made.ours and manifest.contents.kinds.settings == true and manifest.contents.kinds.api_keys == nil,
        "the first one is made meanwhile, without the key that was just saved")
    S.check(S.top().title == "Icons", "and nothing came over the question")
end
S.tap("○ No icons")
drawnWell(w, "09_no_icons")
S.tap("Next")

w = question("Setup complete", "10_finish")
-- (a KOReader whose Gestures plugin is not loaded reads the two gestures at its next start)
local for_gestures = w.text:find("Restart KOReader to finish.", 1, true) ~= nil
S.check(for_gestures == (S.plugin.ui.gestures == nil), "a restart is asked for where the gestures need one, and only there")
S.tap("Back")
w = question("Icons", "10b_back")
S.check(rowsOf(w):find("○ Show icons | ● No icons", 1, true) == 1, "back at the last question, with the No just given: " .. rowsOf(w))
S.tap("Next")
w = S.top()
for _i, line in ipairs({ "AI provider: DeepSeek", "Privacy: Block everything", "Language: English",
    "Long press on a word: KOReader's Dictionary in the Minimal Popup", "Automatic backup: Weekly", "Icons: off" }) do
    S.check(w.text:find("• " .. line, 1, true) ~= nil, "the last window says it: " .. line)
end
S.check(select(2, w.text:gsub("[Tt]ap bottom%-right corner", "")) == 2, "and both panels' gesture")
local f = features()
S.check(f.provider == "deepseek" and f.api_keys.deepseek ~= nil and f.dictionary_in_popup == true
    and f.auto_backup == "weekly" and f.enable_emoji_icons == false and f.interaction_languages[1] == "English", "every answer is stored")
S.check(S.plugin.settings:readSetting("setup_wizard_completed") == true, "and the setup is done")

-- Show icons after all: KOReader draws them from that moment, with no restart, whether it had a font for
-- them (KOA_EMOJI) or gets ours now (into this run's own folder). KOReader's own fonts say so, and a picture
do
    local SetupWizard, MarkFont = require("koassistant.ui.setup_wizard"), require("koassistant.ui.mark_font")
    local ICONS, own = "📄 📝 📓 🔍 🌐 🎭 📜 🔖 📖", require("datastorage"):getDataDir() .. "/fonts"
    local FontSettings = require("ui/elements/font_settings")
    local getPath = FontSettings.getPath
    FontSettings.getPath = function() return own end
    S.check(MarkFont.draws(ICONS) == (S.EMOJI == true) and SetupWizard.readFontState() == (S.EMOJI and "installed" or "missing"),
        "before it KOReader " .. (S.EMOJI and "has" or "has not") .. " got a font for the icons: " .. SetupWizard.readFontState())
    S.tap("Back")
    w = question("Icons", "10c_icons_after_all")
    S.check((w.text:find("Show icons installs the one KOAssistant brings (860 KB).", 1, true) ~= nil) == not S.EMOJI, "it says so: " .. w.text)
    S.tap("○ Show icons")
    S.tap("Next")
    w = question("Setup complete", "10d_with_icons")
    S.check(w.text:find("• Icons: on\n", 1, true) ~= nil and (w.text:find("estart", 1, true) ~= nil) == for_gestures,
        "the last window follows, and the icons ask for no restart: " .. w.text)
    S.check(MarkFont.draws(ICONS) == true and SetupWizard.readFontState() == "installed", "KOReader draws every one of them now")
    f = features()
    S.check(f.enable_emoji_icons and f.enable_emoji_panel_icons and f.enable_data_access_indicators
        and f._wizard_font_pending_confirm == nil, "and the three switches are on")
    if not S.EMOJI then
        S.check(require("libs/libkoreader-lfs").attributes(own .. "/" .. SetupWizard.FONT_FILE, "mode") == "file"
            and G_reader_settings:readSetting("font_ui_fallbacks")[1] == own .. "/" .. SetupWizard.FONT_FILE,
            "the font is there for KOReader's next starts")
    end
    S.tap("Open Quick Settings")
    S.settle()
    UIManager:forceRePaint()
    S.shot("10e_panel_with_icons")
    S.closeAll()
    -- (what follows reads rows without icons)
    f = features()
    for _i, key in ipairs({ "enable_emoji_icons", "enable_emoji_panel_icons", "enable_data_access_indicators" }) do f[key] = false end
    S.plugin.settings:saveSetting("features", f)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
    FontSettings.getPath = getPath
    SetupWizard.showTopicMenu(S.plugin)
end
UIManager:forceRePaint()
w = S.top()
S.check(w.title == "Setup Wizard" and page() == nil, "the topics stand over the reader's own page")
S.check(not w.cropping_widget, "all of them at once")
S.check(rowsOf(w):find("Long press on a word: ✓ Minimal Popup | ", 1, true) ~= nil, rowsOf(w))
S.shot("11_topics")
S.tap("Close")

-- ── 7. A page with no question on it ────────────────────────────────────────
S.closeAll()
local QuestionWindow = require("koassistant.ui.question_window")
local alone = QuestionWindow.page("KOAssistant Setup Wizard")
UIManager:show(alone)
UIManager:forceRePaint()
S.shot("12_page_alone")
alone:onTap()
S.check(page() == nil and S.top() == S.ui, "a tap closes a page that is left alone")

S.finish()
