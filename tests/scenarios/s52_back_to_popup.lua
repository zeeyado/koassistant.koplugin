--[[
From the full window back to the Minimal Popup (B707), on KOReader's real page
and the whole way of a run: a passage is selected, an action answers in the
popup, a tap in it opens the window.

  1. The chat window has Back to Popup under More…: the window closes and the
     popup stands where it stood, the same size, its passage marked on the page.
  2. A tap in it opens the window again on the page the reader had turned to,
     with the way back; and back again.
  3. What was changed in the window holds in the popup: Plain Text, and an
     answer saved to a note there arrives ticked.
  4. The button on the window's row, for a reader who put it there.
  5. A window that never was a popup has no such row, and greys the button;
     neither has the one a reply opens.
  6. The translate window has it under More…, a dictionary window in its gear.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = S.UIManager

local LONG = {}
for i = 1, 60 do LONG[i] = "The keeper's daughter lit the lamp on night " .. i .. " and wrote the wind in the book." end
local SHORT = "The lamp stands for the keeper's promise: it is lit whether a ship is due or not."
local answer = SHORT
-- (before the plugin is loaded: its dialogs keep the function they find)
require("koassistant.request.gpt_query").query = function(_messages, _cfg, cb) cb(true, answer) end
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

local SelectionMark = require("koassistant.ui.selection_mark")
local WindowButtons = require("koassistant.ui.window_buttons")

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_streaming = false,
    minimal_popup_mode = "always", minimal_popup_actions = { "translate", "quick_define", "explain" },
    render_markdown = true })
S.open("Mock Series 3")
W.prose(4)

local function isPopup(w) return type(w) == "table" and w.scroll_w ~= nil and w.expand ~= nil end
local function isWindow(w) return type(w) == "table" and w.showViewerSettings ~= nil end
local function boxOf(p)
    local d = p.movable and p.movable.dimen or p.frame.dimen
    return string.format("%d %d %d %d", d.x, d.y, d.w, d.h)
end
-- An action on a passage of the page, as the highlight menu runs it
local function run(action, skip, count)
    S.closeAll()
    if S.ui.highlight.clear then S.ui.highlight:clear() end
    W.select(skip or 12, count or 9)
    S.plugin:runOnSelection(S.plugin.action_service:getAction("highlight", action), S.ui.highlight)
    S.settle(1)
    UIManager:forceRePaint()
    return S.top()
end
local function tapIn(p)
    local d = p.frame.dimen
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = require("ui/time").now(),
        pos = Geom:new{ x = d.x + math.floor(d.w / 2), y = d.y + math.floor(d.h / 3), w = 0, h = 0 } }))
    S.settle(1)
    UIManager:forceRePaint()
    return S.top()
end
-- More…'s rows, and a tap on one of them
local function more(v)
    local menu = WindowButtons.showMore(v)
    S.settle(1)
    return menu and S.texts(menu) or {}, menu
end
local function backOf(list)
    for _idx, t in ipairs(list) do
        if tostring(t):find("Back to Popup", 1, true) then return t end
    end
end

-- ── 1. The chat window ──────────────────────────────────────────────────────
answer = table.concat(LONG, "\n\n")
local popup = run("explain")
if not S.check(isPopup(popup), "the answer arrives in the popup") then S.finish() end
local stood = boxOf(popup)
S.shot("1_popup")
S.check(SelectionMark.shown(), "its passage is marked on the page")
local v = tapIn(popup)
S.check(isWindow(v) and not SelectionMark.shown(), "a tap in it opens the chat window, the mark is gone")
local rows, menu = more(v)
S.check(backOf(rows) ~= nil, "More… has Back to Popup (" .. table.concat(rows, " | ") .. ")")
UIManager:forceRePaint()
S.shot("1_more")
-- (the reader has read on: page 3)
v.scroll_text_w:scrollText(1)
v.scroll_text_w:scrollText(1)
local function pageOf(w)
    local box = w.scroll_text_w.htmlbox_widget
    return box and box.page_number
end
local read_to = pageOf(v)
S.tap(backOf(rows), menu)
local p2 = S.top()
S.check(isPopup(p2) and p2 ~= popup and not UIManager:isWidgetShown(v), "the window is gone, the popup is back")
S.check(boxOf(p2) == stood, "where it stood, as large (" .. boxOf(p2) .. "; before " .. stood .. ")")
S.check(SelectionMark.shown(), "and the passage is marked again")
S.shot("1_back")

-- ── 2. And in again ─────────────────────────────────────────────────────────
local v2 = tapIn(p2)
S.check(isWindow(v2) and v2 ~= v, "a tap opens the window again")
S.check(read_to and read_to > 1 and pageOf(v2) == read_to, "on the page the reader had turned to ("
    .. tostring(pageOf(v2)) .. ", was " .. tostring(read_to) .. ")")
rows, menu = more(v2)
S.check(backOf(rows) ~= nil, "with the way back again")

-- ── 3. What was changed in the window ───────────────────────────────────────
UIManager:close(menu)
v2:toggleMarkdown()
S.settle(1)
v2 = S.top()
S.check(isWindow(v2) and v2.render_markdown == false, "Plain Text in the window")
v2:saveToNote()
S.settle(1)
local notes = 0
for _idx, a in ipairs(S.ui.annotation.annotations) do if a.note then notes = notes + 1 end end
S.check(notes == 1, "the answer is saved to a note there (" .. notes .. ")")
v2:backToPopup()
S.settle(1)
UIManager:forceRePaint()
local p3 = S.top()
S.check(isPopup(p3) and p3.scroll_w.text_widget ~= nil and not p3.scroll_w.htmlbox_widget, "the popup is Plain Text too")
S.check(isPopup(p3) and p3.kept == true, "and it says that the answer is kept")
S.shot("3_kept")
if isPopup(p3) then
    -- a tap on the tick takes it back out: the same record as the window's
    p3.keep.toggle(function(on) p3:setKept(on) end, p3)
    S.settle(1)
    notes = 0
    for _idx, a in ipairs(S.ui.annotation.annotations) do if a.note then notes = notes + 1 end end
    S.check(notes == 0 and p3.kept == false, "a tap on the tick takes it back out (" .. notes .. " left)")
end

-- ── 4. On the window's row ──────────────────────────────────────────────────
W.features({ chat_window_buttons = { "ask_another_question", "copy_chat", "to_popup", "top", "bottom", "more" } })
answer = SHORT
popup = run("explain")
stood = isPopup(popup) and boxOf(popup)
v = isPopup(popup) and tapIn(popup)
local button = isWindow(v) and v.button_table:getButtonById("to_popup")
S.check(button and button.enabled ~= false, "the row has the button, and it can be tapped")
S.shot("4_row")
if button then
    button:onTapSelectButton()
    S.settle(1)
    UIManager:forceRePaint()
    S.check(isPopup(S.top()) and boxOf(S.top()) == stood, "it leads back too, a short answer's popup as narrow as before")
end

-- ── 5. Windows with no popup behind them ────────────────────────────────────
W.features({ minimal_popup_mode = "off" })
v = run("explain")
button = isWindow(v) and v.button_table:getButtonById("to_popup")
S.check(button and button.enabled == false, "an answer that opened in its window: the button is grey")
W.features({ chat_window_buttons = {} })
v = run("explain")
rows, menu = more(v)
S.check(#rows > 0 and backOf(rows) == nil, "and More… has no such row")
UIManager:close(menu)
W.features({ minimal_popup_mode = "always" })
v = tapIn((run("explain")))
S.check(isWindow(v) and v.back_to_popup ~= nil, "(a window from the popup)")
if isWindow(v) and v.onAskQuestion then
    v:onAskQuestion("And the wind?")
    S.settle(1)
    UIManager:forceRePaint()
    local after = S.top()
    S.check(isWindow(after) and after ~= v and after.back_to_popup == nil, "a reply's window has no popup to go back to")
end

-- ── 6. Translations and the dictionary ──────────────────────────────────────
answer = "Une lampe brûle pour le bateau qui ne vient pas."
popup = run("translate")
S.check(isPopup(popup), "a translation arrives in the popup")
if isPopup(popup) then
    stood = boxOf(popup)
    v = tapIn(popup)
    S.check(isWindow(v) and v.translate_view, "a tap: the translate window")
    rows, menu = more(v)
    S.check(backOf(rows) ~= nil, "More… has the way back")
    S.tap(backOf(rows), menu)
    S.check(isPopup(S.top()) and boxOf(S.top()) == stood, "and the popup is where it was")
    v = tapIn(S.top())
    S.check(isWindow(v) and v.translate_view, "in again: a translate window")
end
do
    answer = "**lamp** /læmp/ *n.*\n\nA vessel with a wick that gives light."
    popup = run("quick_define", 14, 1)
    S.check(isPopup(popup), "a definition arrives in the popup")
    if isPopup(popup) then
        v = tapIn(popup)
        S.check(isWindow(v) and (v.compact_view or v.dictionary_view), "a tap: the dictionary window")
        v:showViewerSettings()
        S.settle(1)
        UIManager:forceRePaint()
        rows = S.texts()
        S.check(backOf(rows) ~= nil, "its gear has Back to Popup (" .. table.concat(rows, " | ") .. ")")
        S.shot("6_gear")
        if backOf(rows) then
            S.tap(backOf(rows))
            S.check(isPopup(S.top()), "and it leads back")
            v = tapIn(S.top())
            S.check(isWindow(v) and (v.compact_view or v.dictionary_view), "in again: a dictionary window")
        end
    end
end

S.finish()
