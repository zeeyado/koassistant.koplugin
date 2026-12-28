--[[
What a selection on the page does (B1147, B299), on KOReader's own page and menus.

- Our list of what KOReader does on a long press is KOReader's own, row for row, and a
  pick in the Text Selection window or in our Settings is the one KOReader's menu shows;
  picked, the next long press does it.
- Chat/Action as what a bypass runs: a held word and a dragged passage each open the
  input window on the text that was selected, with its place and what stands around it;
  the highlight menu and KOReader's dictionary stay away, and nothing is left selected.
- A bypass that is on wins over whatever KOReader is set to, but for "Do nothing".
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager, Geom = S.UIManager, require("ui/geometry")
local LongPress = require("koassistant.core.long_press")

-- What a message would send, caught before the network
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end
local sent
require("koassistant.request.gpt_query").query = function(messages, _config, done)
    local all = {}
    for i, message in ipairs(messages) do all[i] = tostring(message.content) end
    sent = table.concat(all, "\n")
    done(false, nil, "caught by the scenario")
end

S.shippedSettings()
S.features({ provider = "anthropic", model = "claude-sonnet-5-6", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, _emoji_font_offered = true })
S.open("Mock Series 3")
W.prose(4)

local reader, dict = S.ui.highlight, S.ui.dictionary
local function bypass(kind)
    W.features({ dictionary_bypass_enabled = kind == "dictionary", highlight_bypass_enabled = kind == "highlight",
        dictionary_bypass_action = "selection_chat", highlight_bypass_action = "selection_chat" })
    S.plugin:syncDictionaryBypass()
    S.plugin:syncHighlightBypass()
end

-- ── KOReader's list and ours ────────────────────────────────────────────────

local theirs = {}
reader:addToMainMenu(theirs)
local rows, own = {}, {}
for _i, item in ipairs(theirs.long_press.sub_item_table) do
    if item.radio then rows[#rows + 1] = item end
end
for _i, choice in ipairs(LongPress.choices()) do own[#own + 1] = choice.label end
local names = {}
for i, item in ipairs(rows) do names[i] = item.text end
S.check(#rows == 9 and table.concat(own, " | ") == table.concat(names, " | "), "our list is KOReader's: " .. table.concat(own, " | "))
S.check(LongPress.settingLabel() == theirs.long_press.text, "under KOReader's name: " .. tostring(theirs.long_press.text))
local function theirPick()
    for _i, item in ipairs(rows) do if item.checked_func() then return item.text end end
end

S.plugin:onKOAssistantAISettings()
S.settle()
S.tap("Text Selection…")
S.shot("window")
S.tap({ "^Long%-press on text: Ask with popup dialog ▾$" })
S.shot("list")
S.tap({ "Do nothing" })
S.check(S.top().title == "Text Selection" and S.find("Long-press on text: Do nothing ▾") == S.top(), "picked, the window is back and says it")
S.check(theirPick() == "Do nothing" and S.ui.view.highlight.disabled == true, "KOReader's own menu says it too: " .. tostring(theirPick()))
S.check(tostring(S.top().text):find("no bypass runs", 1, true) ~= nil, "and what it means stands above the rows: " .. tostring(S.top().text))
S.shot("do_nothing")
S.tap({ "^Long%-press on text: " })
S.tap({ "Highlight$" })
S.check(theirPick() == "Highlight" and S.ui.view.highlight.disabled == false, "another pick takes the block off: " .. tostring(theirPick()))
S.closeAll()

-- ── The page ────────────────────────────────────────────────────────────────

local function box(word) return { pos = Geom:new{ x = math.floor((word.x0 + word.x1) / 2), y = math.floor((word.y0 + word.y1) / 2), w = 0, h = 0 } } end
-- A line of prose in the middle of the page, its words' places on the screen
local function words()
    local doc = S.ui.document
    local out = {}
    local screen = S.Screen
    for y = math.floor(screen:getHeight() * 0.3), math.floor(screen:getHeight() * 0.7), 4 do
        out = {}
        local last
        for x = 4, screen:getWidth() - 4, 6 do
            local word = doc:getWordFromPosition({ x = x, y = y })
            local b = word and word.sbox
            if b and word.word ~= "" and (not last or b.x > last) then
                last = b.x + 1
                out[#out + 1] = { x0 = b.x, x1 = b.x + b.w, y0 = b.y, y1 = b.y + b.h, word = word.word }
            end
        end
        if #out >= 6 then return out end
    end
    return out
end
local line = words()
S.check(#line >= 6, "a line of words to press: " .. #line)

-- KOReader's own dictionary, counted instead of asked
local looked = 0
dict.stardictLookup = function() looked = looked + 1 end
local function word(at)
    reader:onHold(nil, box(at))
    reader:onHoldRelease()
    S.settle()
end
-- (`long`: the finger rests at the end, KOReader's way to its menu whatever is set)
local function passage(from, to, long)
    reader:onHold(nil, box(from))
    reader:onHoldPan(nil, box(to))
    if long then S.settle() end
    reader:onHoldRelease()
    S.settle()
end
-- the input window, whatever stands over it (the keyboard)
local function input()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function clear()
    S.closeAll()
    if reader.clear then reader:clear() end
end

for _i, one in ipairs({
    { kind = "dictionary", what = "a held word", press = function() word(line[4]) end, first = 4, last = 4 },
    { kind = "highlight", what = "a passage", press = function() passage(line[2], line[5]) end, first = 2, last = 5 },
}) do
    clear()
    bypass(one.kind)
    looked, sent = 0, nil
    one.press()
    local w = input()
    S.check(w ~= nil, one.what .. " opens the input window: " .. tostring(S.top() and S.top().title))
    S.check(looked == 0 and reader.highlight_dialog == nil, "neither KOReader's dictionary nor the highlight menu came up")
    S.check(reader.selected_text == nil, "nothing is left selected")
    S.shot(one.kind)
    if w then
        w:setInputText("What is meant here?")
        S.tap("Send")
        S.waitFor(function() return sent ~= nil end, 5)
        local picked = {}
        for i = one.first, one.last do picked[#picked + 1] = line[i].word end
        picked = table.concat(picked, " ")
        -- (KOReader's word is without the full stop it stands before)
        local plain = tostring(sent):gsub("[%.,;:]", "")
        S.check(plain:find("What is meant here?", 1, true) and plain:find("Selected text\n\"" .. picked .. "\"", 1, true)
            and plain:find(">>>" .. picked .. "<<<", 1, true), "a message sent from it is about \"" .. picked .. "\", with what stands around it")
    end
end

-- the same with KOReader set to something else: the bypass wins, but not over Do nothing
for _i, one in ipairs({ { set = "translate", opens = true }, { set = "nothing", opens = false } }) do
    clear()
    LongPress.apply({ action = one.set }, G_reader_settings, S.ui.view)
    passage(line[2], line[5])
    S.check((input() ~= nil) == one.opens, "KOReader set to \"" .. LongPress.actionLabel(one.set) .. "\": the bypass "
        .. (one.opens and "runs all the same" or "does not run"))
end
LongPress.apply({ action = "ask" }, G_reader_settings, S.ui.view)
clear()
passage(line[2], line[5], true)
S.check(input() == nil and reader.highlight_dialog ~= nil and S.find("Chat/Action") == reader.highlight_dialog,
    "a finger that rests at the end still brings the highlight menu")
clear()
S.finish()
