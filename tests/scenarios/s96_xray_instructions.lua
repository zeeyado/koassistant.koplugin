--[[
The reader's own instructions for a book's X-Ray, by the taps a reader makes (B979).

One text, kept with the book (or with its group or folder), which every build and every update of
its X-Ray reads. What a request says of it is pinned by tests/unit/test_xray_instructions.lua; here
is what a reader sees and does:

  1. Book Settings ▸ X-Ray: the row says "not set" and opens the box. What is typed and saved is
     the book's, and the row says how it begins; Cancel keeps what there was.
  2. The X-Ray's form: the button beside Preset says whether there is a text, opens the same box
     with the text in it, and leads back to the form as it was; an emptied box takes the text away.
  3. This box, and the one of a book's Background that is built the same way, stand above
     KOReader's on-screen keyboard with all their buttons: upright, on a turned screen (where the
     keyboard takes more than half of the height), with a small model's grey line, and after the
     keyboard became one of another height.
  4. The grey line is there on a small model alone; a tap puts the keyboard away and says more.
  5. A group's text counts for its books: a book's row says whose it is, its box offers to follow
     the group again.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager
local Event = require("ui/event")
local Geom = require("ui/geometry")

-- KOReader's on-screen keyboard on a device with a real one too (a computer
-- shows none unless its reader asked for it)
_G.G_reader_settings:saveSetting("virtual_keyboard_enabled", true)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false })
local BookGroups = require("koassistant.books.book_groups")
local BookSettings = require("koassistant.books.book_settings")
local ModelLists = require("koassistant.request.model_lists")
local KEY = BookSettings.KEY_XRAY_INSTRUCTIONS

local first = S.book("Mock Series 1")
S.open(first)

local function list() return table.concat(S.texts(), " | ") end
local function rowOf(pattern)
    for _i, t in ipairs(S.texts()) do if t:find(pattern) then return t end end
    return "(no row " .. pattern .. ": " .. list() .. ")"
end
local function kept() return W.bookDS(first):readSetting(KEY) end
local function keyboard()
    for _i, w in ipairs(UIManager._window_stack) do
        if w.widget.name == "VirtualKeyboard" then return w.widget end
    end
end
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
-- Whether the open box stands whole above the keyboard, its lowest button too, and how many
-- lines of the text it shows
local function stands(what, fewest)
    UIManager:forceRePaint()
    local w, keys = box(), keyboard()
    local room = S.Screen:getHeight() - (keys and keys.dimen.h or 0)
    local frame, lowest = w.dialog_frame.dimen, 0
    for _i, b in ipairs(S.buttons(w)) do
        local at = b.button[1].dimen
        lowest = math.max(lowest, at.y + at.h)
    end
    local lines = math.floor(w.text_height / w._input_widget:getLineHeight())
    S.check(keys ~= nil, what .. ": the keyboard is there")
    S.check(frame.y >= 0 and frame.y + frame.h <= room and lowest <= room, string.format(
        "%s: above the keyboard with every button (the box from %d to %d, its lowest button to %d, the keyboard from %d; %d lines of text)",
        what, frame.y, frame.y + frame.h, lowest, room, lines))
    S.check(lines >= (fewest or 3), what .. ": room for at least " .. (fewest or 3) .. " lines of text")
end

-- ── 1. The book's settings ──────────────────────────────────────────────────
local TEXT = "Add each person's name in Arabic script as another name."
local function xraySettings()
    S.closeAll()
    BookSettings.show({ plugin = S.plugin, ui = S.ui })
    S.settle()
    S.tap({ "^X%-Ray" })
end
local function row() return rowOf("^X%-Ray instructions") end
xraySettings()
S.check(row() == "X-Ray instructions: not set", "1: " .. row())
S.shot("1_settings_not_set")
S.tap("X-Ray instructions: not set")
S.check(box() ~= nil and box().title == "Instructions for the X-Ray (this book)", "1: it opens the box")
stands("1, empty")
S.shot("1_box_empty")
box():setInputText(TEXT)
S.tap("Cancel", box())
S.check(kept() == nil and row() == "X-Ray instructions: not set", "1: Cancel keeps nothing, and leads back")
S.tap("X-Ray instructions: not set")
box():setInputText(TEXT)
S.tap("Save", box())
S.check(kept() == TEXT, "1: Save keeps it with the book")
S.check(row():find("X-Ray instructions: Add each person's name in ", 1, true) == 1, "1: the row says how it begins: " .. row())

-- ── 2. The form ─────────────────────────────────────────────────────────────
S.closeAll()
local action = S.plugin.action_service:getAction("book", "xray")
S.plugin:_showXrayCreationChooser(action, "xray", function() end)
S.settle()
local function picked()
    local out = {}
    for _i, b in ipairs(S.buttons()) do if b.checked then out[#out + 1] = b.text end end
    return table.concat(out, " + ")
end
local before = picked()
S.tap({ "^Up to my position" })
S.tap("In 1 checkpoint, now")
local now = picked()
S.check(now ~= before, "2: (two picks in the form: " .. now .. ")")
S.shot("2_form")
S.tap("Instructions: set ▾")
S.check(box() ~= nil and box():getInputText() == TEXT, "2: the form's button opens the box, the text in it")
stands("2, with a text")
S.tap("Cancel", box())
S.check(S.find("Instructions: set ▾") ~= nil and picked() == now, "2: back in the form, its picks as they were: " .. picked())
S.tap("Instructions: set ▾")
box():setInputText("")
S.tap("Save", box())
S.check(kept() == nil and S.find("Instructions: not set ▾") ~= nil and picked() == now,
    "2: an emptied box takes the text away: " .. list())
S.closeAll()

-- ── 3. and 4. Above the keyboard, and the grey line ─────────────────────────
local GREY = "⚠ A small model follows this only in part. Tap for more."
local function greyLine()
    for _i, holder in ipairs(box()._added_widgets or {}) do
        local line = holder[1]
        if line[1] and line[1].text == GREY then return line end
    end
end
local function instructions() BookSettings.showXrayInstructions({ ui = S.ui, plugin = S.plugin }) S.settle() end
local function background() BookSettings.showBackgroundEditor({ ui = S.ui, plugin = S.plugin }) S.settle() end
local function model(id)
    S.plugin:switchModel("anthropic", id)
    S.closeAll()
end
local LONG = ("The names are spelled in two ways here, and the older one counts. "):rep(20)
-- (`explained` = the text under the title is there: a turned screen has no room for it)
local function bothBoxes(where, explained)
    model(ModelLists.getModelForTier("anthropic", "standard"))
    instructions()
    S.check(greyLine() == nil, where .. ": no grey line for a middle model")
    stands(where .. ", the instructions")
    S.check((box().description ~= nil) == explained, where .. ": what the text does "
        .. (explained and "stands under the title" or "is left out, for the keyboard's sake"))
    S.closeAll()
    model(ModelLists.getModelForTier("anthropic", "fast"))
    instructions()
    S.check(greyLine() ~= nil, where .. ": the grey line for a small one")
    box():setInputText(LONG)
    stands(where .. ", with the grey line and a long text")
    S.shot((where:gsub(" ", "_")) .. "_grey_line")
    -- (as a finger does it: the box takes taps too, to put the keyboard away)
    local at = greyLine().dimen
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = require("ui/time").now(),
        pos = Geom:new{ x = at.x + math.floor(at.w / 2), y = at.y + math.floor(at.h / 2), w = 0, h = 0 } }))
    S.settle()
    UIManager:forceRePaint()
    S.check(keyboard() == nil and tostring(S.top().text):find("The fastest, cheapest models follow these instructions for some entries", 1, true) == 1,
        where .. ": a tap on it says what it means, the keyboard away")
    S.shot((where:gsub(" ", "_")) .. "_what_it_means")
    S.top():onTapClose()
    S.settle()
    S.check(box() ~= nil and box():getInputText() == LONG, where .. ": and the box is there again, the typed text in it")
    S.closeAll()
    background()
    stands(where .. ", the Background")
    S.shot((where:gsub(" ", "_")) .. "_background")
    S.closeAll()
end
bothBoxes("upright", true)

-- A keyboard with fewer rows, and back: the box is laid out again at each change
instructions()
box():setInputText(LONG)
local english = keyboard().dimen.h
keyboard():setKeyboardLayout("ar")
S.settle()
S.check(keyboard().dimen.h < english, "3: (another keyboard is lower: " .. keyboard().dimen.h .. " for " .. english .. ")")
stands("3, over the lower keyboard")
local wide = box().text_height
keyboard():setKeyboardLayout("en")
S.settle()
S.check(keyboard().dimen.h == english, "3: (and the first one again)")
stands("3, over the higher one again")
S.check(box().text_height <= wide and box():getInputText() == LONG, "3: the text gives the room, and stays")
S.closeAll()

-- The screen turned
local upright = S.Screen:getWidth()
UIManager:sendEvent(Event:new("SetRotationMode", 1))
S.settle()
S.check(S.Screen:getWidth() > upright, "3: (the screen is turned: " .. S.Screen:getWidth() .. "x" .. S.Screen:getHeight() .. ")")
bothBoxes("turned", false)
UIManager:sendEvent(Event:new("SetRotationMode", 0))
S.settle()

-- ── 5. A group's ────────────────────────────────────────────────────────────
local group = BookGroups.groupsFor(first)[1]
require("koassistant.books.group_settings").show({ group_id = group.id, plugin = S.plugin, ui = S.ui })
S.settle()
S.tap({ "^X%-Ray" })
S.tap("X-Ray instructions: not set")
S.check(box() ~= nil and box().title == "Instructions for the X-Ray (this group)", "5: a group's own box")
box():setInputText("Leave out titles like Mr. and Mrs.")
S.tap("Save", box())
S.check(BookGroups.byId(group.id).settings[KEY] == "Leave out titles like Mr. and Mrs.", "5: kept with the group")
S.tap("Apply")
S.check(row():find("X-Ray instructions: Leave out titles like ", 1, true) == 1, "5: the group's row says how it begins: " .. row())
S.shot("5_group")
xraySettings()
local name = require("koassistant.books.book_groups_ui").displayName(group)
S.check(row() == "X-Ray instructions: Follow group " .. name, "5: a book of the group says whose it is: " .. row())
S.tap(row())
S.check(box():getInputText() == "Leave out titles like Mr. and Mrs.", "5: its box shows the group's text")
stands("5, with the group's row")
S.shot("5_book_follows")
S.tap("Save", box())
S.check(row() == "X-Ray instructions: Follow group " .. name, "5: saved as it is, it goes on following: " .. row())
S.tap(row())
box():setInputText(TEXT)
S.tap("Save", box())
S.check(kept() == TEXT and row():find("Add each person's name in ", 1, true) ~= nil, "5: a text of its own counts for this book: " .. row())
S.tap(row())
S.tap({ "^○ Follow group " .. name }, box())
S.check(row() == "X-Ray instructions: Follow group " .. name, "5: and one tap follows the group again: " .. row())
S.finish()
