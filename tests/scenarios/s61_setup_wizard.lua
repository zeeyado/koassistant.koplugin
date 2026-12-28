--[[
The first setup, walked as a new reader walks it (B1063), in KOReader's own
dialogs: through the door that brings it (the first thing opened), one answer
to a window.

  1. Its page: it covers the screen, the reader's book and what they had just
     opened with it, from the first question to the last.
  2. Every window begins at one height, is whole on the screen, and scrolls
     only where it is the list of all languages. Its heading stands alone, the
     strip under it has a bar for each question.
  3. The arrow keys reach every answer, and nothing else.
  4. A key saved in the box between two windows; each answer stored; what the
     last window says of them. Then the page is gone and nothing is left on
     the screen but the topics. The backup that the answer Weekly begins (B1128)
     is made meanwhile, in a real child process, with nothing on the screen.
  5. The screen turned in the middle of it (an Android phone: every window is
     told): the page fills it, the question stands on it as before.
  6. A tap that finds no question closes the page: nobody is shut in.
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
    S.check((w.cropping_widget ~= nil) == (opts.scrolls == true), name .. (opts.scrolls and ": a list that scrolls" or ": nothing scrolls"))
    local p, over = page()
    S.check(p ~= nil and over == 1 and p.dimen.w == Screen:getWidth() and p.dimen.h == Screen:getHeight(),
        name .. ": over the page, and nothing else in between")
    -- the part under the heading takes no place among the arrow keys' stops
    if KEYS then S.check(#w.layout == #w.buttons, name .. ": the arrow keys stop at the answers (" .. #w.layout .. " rows)") end
    S.shot(name)
    return w
end

local function features() return S.plugin.settings:readSetting("features") end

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
S.tap("DeepSeek")
local box
for i = #UIManager._window_stack, 1, -1 do
    local win = UIManager._window_stack[i].widget
    if win.setInputText and win.input_hint then box = win break end
end
S.check(box ~= nil and box.input_hint:find("platform.deepseek.com", 1, true) ~= nil, "the key box says where a key comes from")
S.shot("03_key")
S.tap("Cancel")
question("Connect an AI provider", "03b_cancelled")
S.tap("DeepSeek")
for i = #UIManager._window_stack, 1, -1 do
    local win = UIManager._window_stack[i].widget
    if win.setInputText and win.input_hint then box = win break end
end
box:setInputText("a-made-up-key")
S.tap("Save")
question("AI provider", "04_after_key")
S.tap("Continue")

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
question("Everything is blocked", "05b_blocked")
S.tap("Continue")

question("Language", "06_language")
S.tap("Another language…")
question("Language", "06b_languages", { scrolls = Screen:getHeight() < 1500 })
S.top():onClose()   -- Back, or a tap beside it
S.settle()
question("Language", "06c_back")
S.tap("English")

question("Long press on a word", "07_word")
S.tap("○ The dictionary in a small popup")

question("Open it with a gesture", "08_gestures")
S.tap("Assign both to tap bottom-right corner")
question("Open it with a gesture", "08b_assigned")
S.tap("Done")

w = question("Automatic backup", "08c_backup")
S.check(table.concat(S.texts(w), " | ") == "○ Weekly (recommended) | ○ Daily | ○ Monthly | ● No automatic backup | Skip",
    "off is what holds, Weekly is what it recommends")
S.check(features().auto_backup == nil, "nothing is on before an answer")
S.allowForks()
local function backups() return require("koassistant.storage.backup_manager"):new():listBackups() end
S.check(#backups() == 0, "and there is no backup yet")
S.tap("○ Weekly (recommended)")

question("Icons", "09_icons")
S.waitFor(function() return #backups() == 1 end, 60)
do
    local made = backups()[1]
    local manifest = made and require("koassistant.storage.backup_manager"):new():validateBackup(made.path).manifest
    S.check(manifest and made.auto and made.ours and manifest.contents.kinds.settings == true and manifest.contents.kinds.api_keys == nil,
        "the first one is made meanwhile, without the key that was just saved")
    S.check(S.top().title == "Icons", "and nothing came over the question")
end
S.tap("● No icons")

w = question("Setup complete", "10_finish")
for _i, line in ipairs({ "AI provider: DeepSeek", "Privacy: Block everything", "Language: English",
    "Long press on a word: the dictionary in a small popup", "Automatic backup: Weekly", "Icons: off" }) do
    S.check(w.text:find("• " .. line, 1, true) ~= nil, "the last window says it: " .. line)
end
S.check(select(2, w.text:gsub("[Tt]ap bottom%-right corner", "")) == 2, "and both panels' gesture")
local f = features()
S.check(f.provider == "deepseek" and f.api_keys.deepseek ~= nil and f.dictionary_in_popup == true
    and f.auto_backup == "weekly" and f.enable_emoji_icons == false and f.interaction_languages[1] == "English", "every answer is stored")
S.check(S.plugin.settings:readSetting("setup_wizard_completed") == true, "and the setup is done")
S.tap("More choices…")
UIManager:forceRePaint()
w = S.top()
S.check(w.title == "Setup Wizard" and page() == nil, "the topics stand over the reader's own page")
S.check(not w.cropping_widget, "all of them at once")
S.shot("11_topics")
S.tap("Close")

-- ── 6. A page with no question on it ────────────────────────────────────────
S.closeAll()
local QuestionWindow = require("koassistant.ui.question_window")
local alone = QuestionWindow.page("KOAssistant Setup Wizard")
UIManager:show(alone)
UIManager:forceRePaint()
S.shot("12_page_alone")
alone:onTap()
S.check(page() == nil and S.top() == S.ui, "a tap closes a page that is left alone")

S.finish()
