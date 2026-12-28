--[[
A notice of ours takes a second line when its text is wider than the screen
(koassistant/ui/notice.lua, B1164), on KOReader's own widgets.

- a short one is KOReader's as it is; a longer one stands whole on two lines, inside the
  screen; one that is longer still ends in "…" on its second line;
- it takes the room of two among the notices on the screen: one shown while it stands
  comes under it, and it comes under the ones that were there;
- it stays long enough to be read, goes at a touch, and leaves its places free;
- from a door of the plugin's: a folder that was renamed, both names in the notice.

Run: sh tests/scenarios/run.sh <scratch dir> s94_notices
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Notice = require("koassistant.ui.notice")
local Notification = require("ui/widget/notification")
local UIManager, Screen = S.UIManager, S.Screen

S.shippedSettings()
S.makeEpub(S.BOOKS, "lamp", "The Lamp", { "<h1>One</h1><p>The lamp burns all night, and nobody asks who fills it.</p>" })
S.open("lamp")

local SHORT = "Saved to this book's notes"
local TWO = "The settings of this book were kept, and the ones of its group stay as they were before."
local LONG = TWO .. " " .. TWO .. " " .. TWO

--- What a notice that was just shown looks like
local function look(o)
    UIManager:show(o)
    UIManager:forceRePaint()
    local lines, cut = S.noticeLines(o)
    return { lines = lines, whole = not cut, at = o.frame.dimen }
end
local function inside(at) return at.x >= 0 and at.x + at.w <= Screen:getWidth() and at.y >= 0 end
local function over(a, b) return a.y + a.h > b.y end

local koreaders = Notification:new{ text = SHORT }
local theirs = look(koreaders)
UIManager:close(koreaders)

local short = Notice:new{ text = SHORT }
local s = look(short)
S.check(s.lines == 1 and s.at.w == theirs.at.w and s.at.h == theirs.at.h and s.at.y == theirs.at.y and short.timeout == Notification.timeout,
    "a short one is KOReader's own")
S.shot("1_short")

local two = Notice:new{ text = TWO }
local t = look(two)
S.check(t.lines == 2 and t.whole and inside(t.at), "a longer one stands whole on two lines (" .. t.at.w .. "x" .. t.at.h .. " on " .. Screen:getWidth() .. ")")
S.check(not over(s.at, t.at), "under the one that was there")
S.check(two.timeout == 4, "and stays longer: " .. tostring(two.timeout))
local after = Notification:new{ text = SHORT }
local a = look(after)
S.check(not over(t.at, a.at), "KOReader's next one comes under both its lines")
S.shot("2_two_lines")
UIManager:close(short)
UIManager:close(two)
UIManager:close(after)

local long = Notice:new{ text = LONG, timeout = 7 }
local l = look(long)
S.check(l.lines == 2 and not l.whole and l.at.h == t.at.h and l.at.y == s.at.y, "one that is longer still has two lines too, and the places before it are free again")
S.check(long.frame[1].height_overflow_show_ellipsis == true and long.timeout == 7, "it ends in three dots, and stays as long as it was told to")
S.shot("3_longer_still")

-- A touch takes it off, as it does KOReader's
UIManager:sendEvent(require("ui/event"):new("Gesture", { ges = "tap", pos = require("ui/geometry"):new{ x = 5, y = Screen:getHeight() - 5, w = 0, h = 0 } }))
S.settle()
local gone = true
for _i, w in ipairs(UIManager._window_stack) do gone = gone and w.widget ~= long end
S.check(gone, "a touch anywhere takes it away")
local again = Notice:new{ text = SHORT }
S.check(look(again).at.y == s.at.y, "and the next one stands at the top")
UIManager:close(again)
S.closeAll()

-- ── From one of the plugin's own doors ──────────────────────────────────────

local OLD, NEW = S.BOOKS .. "/Letters of the lighthouse keepers", S.BOOKS .. "/Letters and diaries of the northern coast"
assert(require("libs/libkoreader-lfs").mkdir(NEW))
require("koassistant.books.folder_settings").set(OLD, { koassistant_book_web_search = true })
local shown
local show = UIManager.show
UIManager.show = function(self, w, ...)
    if type(w) == "table" and w._shown_idx then shown = w end
    return show(self, w, ...)
end
require("koassistant.books.folder_settings_ui").askGone(OLD, { plugin = S.plugin })
S.settle()
S.tap("Choose where it is…")
S.top().onConfirm(NEW)
UIManager:forceRePaint()
UIManager.show = show
S.check(shown ~= nil and shown.text:find("^The settings of ") ~= nil, "a folder that was renamed: " .. tostring(shown and shown.text))
S.check(shown ~= nil and shown.frame[1].vertical_string_list ~= nil and #shown.frame[1].vertical_string_list == 2, "both its names fit, on two lines")
S.shot("4_two_names")
S.closeAll()
S.finish()
