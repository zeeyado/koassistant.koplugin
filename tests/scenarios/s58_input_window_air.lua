--[[
The Chat/Action window keeps a little air above it.

KOReader centers an input window in the room its keyboard leaves, and keeps that room free before
the keyboard is up. One that is taller than the room it puts at the very top edge of the screen,
and with its rows of actions this window is taller on every e-reader. On KOReader's own windows:

  1. From a highlight and for the book: the window stands a few pixels below the edge.
  2. Its text box holds three lines, with no blank rest of a fourth.
  3. The keyboard changes neither, and with every action shown the window still ends on the screen.
  4. A window that is shorter than the room (a general chat) is centered as KOReader does it.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })

-- (a reader without a keyboard of its own: with one, KOReader keeps no room for its on-screen one)
local Device = require("device")
Device.hasKeyboard = function() return false end
Device.hasScreenKB = Device.hasKeyboard
local Screen = Device.screen
local AIR = require("ui/size").padding.large

S.open("Mock Series 3")
W.prose(4)
-- (a home that starts here shows its privacy notice over the first window)
S.plugin:onKOAssistantBookChat()
S.settle()
S.closeAll()

-- Where the window on screen stands: its top, its end, and the room above KOReader's keyboard
local function window(name)
    local d = S.plugin.current_input_dialog
    local frame = d.dialog_frame.dimen
    local room = Screen:getHeight() - d._input_widget:getKeyboardDimen().h
    S.note(name .. ": from", frame.y, "to", frame.y + frame.h, "of", Screen:getHeight(), "with", room, "above the keyboard")
    S.shot(name)
    return frame.y, frame.y + frame.h, frame.h > room
end
local function fromHighlight()
    W.select(0, 16)
    W.highlightMenu()
    S.tap({ "^Chat/Action" })
    S.settle()
end

-- ── 1. A few pixels of air ──────────────────────────────────────────────────
fromHighlight()
local top, _bottom, taller = window("highlight")
S.check(taller, "(from a highlight the window is taller than the room above the keyboard)")
S.check(top == AIR, "from a highlight it stands below the screen's edge, not at it")

-- ── 2. Three lines ──────────────────────────────────────────────────────────
do
    local box = S.plugin.current_input_dialog._input_widget
    local lines = box.height / box:getLineHeight()
    S.check(lines >= 3 and lines < 3.2, string.format("its text box is three lines high (%.2f)", lines))
end

-- ── 3. The keyboard, and every action ───────────────────────────────────────
S.plugin.current_input_dialog:onShowKeyboard()
S.settle()
S.check(window("keyboard") == AIR, "with the keyboard up it stands where it stood")
S.plugin.current_input_dialog:onCloseKeyboard()
S.settle()
S.tap({ "^Show More Actions" })
S.settle()
local more_top, more_bottom = window("every_action")
-- (on a small screen it takes nearly all of it: half of what is left stands above it)
local left = Screen:getHeight() - (more_bottom - more_top)
S.check(more_top == math.min(AIR, math.floor(left / 2)) and more_bottom <= Screen:getHeight(),
    "with every action shown too, and it ends on the screen")
S.closeAll()

S.plugin:onKOAssistantBookChat()
S.settle()
S.check(window("book") == AIR, "for the book as well")
S.closeAll()

-- ── 4. A short window ───────────────────────────────────────────────────────
S.plugin:onKOAssistantGeneralChat()
S.settle()
local general_top, general_bottom, general_taller = window("general")
local room = Screen:getHeight() - S.plugin.current_input_dialog._input_widget:getKeyboardDimen().h
S.check(not general_taller and math.abs(general_top - (room - general_bottom)) <= 1,
    "a window shorter than the room is centered in it, as before")
S.closeAll()

S.finish()
