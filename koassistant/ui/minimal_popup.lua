--[[--
Minimal response popup ("minimal popup" view mode).

A small window with just the answer: no title bar, and no buttons unless its
caller hands it some (`buttons`, below). Tap inside = hand off to the full
viewer (on_expand); tap outside = dismiss. As tall as its
answer up to a cap (CAP of the screen); a longer answer scrolls inside it (a
swipe up or down, or the page keys). No page key closes the popup (B960):
with nothing more that way it goes on to the next of several answers, else it
does nothing, and the page under the popup never turns. A word or a passage
held in the text is its caller's (on_select): for an answer, what the chat
window does with one (a word is looked up, a passage gets the selection menu).

The box moves by its grip, a short grey bar in the blank over its text: a
drag that starts there takes the box along at once (Grip, gripPlace). It moves
as KOReader's own windows do too, by a hold and a drag, and a hold is the
box's wherever it lands on no text (holdOwner): on the frame's margin, in a
strip just outside its border, on the white inside the text's area. A hold on
a line of text is the text's, so every selection stays. Lifted where it began,
a hold on the box puts it back where it first stood, and there it turns the
box see-through, or solid again (onBoxLifted: KOReader's own switch for its
windows, which would send a box placed by a selection to the middle of the
screen first).

The text sits as far from the frame's top and bottom as from its sides: the
content starts at the top of its area (no margin of its own above the first
line, see ChatGPTViewer:answerWidget), and under a text that fits the frame
pads only what the fit did not already leave blank there (footPadding).

Two shapes (`style`, features.minimal_popup_style):
- "box" (default): a rounded box next to the highlight via MovableContainer's
  `anchor` where the place of what the answer is about is known
  (SelectionMark.boxes: a selection in any document, a picked part of a page;
  centered otherwise). As wide as KOReader's own dictionary window at its normal size
  (SIDE), with the chat window's text inset: a box exactly as wide as the
  chat window a tap opens read as a piece of that window. A short answer's
  box is as narrow as its widest line (hugText, B838: where that saves a
  finger's width, never under LEAST_FINGERS), its middle under the
  selection's (boxLeft). Deliberately independent of KOReader's own
  "highlight dialog position" setting and of its large dictionary window.
- "panel": a panel at the foot of the screen, from edge to edge under a rule,
  the look of KOReader's footnote popup (KOReader's own FootnoteWidget passes
  no resource folder, so it cannot load the Markdown view's fonts on MuPDF
  1.28: this is the plugin's frame around the same content widget).

An answer that can be kept with the passage carries a small mark (`keep`,
its caller's): a plus until the answer is kept, a tick once it is, a bare
sign inside the frame's foot corner (keepPlace). It takes no room: the frame
is the size it is without the mark, and the sign's strokes lie in the blank
the frame keeps beside and under its text. A tap on it keeps the answer or
takes it back out; a hold opens the popup's menu while the finger still rests
there, as a held button's does (openMenu, below).
The sign is small; where a touch counts as the mark's is a finger wide on any
screen (fingerSize, B801: KOReader's screen units follow a screen's width in
pixels, and on a phone they come out over a quarter smaller than on an
e-reader as wide in pixels).

What it shows is its caller's: `content(width, height, dialog)` returns the
scrolling widget that shows the answer in a text area that size. For an
answer that is the chat window's own drawing (ChatGPTViewer:answerWidget: the
Markdown view where the window a tap opens would show Markdown, the plain-text
widget where it would show Plain Text), so the popup IS that window's view of
the answer and this module builds no HTML of its own. Without a builder the
popup shows `text` as plain text in KOReader's interface font.

Several answers to one question (a lookup's dictionaries, `turn`, B832):
one low line at the frame's foot turns from one to the next, the count
between two arrows that stand close by it (the keep mark has the other foot
corner). Where a touch is an arrow's is wider than the arrow: a finger each
side of the count's middle (turnPlace). A swipe left or right turns too, and
so does a page key at the end of an answer, which shows the one before at its
end; a hold on an arrow goes to the first or the last (a hold on a line of
text stays the text's where an arrow's touch reaches over it). All of it as
in KOReader's dictionary window.
The line is small text right under the answer, where the frame's own foot
would be (B921: as a row of its own under a blank it took three lines'
height). A caller's `caption` (a dictionary's name) stands in grey beside the
count, or alone in that line for one answer, cut with an ellipsis to the room
the line has: it never widens the box. Where the caller lists its answers
(`turn.list`) a small sign after the caption says that a tap there opens the
list (listPlace). Each answer is shown in a new popup IN
THE PLACE of the one before (`stay`, placed()): the same width (a popup that
turns does not hug a short answer), the same side of the word, the edge by
the word where it was, as tall as that answer needs.

A caller's row of buttons (`buttons`, B1009: an entry of KOReader's
dictionary, for a reader who turned the row on) stands under the text, in the
same border under a thin grey line: the text's part above it is as it is
without one, corner sign and foot line included. Which buttons, in which
order, as many as fit, the rest under More…: the engine of the windows' rows
(window_buttons.lua), for which this popup is the window. A popup with a row
is always as wide as it gets, and a touch between two buttons does nothing.

No swipe and no drag that starts anywhere but on the grip moves the box, as
the text of KOReader's dictionary window moves nothing: a swipe is the text's
(it scrolls) or turns to the next answer, and elsewhere what moves the box is
a hold on white and a drag.

A kept note shown again carries the other sign in the same corner (`more`,
its caller's menu): a tap on the sign or anywhere inside the popup opens the
menu, and a row that does something with the note closes the popup too. Such
a popup may be taller (NOTE_CAP): it is read for itself, a new answer against
its page.

One menu for every popup with a sign (openMenu, B1067): it hangs from the
popup's corner that holds the sign (menuAnchor), outside the frame where the
screen has room for it, so the answer stays whole. First what is done once
with what the popup shows, then the popup's switches, which take effect at
once under the menu and go back the same way (its shape, its font size, its
caller's own), then the doors to a feature's panel (settingsRows: the
settings of what the popup shows, a dictionary entry or a translation, then
the popup's own, B983; settingsRow, openSettings: the panel a hold on a Quick
Settings tile shows, over the popup). After a switch and after that panel
what the popup shows is shown again as the settings are by then (refresh), in
the popup or, where the caller's `off` says they no longer put it there, in
the window a tap inside opens; on to the whole Settings screen, the popup
closes first.

Consumers: actions registered in the Minimal Popup settings
(features.minimal_popup_actions, Translate and Quick Define by default;
showResponseDialog decides; this module never reads settings), the X-Ray
card's popup style and a kept answer shown again when its passage is tapped
(showForNote: the same popup, with the note's menu where a new answer has its
keep mark). Those two have no chat of their own: a chat window is built for
them and never shown (windowBehind), so their text is drawn and selected as
an answer's is.
"When it fits" mode rides opts.only_if_fits: the caller asks whether the
whole answer fits under the cap (hasOverflow: the laid-out content, so script
density and font size are handled by construction) and falls back to the full
viewer when it does not.
]]

local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local MovableContainer = require("ui/widget/container/movablecontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local MinimalPopup = InputContainer:extend{
    content = nil,          -- function(width, height, dialog): the scrolling widget that shows the answer
    text = nil,             -- plain text, shown when there is no `content` (markdown already stripped)
    font_size = nil,        -- the content's font size (the fit leaves the last line its leading)
    style = "box",          -- "box" by the selection | "panel" at the foot of the screen
    selection_data = nil,   -- {sboxes, ...} captured at highlight time (read-only!), or { place } of a picked part of a page
    window_selection = nil, -- { boxes, clear }: the answer is about text selected in a WINDOW (ChatGPTViewer.windowSelection)
    word_boxes = nil,       -- a looked-up word's rectangles on the screen (KOReader hands a lookup's over, any document)
    turn = nil,             -- { index, count, go = function(index, popup, at_end), list = function(popup) | nil }: several answers
                            --   to turn through (at_end: show it from its end), and what opens the list of them (a tap on the caption)
    caption = nil,          -- a short line for the frame's foot, small and grey (a dictionary's name); cut to its room
    buttons = nil,          -- { name = a key of WindowButtons.LISTS, defs = function(popup) -> every button there is }: a row under the text
    stay = nil,             -- { x, top, bottom, side }: where the popup this one takes the place of stood (placed())
    ui = nil,               -- ReaderUI-like (paging check only)
    para_direction_rtl = nil,  -- plain text only; nil = auto-detect per paragraph
    lang = nil,             -- BCP-ish language hint for xtext, optional (plain text only)
    on_expand = nil,        -- tap inside the popup, handed the way back (wayBack)
    on_close = nil,         -- dismissed without expanding
    on_gone = nil,          -- function(popup), on the next tick after ANY close but a reopen (a close by other code included)
    on_select = nil,        -- function(text, hold_duration, clear_highlight, boxes): a word or a passage held in the text
    keep = nil,             -- { kept, toggle = function(set, popup), menu = function(popup) }: the mark that keeps the answer (openMenu: what menu returns)
    more = nil,             -- { rows = { { text, callback } | { separator = true }, ... }, title }: a kept note's own menu (openMenu)
    cap_share = nil,        -- how tall the text may be, of the screen's height (CAP when nil)
    beside = nil,           -- true: never over the selection while there is room beside it (capBeside)
    viewer = nil,           -- the chat window the answer is drawn by (its settings: the popup's own font size)
    again = nil,            -- function(popup) -> shown, new popup: the same answer in a new popup (a setting of the popup's changed)
    off = nil,              -- function() -> boolean: the settings no longer show this in the popup (asked after a change of one)
}

-- How tall the text may be, of the screen's height, before it scrolls: a new
-- answer, read against its page, and a kept note shown again, read for itself
MinimalPopup.CAP = 0.45
MinimalPopup.NOTE_CAP = 0.8
-- What KOReader leaves beside its own dictionary window, both sides together,
-- in its screen units (DictQuickLookup: the screen's width less
-- scaleBySize(80)): the box is as wide as that window
MinimalPopup.SIDE = 80
-- The narrowest a box hugging a short answer gets, in fingers (fingerSize):
-- room for the keep mark and for a tap inside beside it (B838)
MinimalPopup.LEAST_FINGERS = 3
-- The foot line (B832, B921): the count of several answers between two
-- arrows, and a caller's caption beside it. Small text, the size of the
-- page's own status line; the arrows a size up, which puts their middle on
-- the digits' when both stand on one baseline
MinimalPopup.FOOT_FONT = { arrow = 22, text = 15 }
MinimalPopup.TURN_SIGNS = { left = "\u{2039}", right = "\u{203A}" }
-- After the caption, where a tap on it opens a list (the sign of the
-- plugin's buttons that open one)
MinimalPopup.LIST_SIGN = "\u{25BE}"
-- The least room worth a caption, in the foot line's own heights (a few
-- letters and the ellipsis): with less the line goes without it
MinimalPopup.CAPTION_LEAST = 3
-- The least text height, of the screen's, worth a box of its own beside the
-- selection (about four lines on an e-reader): with less room than that on
-- both sides the box covers the selection, as it always did
MinimalPopup.BESIDE_LEAST = 0.12
-- The popup's own font size (features.minimal_popup_font_size), in the chat
-- window's units; unset = the chat window's
MinimalPopup.FONT_MIN, MinimalPopup.FONT_MAX = 12, 32
-- The words of the popup's own menu (openMenu), not bold: two buttons to a row
-- have room for theirs at this size
MinimalPopup.MENU_FONT = 17
MinimalPopup.STYLES = { box = true, panel = true }
-- The sign in the frame's foot corner (the keep mark, or a kept note's menu
-- sign): its box and a finger's margin around it, in KOReader's screen units
-- (scaleBySize), and each sign's glyph and font size (the sizes make them one
-- height). The menu sign is KOReader's own symbol font's, as the icons on its
-- buttons are.
MinimalPopup.KEEP_SIDE = 22
MinimalPopup.KEEP_MARGIN = 14
-- The least a touch's target measures, in millimetres (what the phone
-- platforms ask of a button: 48 of their own units, about 9 mm)
MinimalPopup.FINGER_MM = 9
MinimalPopup.KEEP_FONT = { plus = 28, tick = 22, more = 20 }
MinimalPopup.SIGNS = { plus = "+", tick = "\u{2713}", more = "\u{F0C9}" }

-- A hold on the box (KOReader's screen units): how far outside the frame's
-- border a hold still takes the box (with the frame's own margin inside it,
-- the border is a handle about 5 mm wide, and the box looks the same), and
-- how near a line of text a finger still counts as on it
MinimalPopup.GRAB = 15
MinimalPopup.LINE_SLACK = 4
-- How much of the page shows through a box made see-through (KOReader's own
-- value for its windows)
MinimalPopup.SEE_THROUGH = 0.7
-- The grip's bar (KOReader's screen units), in the blank a box has over its text
MinimalPopup.GRIP = { w = 32, h = 3 }

--- Whose a hold is, pure: "box" (the popup itself: dragged it moves, lifted
--- where it began it is KOReader's own switch, see-through and back) or
--- "text" (the answer's: a word to look up, a passage to select). The box's
--- wherever the finger lands on no text: on the frame's margin, in a strip
--- just outside its border, and on the white inside the text area (after a
--- short line, between paragraphs, under the last line) where the lines'
--- boxes are known. Every selection stays as it was: a hold on a line of
--- text is the text's.
-- @param pos {x, y} a point of the screen
-- @param frame {x, y, w, h} the frame on screen
-- @param text {x, y, w, h} the text's area on screen
-- @param strip number how far outside the frame still counts
-- @param lines table|nil the lines of text in that area, { x0, y0, x1, y1 }
--   each in the area's own coordinates; nil = not known, and every point of
--   the area is the text's
-- @param slack number how near a line still counts as on it
-- @return "box" | "text" | nil (neither: beyond the strip)
function MinimalPopup.holdOwner(pos, frame, text, strip, lines, slack)
    if pos.x < frame.x - strip or pos.x >= frame.x + frame.w + strip
            or pos.y < frame.y - strip or pos.y >= frame.y + frame.h + strip then
        return nil
    end
    local x, y = pos.x - text.x, pos.y - text.y
    if x < 0 or x >= text.w or y < 0 or y >= text.h then return "box" end
    if type(lines) ~= "table" then return "text" end
    for _idx, line in ipairs(lines) do
        if type(line) == "table" and line.x0 and line.y0 and line.x1 and line.y1
                and y >= line.y0 - slack and y < line.y1 + slack
                and x >= line.x0 - slack and x < line.x1 + slack then
            return "text"
        end
    end
    return "box"
end

--- A box's grip, pure: the bar in the middle of the blank over the text, and
--- where a drag that starts is the box's. That is a finger to each side of the
--- bar's middle and a finger high, its foot a quarter of a finger into the
--- text: most of it lies on the bar and over the frame, where nothing else
--- takes a drag, and a swipe on the text stays the text's all but there.
-- @param s { border, inset = the frame's border and its padding over the text, bar_w, bar_h, finger }
-- @return table two rectangles in the frame, each { x, y, w, h }: bar, zone
function MinimalPopup.gripPlace(frame_w, s)
    local middle = math.floor(frame_w / 2)
    local half = math.min(s.finger, middle)
    return {
        bar = { x = middle - math.floor(s.bar_w / 2), y = s.border + math.floor((s.inset - s.bar_h) / 2),
            w = s.bar_w, h = s.bar_h },
        zone = { x = middle - half, y = s.border + s.inset + math.floor(s.finger / 4) - s.finger,
            w = 2 * half, h = s.finger },
    }
end

--- How far a box goes with a finger that went (dx, dy), pure: as far as the
--- finger, and no further than the screen's edges, so that it stays whole. (A
--- hold and a drag can leave a part of it outside, as KOReader's windows allow.)
-- @param box { x, y, w, h } the box on screen
-- @return number, number
function MinimalPopup.slide(box, dx, dy, screen_w, screen_h)
    local function along(at, size, by, room)
        return math.max(0, math.min(at + by, room - size)) - at
    end
    return along(box.x, box.w, dx, screen_w), along(box.y, box.h, dy, screen_h)
end

--- Where the text sits, pure. The box is as wide as KOReader's own dictionary
--- window: the screen's width less `side`, its border inside that width as
--- KOReader's is, with the chat window's text inset. The panel is the
--- screen's width.
--- @param side what is left beside the box, both sides together, in pixels
--- @param share how tall the text may be, of the screen's height (CAP when nil)
--- @return table { panel, border, text_w, cap }
function MinimalPopup.geometry(style, screen_w, screen_h, side, inset, border, share)
    local panel = style == "panel"
    return {
        panel = panel,
        border = panel and 0 or border,
        text_w = (panel and screen_w or (screen_w - side - 2 * border)) - 2 * inset,
        cap = math.floor(screen_h * (share or MinimalPopup.CAP)),
    }
end

--- How wide a short answer's text needs to be, pure (B838): its widest line
--- with the indent the line keeps on its own side (a list's on the left, a
--- right-to-left paragraph's on the right; a centred line counts as wider
--- than it is, which only leaves the box wider). nil when that would not
--- make the text at least `gain` narrower than it is now: a text whose lines
--- fill it, or come within a word of it (a paragraph that wraps), keeps it.
-- @param lines { { x0, x1 }, ... } the lines in the text area's coordinates
-- @param width the text area's width
-- @param least the narrowest the text area may be
-- @param gain the least narrowing worth a new layout (nil: any)
-- @return number|nil
function MinimalPopup.snugWidth(lines, width, least, gain)
    if type(lines) ~= "table" then return nil end
    local need = 0
    for _idx, line in ipairs(lines) do
        if type(line) == "table" and type(line.x0) == "number" and type(line.x1) == "number" then
            local indent = math.max(0, math.min(line.x0, width - line.x1))
            need = math.max(need, line.x1 - line.x0 + indent)
        end
    end
    if need <= 0 then return nil end
    -- (a pixel more than the widest line: its words fit again, whatever the
    -- rounding)
    need = math.max(least or 0, math.ceil(need) + 1)
    if need + math.max(1, gain or 0) > width then return nil end
    return need
end

--- Where a box stands across the screen, pure (B838): its middle under the
--- selection's middle, kept as far from the screen's edges as KOReader keeps
--- its dictionary window; a box wider than the room between them, in the
--- middle of the screen.
-- @param mid the selection's middle across the screen (nil: not known)
-- @param w the box's width
-- @param edge the room kept at each side of the screen
-- @return number the box's left edge
function MinimalPopup.boxLeft(mid, w, screen_w, edge)
    local centred = math.floor((screen_w - w) / 2)
    if type(mid) ~= "number" or w > screen_w - 2 * edge then return centred end
    local left = math.floor(mid - w / 2)
    return math.max(edge, math.min(left, screen_w - edge - w))
end

--- How tall the text may be for the frame to stand BESIDE the selection and
--- not over it, pure (B809): the room on the roomier side (a panel has the
--- one under the selection) less what the frame adds to its text. The cap as
--- given when that is room enough already, when the selection's place is not
--- known, and when neither side leaves `least`: a box too low to read in is
--- no gain, it covers the selection as before.
-- @param cap the text's cap by the screen's share
-- @param room { above, below }: the screen's height free on each side of the selection; nil = not known
-- @param chrome what the frame adds to its text's height (padding, border, a panel's rule)
-- @param least the least text height worth a box of its own
-- @return number the cap to lay the text out under, boolean whether the selection lowered it
function MinimalPopup.capBeside(cap, room, chrome, least, panel)
    if type(room) ~= "table" then return cap, false end
    local free = panel and (room.below or 0) or math.max(room.above or 0, room.below or 0)
    local fit = free - chrome
    if fit >= cap or fit < least then return cap, false end
    return fit, true
end

--- Which side of its selection a box stands on, pure: "above", "below", or
--- nil (over it: neither side had room; or its place is not known).
-- @param box { y, h } the box on screen
-- @param first, last the selection's first and last rectangle, top one first
function MinimalPopup.sideOf(box, first, last)
    if not (type(box) == "table" and type(first) == "table" and type(last) == "table") then return nil end
    if box.y + box.h <= first.y + first.h / 2 then return "above" end
    if box.y >= last.y + last.h / 2 then return "below" end
    return nil
end

--- How tall the text may be for a popup shown in another's place (the next
--- of several answers, B921), pure: on the side of the word the other one
--- stood on, with the edge by the word where it was, so as tall as that side
--- has room at most. A box above its word keeps its foot and grows upward;
--- any other (under the word, over it, moved by the reader) keeps its top.
--- nil where that leaves the text less than `least`: the popup is then
--- placed as a first one is, on the roomier side.
-- @param stay { x, top, bottom = the other popup's edges on screen, side = "above" | "below" | nil }
-- @param cap the text's cap by the screen's share
-- @param chrome what the frame adds to its text's height
-- @param least the least text height worth staying for
-- @return number|nil the cap to lay the text out under
function MinimalPopup.capStaying(stay, cap, chrome, least, screen_h)
    if type(stay) ~= "table" or type(stay.x) ~= "number"
            or type(stay.top) ~= "number" or type(stay.bottom) ~= "number" then
        return nil
    end
    local room = stay.side == "above" and stay.bottom or (screen_h - stay.top)
    local fit = room - chrome
    if fit < least then return nil end
    return math.min(cap, fit)
end

--- The rectangle such a popup hands KOReader as its anchor, pure: a line to
--- hang under, at the top this popup takes. Above its word the popup's foot
--- stays where the one before had it (it grows upward), anywhere else its top
--- (it grows downward), and it is wholly on the screen either way. The top is
--- worked out here and not left to KOReader's container, which takes the
--- other side of an anchor by itself where one side lacks a pixel; that
--- container puts a window's left edge on its anchor's in either direction of
--- the interface for an anchor as wide as the window.
-- @param w, h the popup's own size
-- @return table { x, y, w, h }, true (the popup hangs under it)
function MinimalPopup.stayAnchor(stay, w, h, screen_h)
    local top
    if stay.side == "above" then
        top = stay.bottom - h
    else
        top = math.min(stay.top, screen_h - h)
    end
    return { x = stay.x, y = math.max(0, top), w = w, h = 0 }, true
end

--- How wide the foot line's caption may be, pure (B921): what the line has
--- left beside the turning row, short of the corner sign. nil when that is
--- too little for a few letters: the line then goes without it. The caption
--- takes the room there is; it never asks for more.
-- @param s { content_w = the line's width, turn_w = the turning row's (0 without one), gap = between
--             the two, sign_w = how far the corner sign reaches into the line (0 without one), least }
function MinimalPopup.captionRoom(s)
    local room = s.content_w - s.turn_w - (s.turn_w > 0 and s.gap or 0) - s.sign_w
    if room < s.least then return nil end
    return room
end

--- The popup's own font size, pure (B803): the reader's number for it, else
--- nil (the chat window's own size is used).
function MinimalPopup.ownFontSize(features)
    local n = type(features) == "table" and tonumber(features.minimal_popup_font_size) or nil
    if not n then return nil end
    n = math.floor(n)
    if n < MinimalPopup.FONT_MIN or n > MinimalPopup.FONT_MAX then return nil end
    return n
end

--- The frame's padding under the text, pure. A text that fits ends above the
--- foot of its area (the fit measures ink and leaves the last line its
--- leading): the frame adds only what is missing to the inset the text has on
--- its other sides, and never less than `least`.
function MinimalPopup.footPadding(inset, blank, least)
    return math.max(least, inset - blank)
end

-- What a content widget leaves blank under its last line, in a text area
-- text_h tall: the Markdown view on one page says where its ink ends. Nothing
-- for a text that scrolls (it ends where its page does) and for the plain
-- widget (its area is its lines exactly).
local function blankUnder(widget, text_h)
    if widget.htmlbox_widget and widget.getSinglePageHeight then
        local used = widget:getSinglePageHeight()
        if used then return math.max(0, text_h - used) end
    end
    return 0
end

--- A finger's width in pixels on a screen of this density, pure: the least a
--- touch's target measures (FINGER_MM). KOReader's screen units (scaleBySize)
--- follow the screen's width in pixels, so the mark's zone was 7.8 mm on an
--- e-reader of 300 dpi and 5.6 mm on a phone as wide in pixels (B801).
function MinimalPopup.fingerSize(dpi)
    if type(dpi) ~= "number" or dpi <= 0 then return 0 end
    return math.ceil(MinimalPopup.FINGER_MM / 25.4 * dpi)
end

--- Where the keep mark sits, pure: a bare sign in the frame's foot corner, on
--- the right (the left in a mirrored layout), flush with the frame's inner
--- edge. Its upright stroke then stands in the blank beside the text and its
--- level one in the blank under the last line, so it covers no letter
--- whichever way the text runs; nothing sticks out of the frame, which is
--- placed by the selection exactly as it is without a mark.
---
--- The zone is the sign and a margin on each side, and at least `least` each
--- way: what it lacks is added on the sides that lie INSIDE the popup (over
--- the end of the answer's last lines), never beyond the corner, where a tap
--- closes the popup; it stops at the frame's own top and far edge.
-- @param s { side = the sign's box, gap = its distance from the frame's foot, border = the frame's,
--             margin = a finger's margin around the sign, least = the zone's least side (fingerSize; optional),
--             over_row = a row of buttons stands under the frame: the zone ends at its foot }
-- @return table two rectangles in the frame, each { x, y, w, h }: sign = the sign's box, zone = where a touch is the mark's
function MinimalPopup.keepPlace(frame_w, frame_h, s, mirrored)
    local x = mirrored and s.border or (frame_w - s.border - s.side)
    local y = frame_h - s.border - s.gap - s.side
    local plain = s.side + 2 * s.margin
    local size = math.max(plain, s.least or 0)
    -- the zone's corner beyond the sign stays where the margin puts it
    local foot = y + s.side + s.margin
    if s.over_row then foot = math.min(foot, frame_h) end
    local top = math.max(math.min(0, y - s.margin), foot - size)
    local left, right
    if mirrored then
        left = x - s.margin
        right = math.min(math.max(frame_w, left + plain), left + size)
    else
        right = x + s.side + s.margin
        left = math.max(math.min(0, x - s.margin), right - size)
    end
    return {
        sign = { x = x, y = y, w = s.side, h = s.side },
        zone = { x = left, y = top, w = right - left, h = foot - top },
    }
end

--- How far in from the text's inner edge the turning row starts, pure: the
--- arrows stand close by the count, and the count's middle is the line
--- between their two touch zones. It lies a finger from the frame's own edge
--- at least, so the arrow back has a finger's width of the frame to itself
--- (the frame's padding counts: a tap outside the frame closes the popup).
-- @param s { border = the frame's, inset = its side padding, zone = a finger, count_w = the count's width,
--            arrow_w = an arrow's, gap = between an arrow and the count }
function MinimalPopup.turnLead(s)
    local middle = s.border + s.inset + s.arrow_w + s.gap + math.floor(s.count_w / 2)
    return math.max(0, s.zone - middle)
end

--- Where the turning row stands and where its arrows take a touch, pure
--- (B832): the row at the frame's foot, near the text's inner edge (the left
--- one, the right in a mirrored layout, the keep mark having the other
--- corner): an arrow, the count, an arrow, a small gap between them
--- (turnLead says how far in the first one stands). An arrow's zone is a
--- finger wide from the count's middle outward, over the frame's padding on
--- one side and the start of whatever follows the row on the other, and a
--- finger tall up from the frame's inner foot (over the end of the text's
--- last lines where the row is lower than that); in a mirrored layout the row
--- runs the other way, the arrow on the left the next one.
-- @param s { border = the frame's, inset = its side padding, foot = its padding under the row,
--            row_h = the row's height, zone = a finger, count_w = the count's width,
--            arrow_w = an arrow's, gap = between an arrow and the count }
-- @return table rectangles in the frame { row, back, on }, each { x, y, w, h }
function MinimalPopup.turnPlace(frame_w, frame_h, s, mirrored)
    local row_w = 2 * s.arrow_w + 2 * s.gap + s.count_w
    -- (measured as the reading goes, from the frame's edge the row starts at)
    local start = s.border + s.inset + MinimalPopup.turnLead(s)
    local middle = start + s.arrow_w + s.gap + math.floor(s.count_w / 2)
    local y = frame_h - s.border - s.foot - s.row_h
    local bottom = frame_h - s.border
    local top = math.max(s.border, math.min(y, bottom - s.zone))
    local function zone(from, to)
        from, to = math.max(0, from), math.min(frame_w, to)
        return { x = mirrored and (frame_w - to) or from, y = top, w = to - from, h = bottom - top }
    end
    return {
        row = { x = mirrored and (frame_w - start - row_w) or start, y = y, w = row_w, h = s.row_h },
        back = zone(middle - s.zone, middle),
        on = zone(middle, middle + s.zone),
    }
end

--- Where a tap opens the list of the answers, pure: the rest of the foot
--- line, from the arrow on to the frame's far edge (the corner sign's own
--- zone lies over its end and comes first). As low as the line and the blank
--- over it, so the text above keeps its tap, and reaching as far under the
--- frame as the corner sign's zone does.
-- @param place turnPlace's
-- @param s { border = the frame's, over = the blank between the text and the line, under = how far
--            beyond the frame's foot a touch still counts }
-- @return table { x, y, w, h } in the frame
function MinimalPopup.listPlace(place, frame_w, frame_h, s, mirrored)
    local from = mirrored and 0 or (place.on.x + place.on.w)
    local to = mirrored and place.on.x or frame_w
    local top = place.row.y - s.over
    return { x = from, y = top, w = math.max(0, to - from), h = frame_h + s.under - top }
end

-- The corner's sign: a plus until the answer is kept, a tick once it is (the
-- tick of KOReader's own menus), three bars for a kept note's menu. Signs of
-- the interface font and its fallbacks: only their strokes are drawn, over
-- whatever the frame shows there
local function cornerSign(which, side)
    return CenterContainer:new{
        dimen = Geom:new{ w = side, h = side },
        TextWidget:new{
            text = MinimalPopup.SIGNS[which],
            face = Font:getFace("cfont", MinimalPopup.KEEP_FONT[which]),
            bold = which ~= "more",
        },
    }
end

-- The grip's bar: a short grey line with round ends
local function gripBar(w, h)
    return FrameContainer:new{
        radius = math.floor(h / 2),
        bordersize = 0,
        padding = 0,
        margin = 0,
        background = Blitbuffer.COLOR_DARK_GRAY,
        WidgetContainer:new{ dimen = Geom:new{ w = w, h = h } },
    }
end

-- What takes a drag that starts on the grip. It draws nothing: it stands in
-- the popup before the text, because KOReader asks a window's parts in their
-- order and the text would scroll by the drag. The box moves when the finger
-- lifts, as KOReader's own windows do; a tap and a hold there are the popup's
-- as anywhere.
local Grip = InputContainer:extend{
    popup = nil,
    drag = nil,     -- { x, y = where the finger came down, dx, dy = how far it has gone }
}

function Grip:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 }
    -- (a drag is known by where it started, wherever the finger is by now)
    local whole = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local function on(ges) return GestureRange:new{ ges = ges, range = whole } end
    self.ges_events = {
        GripPan = { on("pan") },
        GripPanRelease = { on("pan_release") },
        -- (a drag that ends within a second comes as one of these)
        GripSwipe = { on("swipe"), on("multiswipe") },
    }
end

function Grip:onGripPan(_arg, ges)
    local by = ges.relative
    if not by then return false end
    local from = { x = ges.pos.x - by.x, y = ges.pos.y - by.y, dx = by.x, dy = by.y }
    self.drag = self.popup:onGrip(from) and from or nil
    return self.drag ~= nil
end

function Grip:onGripPanRelease(_arg, ges)
    local drag = self.drag
    self.drag = nil
    if not drag then return false end
    return self.popup:moveBox(ges.pos.x - drag.x, ges.pos.y - drag.y)
end

function Grip:onGripSwipe(_arg, ges)
    local drag = self.drag
    self.drag = nil
    -- (its place is where it started)
    if not self.popup:onGrip(ges.pos) then return false end
    local to = ges.end_pos
    if to then return self.popup:moveBox(to.x - ges.pos.x, to.y - ges.pos.y) end
    -- (a KOReader that does not say where it ended: as far as it was last seen)
    return drag ~= nil and self.popup:moveBox(drag.dx, drag.dy)
end

--- The plain-text content, for a caller with no chat window of its own
function MinimalPopup.plainWidget(text, width, height, dialog, opts)
    opts = opts or {}
    return require("ui/widget/scrolltextwidget"):new{
        text = text,
        face = Font:getFace("x_smallinfofont"),  -- the face the chat viewer renders plain text with
        width = width,
        height = height,
        dialog = dialog,
        para_direction_rtl = opts.para_direction_rtl,
        auto_para_direction = opts.para_direction_rtl == nil,
        lang = opts.lang,
    }
end

-- The rectangles of what the answer is about, on the screen: text selected in
-- a window (B819: that window's own rectangles, whatever book is under it,
-- and none at all), a looked-up word's (B832: KOReader's own, on the screen
-- of any document), else the book's selection or the part of a page that was
-- picked (B1035: in a PDF too)
local function anchorBoxes(self)
    local in_window = self.window_selection and self.window_selection.boxes
    if type(in_window) == "table" and #in_window > 0 then return in_window end
    if type(self.word_boxes) == "table" and #self.word_boxes > 0 then return self.word_boxes end
    return require("koassistant.ui.selection_mark").boxes(self.ui, self.selection_data)
end

-- The selection's first and last rectangle on screen, top one first; nil
-- where the popup has no selection it can stand by (none handed over,
-- rectangles off the screen: the page turned or the screen rotated while the
-- request ran)
local function selectionEnds(self)
    local boxes = anchorBoxes(self)
    if not boxes then return nil end
    local box0, box1 = boxes[1], boxes[#boxes]
    if not (box0 and box0.y and box0.h and box1 and box1.y and box1.h) then return nil end
    if box0.y > box1.y then box0, box1 = box1, box0 end
    if box0.y < 0 or (box1.y + box1.h) > Screen:getHeight() then return nil end
    return box0, box1
end

-- The middle of the selection across the screen: halfway between the
-- leftmost and the rightmost of its rectangles (a passage over several lines
-- spans the text's column)
local function selectionMiddle(self)
    local boxes = anchorBoxes(self)
    if not boxes then return nil end
    local left, right
    for _idx, box in ipairs(boxes) do
        if type(box) == "table" and type(box.x) == "number" and type(box.w) == "number" then
            left = math.min(left or box.x, box.x)
            right = math.max(right or (box.x + box.w), box.x + box.w)
        end
    end
    return left and math.floor((left + right) / 2) or nil
end

--- The screen's height free above and below the selection, as the box would
--- stand there (the gap it keeps from the selection taken off); nil = the
--- selection's place is not known
function MinimalPopup:selectionRoom()
    local box0, box1 = selectionEnds(self)
    if not box0 then return nil end
    local pad = Size.padding.small
    return {
        above = box0.y - pad,
        below = Screen:getHeight() - (box1.y + box1.h) - pad,
    }
end

--- Where the box stands now, for a popup about to be shown in its place (the
--- next of several answers, B921): its left edge, its top and its foot on
--- screen, and the side of the selection it is on, read off the screen (a box
--- the reader moved clear of its word keeps its top). nil before its first
--- paint and for a panel, which is always at the screen's foot.
function MinimalPopup:placed()
    local d = self.movable and self.home and self.movable.dimen
    if not (d and d.x and d.y and d.w and d.h) then return nil end
    return {
        x = d.x, top = d.y, bottom = d.y + d.h,
        side = MinimalPopup.sideOf(d, selectionEnds(self)),
    }
end

function MinimalPopup:buildAnchor()
    if not MovableContainer.ensureAnchor then return nil end -- older KOReader
    if self.stay then
        -- in the place of the popup before it (init keeps `stay` only where
        -- that side has the room): a new rectangle at every call, KOReader's
        -- container writes on the one it is given
        local stay = self.stay
        return function()
            local size = self.outer:getSize()
            return MinimalPopup.stayAnchor(stay, size.w, size.h, Screen:getHeight())
        end
    end
    if not anchorBoxes(self) then return nil end
    return function()
        -- (with its stale-coordinates guard: a rotation or a page turn while
        -- the request was in flight; off-screen boxes fall back to centered)
        local box0, box1 = selectionEnds(self)
        if not box0 then return nil end
        -- Fresh table, never a live sbox: ensureAnchor writes onto the table
        -- it is given, and selection_data is shared by reference with KOReader
        -- (SKIP_DEEP_COPY). All four fields must be set: ensureAnchor only
        -- nil-defaults missing ones since KOReader v2026.07 -- older releases
        -- crash comparing nil at paint time (#102). x/w chosen so both the
        -- LTR (left = x) and mirrored-layout (left = x + w - content_w) paths
        -- put the popup's left edge at x: its middle under the selection's
        -- middle (a box as wide as it gets stands in the middle of the
        -- screen; one that hugs a short answer by the words it is about).
        -- Padding keeps the popup from abutting the selection.
        local pad = Size.padding.small
        local w = self.outer:getSize().w
        return {
            x = MinimalPopup.boxLeft(selectionMiddle(self), w, Screen:getWidth(),
                math.floor(Screen:scaleBySize(MinimalPopup.SIDE) / 2)),
            w = w,
            y = box0.y - pad,
            h = (box1.y + box1.h) - box0.y + 2 * pad,
        }, true -- prefer below
    end
end

-- What a content widget made, freed (a layout tried and not kept)
local function freeContent(widget)
    if widget.htmlbox_widget then
        widget.htmlbox_widget:free()
    elseif widget.text_widget then
        widget.text_widget:free(true)
    end
end

-- The lines of the text a content widget shows, { x0, x1 } each in its text
-- area's own coordinates: the Markdown view's line boxes on its page, the
-- plain widget's lines (each from the area's edge: it keeps no indent)
local function lineSpans(widget)
    local box = widget.htmlbox_widget
    if box then
        if not (box.document and box.page_number) then return nil end
        local ok, lines = pcall(function()
            local page = box.document:openPage(box.page_number)
            local got = page:getPageText()
            page:close()
            return got
        end)
        return ok and type(lines) == "table" and lines or nil
    end
    local list = widget.text_widget and widget.text_widget.vertical_string_list
    if type(list) ~= "table" then return nil end
    local spans = {}
    for _idx, line in ipairs(list) do
        spans[#spans + 1] = { x0 = 0, x1 = type(line) == "table" and tonumber(line.width) or 0 }
    end
    return spans
end

-- How a content widget's text is laid out: its pages, its lines and where
-- its ink ends (nil for the plain widget, whose lines are its height)
local function layoutOf(widget)
    local spans = lineSpans(widget)
    local box = widget.htmlbox_widget
    if box then
        return box.page_count or 1, spans and #spans or nil, widget:getSinglePageHeight()
    end
    return 1, spans and #spans or nil, nil
end

--- A short answer in a box as narrow as its widest line (B838). A text that
--- scrolls, or whose lines fill its area, keeps the box as it is. The text is
--- laid out again at the narrower width and kept only where its lines are
--- the same lines (as many, no taller); else the box keeps its width. A box
--- that hugs its text keeps no more blank beside it than on its other side:
--- the content widget's room for a scroll bar it does not show stands in for
--- the frame's padding there (`hug_side`, the frame's padding on that side).
-- @param build function(w, h, dialog): the content widget
-- @param text_w the text area's width now
-- @param s { least = the narrowest the frame may be, gain = the least narrowing worth a new layout,
--            inset = the frame's padding, border = its border }
function MinimalPopup:hugText(build, text_w, s)
    local w = self.scroll_w
    if not w or self:hasOverflow() then return end
    local inner_w
    if w.htmlbox_widget then
        inner_w = w.htmlbox_widget.dimen and w.htmlbox_widget.dimen.w
    elseif w.text_widget then
        inner_w = w.text_widget.width
    end
    if type(inner_w) ~= "number" then return end
    -- beside its text the content widget keeps its scroll bar's room
    local reserve = text_w - inner_w
    local side = math.max(0, s.inset - reserve)
    local least = s.least - 2 * s.border - s.inset - side - reserve
    local need = MinimalPopup.snugWidth(lineSpans(w), inner_w, least, s.gain)
    if not need then return end
    local narrow = build(need + reserve, self.text_h, self)
    local pages, lines, used = layoutOf(w)
    local pages2, lines2, used2 = layoutOf(narrow)
    if lines and pages2 == pages and lines2 == lines and (used == nil or (used2 and used2 <= used + 1)) then
        freeContent(w)
        self.scroll_w = narrow
        self.lines_of = nil
        self.hugs_text = true
        self.hug_side = side
    else
        freeContent(narrow)
    end
end

--- The caller's row of buttons (`buttons`), under a grey line across the
--- popup: laid out by the engine of the windows' rows, for which this popup is
--- the window (its row's width, its settings, the table its menus hang from).
-- @param w number the popup's width inside its border
function MinimalPopup:buttonRow(w)
    local viewer = self.viewer
    self._plugin, self.configuration = viewer and viewer._plugin, viewer and viewer.configuration
    self.width, self.button_padding = w, Size.padding.default
    self.button_table = require("ui/widget/buttontable"):new{
        width = w - 2 * self.button_padding,
        buttons = require("koassistant.ui.window_buttons").rows(self, self.buttons.name, self.buttons.defs(self)),
        show_parent = self,
    }
    return VerticalGroup:new{
        align = "left",
        LineWidget:new{
            dimen = Geom:new{ w = w, h = Size.line.medium },
            background = Blitbuffer.COLOR_GRAY,
        },
        CenterContainer:new{
            dimen = Geom:new{ w = w, h = self.button_table:getSize().h },
            self.button_table,
        },
    }
end

function MinimalPopup:init()
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local Viewer = require("koassistant.ui.chatgptviewer")
    local inset = Viewer.text_padding + Viewer.text_margin
    local g = MinimalPopup.geometry(self.style, screen_w, screen_h,
        Screen:scaleBySize(MinimalPopup.SIDE), inset, Size.border.window, self.cap_share)
    local build = self.content or function(w, h, dialog)
        return MinimalPopup.plainWidget(self.text, w, h, dialog, self)
    end
    -- The caller's buttons: the text's frame is then the upper part of the
    -- popup, and the border is around both
    local row = self.buttons and self:buttonRow(g.text_w + 2 * inset) or nil
    local border = row and 0 or g.border
    -- The corner sign's sizes: the keep mark when the answer can be kept, a
    -- kept note's menu sign
    local sign
    if self.keep or self.more then
        sign = {
            side = Screen:scaleBySize(MinimalPopup.KEEP_SIDE), gap = Screen:scaleBySize(1),
            border = border, margin = Screen:scaleBySize(MinimalPopup.KEEP_MARGIN),
            -- a finger wide on this screen, whatever its size in pixels
            least = MinimalPopup.fingerSize(Screen.getDPI and Screen:getDPI() or nil),
            over_row = row ~= nil,
        }
    end
    local finger = MinimalPopup.fingerSize(Screen.getDPI and Screen:getDPI() or nil)
    -- The foot line (B832, B921): several answers to turn through, the count
    -- between two arrows close by it (turnPlace), and the caller's caption
    -- after them: one low line of small text
    local foot
    local turning = self.turn ~= nil and (tonumber(self.turn.count) or 0) > 1
    local caption = type(self.caption) == "string" and self.caption:find("%S") ~= nil and self.caption or nil
    if turning or caption then
        local mirrored = BD.mirroredUILayout() == true
        local face = Font:getFace("cfont", MinimalPopup.FOOT_FONT.text)
        foot = {
            mirrored = mirrored, face = face, caption = caption, turn_w = 0,
            -- what stands between the text and the line at most, and under it
            gap = Size.padding.small, pad = Size.padding.small,
        }
        -- (every text of the line without the blank KOReader's text widget
        -- puts over and under its own text: the line is as tall as its
        -- small face, the frame keeps what stands around it)
        if turning then
            local count = TextWidget:new{
                text = T("%1 / %2", self.turn.index, self.turn.count),
                face = face,
                padding = 0,
            }
            foot.row_h, foot.count_w = count:getSize().h, count:getSize().w
            -- the arrows a size up, on the count's baseline, in a line no
            -- taller than the count (FOOT_FONT)
            local baseline = count.getBaseline and count:getBaseline() or nil
            local function arrow(side)
                return TextWidget:new{
                    text = MinimalPopup.TURN_SIGNS[side],
                    face = Font:getFace("cfont", MinimalPopup.FOOT_FONT.arrow),
                    bold = true,
                    padding = 0,
                    forced_height = baseline and foot.row_h or nil,
                    forced_baseline = baseline,
                }
            end
            -- (the arrow back points to where the row starts)
            local back, on = arrow(mirrored and "right" or "left"), arrow(mirrored and "left" or "right")
            -- an arrow stands in the line's height, as wide as its sign, a
            -- small gap off the count
            foot.arrow_w, foot.space = back:getSize().w, math.floor(foot.row_h / 3)
            local function column(widget)
                return CenterContainer:new{ dimen = Geom:new{ w = foot.arrow_w, h = foot.row_h }, widget }
            end
            -- where a touch is an arrow's: a finger wide from the count's
            -- middle (the half of the row where the screen's density is not
            -- known), which says how far in the row starts (turnLead)
            foot.zone = math.max(finger, foot.arrow_w + foot.space + math.ceil(foot.count_w / 2))
            foot.lead = MinimalPopup.turnLead({ border = border, inset = inset, zone = foot.zone,
                count_w = foot.count_w, arrow_w = foot.arrow_w, gap = foot.space })
            -- the row's own order; it runs the other way in a mirrored layout
            -- (required here: a popup with one answer needs none of this)
            local HorizontalSpan = require("ui/widget/horizontalspan")
            foot.turn = require("ui/widget/horizontalgroup"):new{
                HorizontalSpan:new{ width = foot.lead },
                column(back), HorizontalSpan:new{ width = foot.space },
                count,
                HorizontalSpan:new{ width = foot.space }, column(on),
            }
            foot.turn_w = foot.lead + 2 * foot.arrow_w + 2 * foot.space + foot.count_w
        else
            -- as tall as its small text (a face's line is as tall whatever it says)
            local probe = TextWidget:new{ text = caption, face = face, padding = 0 }
            foot.row_h = probe:getSize().h
            if probe.free then probe:free() end
        end
    end
    -- What the frame adds to its text's height at most: its padding (under a
    -- text that scrolls the foot is as tall as the sign; the foot line with
    -- what stands over and under it), its border, a panel's rule, the buttons
    local foot_h = math.max(inset, sign and (sign.gap + sign.side) or 0)
    if foot then foot_h = foot.gap + foot.row_h + foot.pad end
    local chrome = inset + foot_h + 2 * g.border + (g.panel and Size.line.thick or 0)
        + (row and row:getSize().h or 0)
    local least_h = math.floor(screen_h * MinimalPopup.BESIDE_LEAST)
    local cap = g.cap
    -- In the place of the popup before it (the next of several answers,
    -- B921): on that side of the word, as tall as that side has room. Where
    -- that side has too little, and for a first popup: beside the selection,
    -- not over it (B809): where the text would be taller than the room the
    -- roomier side leaves, it is laid out as tall as that room and scrolls
    -- there, so the selected text stays in view
    local staying
    if not g.panel then staying = MinimalPopup.capStaying(self.stay, g.cap, chrome, least_h, screen_h) end
    if staying then
        cap, self.stands_beside = staying, staying < g.cap
    else
        self.stay = nil
        if self.beside then
            cap, self.stands_beside = MinimalPopup.capBeside(g.cap, self:selectionRoom(), chrome, least_h, g.panel)
        end
    end
    -- As tall as the text needs, up to the cap: measured laid out, the way the
    -- fitted windows are (two layouts either way: a text that fits at its own
    -- height, a longer one at what its first page holds)
    self.cap = cap
    self.scroll_w, self.text_h = Viewer.fitContent(function(h) return build(g.text_w, h, self) end,
        Screen:scaleBySize(10), cap, cap, self.font_size, true)
    -- and as narrow as a short answer's widest line, never under a few
    -- fingers' width (B838): where that saves at least a finger's width (a
    -- paragraph that wraps keeps the box; its lines come within a word of
    -- it). The panel keeps the screen's width, and so does a popup with
    -- several answers: each is shown in the place of the one before, and a
    -- box that changed its width with every answer moved its arrows from
    -- under the finger (B921). A row of buttons needs the width
    if not g.panel and not turning and not row then
        self:hugText(build, g.text_w, { least = MinimalPopup.LEAST_FINGERS * finger, gain = finger,
            inset = inset, border = g.border })
    end
    -- A tap inside opens the full window, so the content widget's own tap (a
    -- scroll step by the half of the screen it lands in) stands down. On the
    -- instance: the switch for it is newer than some KOReader releases
    self.scroll_w.onTapScrollText = function() return false end

    local blank = blankUnder(self.scroll_w, self.text_h)
    local pad_bottom = MinimalPopup.footPadding(inset, blank, Size.padding.small)
    -- Under a text that scrolls the foot is as tall as the sign, so the
    -- scroll bar ends above it
    if sign and self:hasOverflow() then
        pad_bottom = math.max(pad_bottom, sign.gap + sign.side)
    end
    local content = self.scroll_w
    local line
    if foot then
        line = require("ui/widget/horizontalgroup"):new{}
        if foot.turn then line[#line + 1] = foot.turn end
        if foot.caption then
            -- in grey, in what the line has left short of the corner sign
            -- (the sign stands on the frame's inner edge, over the padding
            -- and the end of the line)
            -- (set off from the arrows by twice what stands between them and
            -- the count)
            local between = 2 * math.floor(foot.row_h / 3)
            local beside_sign = self.hugs_text and self.hug_side or inset
            -- (a caption that opens the list of the answers says so: a small
            -- sign after it, which is never cut)
            local lists = foot.turn and self.turn.list and TextWidget:new{
                text = MinimalPopup.LIST_SIGN,
                face = foot.face,
                padding = 0,
                fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            } or nil
            local off = lists and math.floor(foot.row_h / 6) or 0
            local content_w = self.scroll_w.getSize and self.scroll_w:getSize().w or self.scroll_w.width
            local room = MinimalPopup.captionRoom({
                content_w = content_w - (lists and lists:getSize().w + off or 0),
                turn_w = foot.turn_w, gap = between,
                sign_w = sign and math.max(0, sign.side + Size.padding.small - beside_sign) or 0,
                least = MinimalPopup.CAPTION_LEAST * foot.row_h,
            })
            if room then
                if foot.turn then
                    line[#line + 1] = require("ui/widget/horizontalspan"):new{ width = between }
                end
                line[#line + 1] = TextWidget:new{
                    text = foot.caption,
                    face = foot.face,
                    padding = 0,
                    fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                    max_width = room,
                }
                if lists then
                    line[#line + 1] = require("ui/widget/horizontalspan"):new{ width = off }
                    line[#line + 1] = lists
                    foot.lists = true
                end
            end
        end
        if #line == 0 then line = nil end
    end
    if line then
        -- the line right under the text (what the fit left blank under the
        -- last line of a text that fits is part of its distance), and the
        -- frame's foot under the line
        content = VerticalGroup:new{
            align = "left",
            self.scroll_w,
            require("ui/widget/verticalspan"):new{ width = MinimalPopup.footPadding(foot.gap, blank, 0) },
            line,
        }
        pad_bottom = foot.pad
    end
    -- (with buttons under it the frame has neither border nor ground of its
    -- own: a square white ground would cut the border's round corners)
    self.frame = FrameContainer:new{
        radius = not g.panel and not row and Size.radius.window or nil,
        bordersize = border,
        padding = inset,
        padding_right = self.hugs_text and self.hug_side or nil,
        padding_bottom = pad_bottom,
        margin = 0,
        background = not row and Blitbuffer.COLOR_WHITE or nil,
        content,
    }
    if line and foot.turn then
        local size = self.frame:getSize()
        self.turn_place = MinimalPopup.turnPlace(size.w, size.h, {
            border = border, inset = inset, foot = foot.pad, row_h = foot.row_h,
            zone = foot.zone, count_w = foot.count_w, arrow_w = foot.arrow_w, gap = foot.space,
        }, foot.mirrored)
        if foot.lists then
            self.list_place = MinimalPopup.listPlace(self.turn_place, size.w, size.h, {
                over = foot.gap,
                under = row and 0 or Screen:scaleBySize(MinimalPopup.KEEP_MARGIN) - g.border,
            }, foot.mirrored)
        end
    end
    local whole = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h }
    -- What is drawn over the frame, in the blank it keeps around its text: a
    -- box's grip and the mark in the foot corner
    local over = {}
    if not g.panel and Device:isTouchDevice() then
        self.grip_place = MinimalPopup.gripPlace(self.frame:getSize().w, {
            border = border, inset = inset,
            bar_w = Screen:scaleBySize(MinimalPopup.GRIP.w), bar_h = Screen:scaleBySize(MinimalPopup.GRIP.h),
            -- (where the screen's density is not known, the mark's own reach)
            finger = math.max(finger, Screen:scaleBySize(MinimalPopup.KEEP_SIDE + 2 * MinimalPopup.KEEP_MARGIN)),
        })
        self.grip = Grip:new{ popup = self }
        local bar = self.grip_place.bar
        over[1] = gripBar(bar.w, bar.h)
        over[1].overlap_offset = { bar.x, bar.y }
    end
    if sign then
        -- by the frame's own measure (a content widget is not always exactly
        -- as tall as the area it was asked to fill)
        local size = self.frame:getSize()
        local place = MinimalPopup.keepPlace(size.w, size.h, sign, BD.mirroredUILayout() == true)
        self.keep_place = place
        self.kept = self.keep ~= nil and self.keep.kept == true
        self.keep_mark = cornerSign(self.more and "more" or (self.kept and "tick" or "plus"), place.sign.w)
        self.keep_holder = WidgetContainer:new{
            dimen = Geom:new{ w = place.sign.w, h = place.sign.h },
            self.keep_mark,
        }
        self.keep_holder.overlap_offset = { place.sign.x, place.sign.y }
        over[#over + 1] = self.keep_holder
    end
    local framed = self.frame
    if #over > 0 then
        local size = self.frame:getSize()
        -- (asked for a touch in this order: the grip before the text)
        table.insert(over, 1, self.frame)
        if self.grip then table.insert(over, 1, self.grip) end
        over.allow_mirroring = false
        over.dimen = Geom:new{ w = size.w, h = size.h }
        framed = OverlapGroup:new(over)
    end
    -- The popup as it stands on the screen: the frame, or the frame and the
    -- buttons under it in one border
    self.outer = self.frame
    if row then
        framed = FrameContainer:new{
            radius = not g.panel and Size.radius.window or nil,
            bordersize = g.border,
            padding = 0,
            margin = 0,
            background = Blitbuffer.COLOR_WHITE,
            VerticalGroup:new{ align = "left", framed, row },
        }
        self.outer = framed
    end
    if g.panel then
        self.rule_h = Size.line.thick
        self[1] = BottomContainer:new{
            dimen = whole:copy(),
            VerticalGroup:new{
                align = "left",
                LineWidget:new{
                    dimen = Geom:new{ w = screen_w, h = self.rule_h },
                    background = Blitbuffer.COLOR_BLACK,
                },
                framed,
            },
        }
    else
        -- A hold is this popup's to hand out (onPopupHold): the text's where
        -- it lands on text, else the box's. KOReader's container is given no
        -- swipe and no drag at all: one that starts on the grip is the
        -- grip's, any other swipe the text's (it scrolls) or a turn to the
        -- next answer (onSwipe), as the text of KOReader's dictionary window
        -- moves nothing (B921: the dictionary's popup first, then every popup)
        self.movable = MovableContainer:new{
            anchor = self:buildAnchor(),
            ignore_events = { "hold", "hold_pan", "hold_release", "swipe", "touch", "pan", "pan_release" },
            framed,
        }
        self[1] = WidgetContainer:new{
            align = "center",
            dimen = whole:copy(),
            self.movable,
        }
    end
    if Device:isTouchDevice() then
        self.ges_events = {
            Tap = { GestureRange:new{ ges = "tap", range = whole } },
        }
        if g.panel or self.turn_place then
            -- as KOReader's footnote popup closes: a swipe down or back. One
            -- that starts on the text is the content's (it scrolls). Several
            -- answers: a swipe left or right turns (the content's own swipes
            -- are up and down)
            self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = whole } }
        end
        if self.on_select or self.keep or self.more or self.movable then
            -- A hold is this popup's to hand out (onPopupHold): the corner
            -- sign's when it starts on the sign, the box's where it lands on
            -- no text, else the text's (the content widget selects, the chat
            -- window's wiring; the release hands it this callback)
            self.ges_events.PopupHold = { GestureRange:new{ ges = "hold", range = whole } }
            self.ges_events.PopupHoldPan = { GestureRange:new{ ges = "hold_pan", range = whole,
                rate = Screen.low_pan_rate and 5.0 or 30.0 } }
            self.ges_events.PopupHoldRelease = {
                GestureRange:new{ ges = "hold_release", range = whole },
                args = function(text, hold_duration)
                    if self.on_select then
                        -- with where the selection stands on the screen: an
                        -- answer about it is shown beside it (B819)
                        local w = self.scroll_w
                        local inner = w and (w.htmlbox_widget or w.text_widget)
                        -- (and the widget itself: Select and Select all, B841)
                        self.on_select(text, hold_duration, function() self:clearHighlight() end,
                            Viewer.selectionBoxes(inner), inner)
                    end
                end,
            }
        end
    end
    if Device:hasKeys() then
        -- No page key closes the popup (B960). The content widget gets one
        -- first and scrolls while it can; what is left of it is the popup's,
        -- by the names KOReader's dictionary window has for them: the next of
        -- several answers, or nothing. Back closes.
        self.key_events.Dismiss = { { Device.input.group.Back } }
        self.key_events.ReadNextResult = { { Device.input.group.PgFwd } }
        self.key_events.ReadPrevResult = { { Device.input.group.PgBack } }
        local screen_kb = Device.hasScreenKB and Device:hasScreenKB()
        if screen_kb or (Device.hasKeyboard and Device:hasKeyboard()) then
            local modifier = screen_kb and "ScreenKB" or "Shift"
            self.key_events.ChangeToNextDict = { { modifier, Device.input.group.PgFwd } }
            self.key_events.ChangeToPrevDict = { { modifier, Device.input.group.PgBack } }
        end
    end
end

--- Is the answer taller than the cap (it scrolls)? Read off the laid-out
--- content: the HTML view's page count, the plain widget's lines. Language-
--- and font-agnostic by construction. Defensive nil-checks in case a future
--- KOReader renames the internals (then: never overflows, so the popup is
--- always shown, as in "Always" mode: degraded but not broken).
function MinimalPopup:hasOverflow()
    local w = self.scroll_w
    if not w then return false end
    if w.htmlbox_widget then
        return (w.htmlbox_widget.page_count or 1) > 1
    end
    local tw = w.text_widget
    if tw and tw.getAllLineCount and w.getLineHeight and self.text_h then
        return tw:getAllLineCount() * w:getLineHeight() > self.text_h
    end
    return false
end

--- Release what the layout made, for a popup that was built and is not shown
function MinimalPopup:release()
    if self.button_table then self.button_table:free() end
    local w = self.scroll_w
    if not w then return end
    if w.htmlbox_widget then
        if w.htmlbox_widget.free then w.htmlbox_widget:free() end
    elseif w.text_widget and w.text_widget.free then
        w.text_widget:free(true)
    end
end

--- Asked by KOReader's showDict of the window it built, before showing it,
--- to spare the "Looking up" notice's refresh where the window covers it:
--- the popup knows its place only at its first paint, so the notice keeps
--- its own refresh (B895: the dictionary's popup is built in that place)
function MinimalPopup:getInitialVisibleArea()
    return nil
end

--- The popup's own rectangle on screen (after a paint)
function MinimalPopup:region()
    if self.movable then return self.movable.dimen end
    local d = self.outer.dimen
    if not d then return nil end
    local above = self.rule_h or 0
    return Geom:new{ x = d.x, y = d.y - above, w = d.w, h = d.h + above }
end

-- A rectangle of the frame (keepPlace's), where it was painted
local function onScreen(frame, r)
    local d = frame.dimen
    if not (d and d.x and r) then return nil end
    return Geom:new{ x = d.x + r.x, y = d.y + r.y, w = r.w, h = r.h }
end

--- Whether a point is on the keep mark (the sign and a finger's margin around it)
function MinimalPopup:onKeepMark(pos)
    local z = pos and self.keep_place and onScreen(self.frame, self.keep_place.zone)
    if not z then return false end
    return pos.x >= z.x and pos.x <= z.x + z.w and pos.y >= z.y and pos.y <= z.y + z.h
end

--- Whether a point is where a drag that starts takes the box along (gripPlace)
function MinimalPopup:onGrip(pos)
    local z = pos and self.grip_place and onScreen(self.frame, self.grip_place.zone)
    return z ~= nil and pos.x >= z.x and pos.x < z.x + z.w and pos.y >= z.y and pos.y < z.y + z.h
end

--- Where the popup's menu opens, pure: the rectangle to hand KOReader as a
--- window's anchor (MovableContainer puts a window's near edge on its anchor's,
--- under the anchor where there is room, else over it). The menu hangs from
--- the popup's corner that holds the sign: its far edge on the popup's, under
--- the popup, or over it when no room is left under, so nothing of the answer
--- is covered. With room for it on neither side KOReader puts it at the foot
--- of the screen or at its head, where it covers less of the popup. It never
--- stands nearer to the screen's sides than a wide popup does: a one-word
--- answer's popup is narrow, and a panel reaches both edges.
-- @param popup the popup's rectangle on screen { x, y, w, h }
-- @param menu_w the menu's width
-- @param screen_w, side the screen's width, and what a wide popup leaves free on each side
-- @return table { x, y, w, h }: as wide as the menu, so the window's near
--   edge lands on x whichever way the interface runs
function MinimalPopup.menuAnchor(popup, menu_w, mirrored, screen_w, side)
    local x = mirrored and popup.x or (popup.x + popup.w - menu_w)
    if menu_w + 2 * side <= screen_w then x = math.max(side, math.min(x, screen_w - side - menu_w)) end
    return {
        x = x,
        y = popup.y,
        w = menu_w,
        h = popup.h,
    }
end

--- KOReader's anchor for a window that belongs to the mark (the popup's menu)
--- or to the foot line (the list of the answers): a function, called with that
--- window once its size is known (the chat window's picker hands it over). A
--- new rectangle at every call (MovableContainer writes on the one it is
--- given); `true` = under the anchor where there is room. A popup with no
--- mark stands its foot line in for it.
function MinimalPopup:keepAnchor()
    return function(dialog)
        local sign = onScreen(self.frame, self.keep_place and self.keep_place.sign
            or self.turn_place and self.turn_place.row)
        if not sign then return nil end
        local popup = self:region()
        local size = dialog and dialog.movable and dialog.movable.dimen
        if not (popup and popup.x and size and size.w and size.h) then return sign, true end
        return Geom:new(MinimalPopup.menuAnchor(popup, size.w, BD.mirroredUILayout() == true,
            Screen:getWidth(), math.floor(Screen:scaleBySize(MinimalPopup.SIDE) / 2))), true
    end
end

--- Show the mark as kept or not (its caller says which, after a save or a removal)
function MinimalPopup:setKept(kept)
    kept = kept == true
    if not self.keep_holder or self.kept == kept then return end
    self.kept = kept
    self:setHighlighted(kept)
    self.keep_mark = cornerSign(kept and "tick" or "plus", self.keep_place.sign.w)
    self.keep_holder[1] = self.keep_mark
    -- the popup is drawn again (the sign has no ground of its own to cover
    -- the old one), the screen refreshed where the sign is
    UIManager:setDirty(self, function()
        return "ui", onScreen(self.frame, self.keep_place.sign) or self:region()
    end)
end

--- The passage became a highlight of the book, with the answer kept on it or
--- by itself: the selection's mark comes off it, and goes back on when it is
--- no highlight any more
function MinimalPopup:setHighlighted(yes)
    if not self.marks_selection then return end
    local SelectionMark = require("koassistant.ui.selection_mark")
    if yes then SelectionMark.clear() else SelectionMark.show(self.ui, self.selection_data) end
end

--- The popup's own menu, one for every popup with a sign in its corner (B1067):
--- a hold on the keep mark, a tap on a kept note's sign. It hangs from that
--- corner, as wide as the widest box, the popup left standing, in three parts
--- with a double line between them:
--- - what is done once with what the popup shows, its caller's (`rows`): a tap
---   closes the menu, then runs;
--- - the popup's own switches: its shape and its font size, then its caller's
---   (`settings`: the dictionary's row of buttons, an action's answers saved by
---   themselves). A tap changes the setting at once, both ways in the same
---   place, and the menu stays: what the popup shows is shown again as the
---   settings are by then, under it;
--- - the doors to settings (settingsRows).
--- Two buttons to a row where the words have room. A held switch says what its
--- Settings row's help says.
--- The menu is its caller's table: `more`, or what keep.menu(popup) returns:
--- { title = what the popup shows, in a few words,
---   rows = { { text, callback, keep = the popup stays under what a kept
---     note's row opens }, { separator = true }, ... },
---   settings = function(again, redraw, close) -> rows of ButtonTable entries:
---     again() after a change of what the popup shows, redraw() after one of
---     the menu's words alone, close() for a button that leads elsewhere }
-- @return table|nil the menu, shown
function MinimalPopup:openMenu()
    local menu = self.more or self.keep and self.keep.menu and self.keep.menu(self)
    if not menu then return nil end
    local ButtonDialog = require("ui/widget/buttondialog")
    local QuickPanel = require("koassistant.ui.quick_panel")
    local popup = self
    local dialog
    local function close() UIManager:close(dialog) end
    local function again()
        close()
        local now = popup:refresh()
        if now then now:openMenu() end
    end
    local function redraw()
        close()
        popup:openMenu()
    end
    -- half a row's room, for two buttons to a row
    local width = Screen:getWidth() - Screen:scaleBySize(MinimalPopup.SIDE)
    local half = math.floor((width - 2 * Size.border.window - 2 * Size.padding.button - Size.line.medium) / 2)
    local needOf = require("koassistant.ui.window_buttons").needOf
    local function fits(text)
        local need = needOf(text, MinimalPopup.MENU_FONT)
        return need ~= nil and need <= half
    end

    local buttons = {}
    local function part(rows)
        if #rows == 0 then return end
        if #buttons > 0 then buttons[#buttons + 1] = {} end
        for _idx, row in ipairs(rows) do buttons[#buttons + 1] = row end
    end
    local entries = {}
    for _idx, row in ipairs(menu.rows or {}) do
        if row.separator then
            part(QuickPanel.twoToARow(entries, fits))
            entries = {}
        else
            entries[#entries + 1] = { text = row.text, callback = function()
                close()
                if popup.more and not row.keep then popup:onClose() end
                row.callback()
            end }
        end
    end
    part(QuickPanel.twoToARow(entries, fits))

    local plugin = self.viewer and self.viewer._plugin
    if plugin and plugin.settings and self.again then
        local switches = {}
        local shape = QuickPanel.entry(plugin, "minimal_popup_style")
        if shape then switches[#switches + 1] = QuickPanel.buttons(plugin, shape, again) end
        local font = self:fontRow(again)
        if font then switches[#switches + 1] = { font } end
        for _idx, row in ipairs(menu.settings and menu.settings(again, redraw, close) or {}) do
            switches[#switches + 1] = row
        end
        part(switches)
    end
    local doors = {}
    for _idx, door in ipairs(self:settingsRows()) do
        doors[#doors + 1] = { text = door.text, callback = function()
            close()
            door.callback()
        end }
    end
    part(QuickPanel.twoToARow(doors, fits))
    for _idx, row in ipairs(buttons) do
        for _j, button in ipairs(row) do
            button.font_size, button.font_bold = MinimalPopup.MENU_FONT, false
        end
    end

    local place = self:keepAnchor()
    dialog = ButtonDialog:new{
        title = menu.title,
        -- (small: it says what the popup shows, the rows are what is tapped)
        info_face = Font:getFace("x_smallinfofont"),
        buttons = buttons,
        width = width,
        anchor = function() return place(dialog) end,
    }
    UIManager:show(dialog)
    return dialog
end

--- Whether a point is on one of the turning row's arrows: -1 back, 1 on, nil neither
function MinimalPopup:onTurnArrow(pos)
    local place = pos and self.turn_place
    if not place then return nil end
    for step, r in pairs({ [-1] = place.back, [1] = place.on }) do
        local z = onScreen(self.frame, r)
        if z and pos.x >= z.x and pos.x < z.x + z.w and pos.y >= z.y and pos.y < z.y + z.h then return step end
    end
    return nil
end

--- Another of several answers by its number: its caller shows it in a new
--- popup here. Nothing for the one that is shown.
-- @param at_end boolean show a long one from its end
function MinimalPopup:turnTo(index, at_end)
    local t = self.turn
    if not (t and t.go and (tonumber(t.count) or 0) > 1) or index == t.index then return false end
    t.go(index, self, at_end)
    return true
end

--- The next answer, or the one before, round the ends (as KOReader's
--- dictionary window turns)
function MinimalPopup:turnBy(step, at_end)
    local t = self.turn
    if not (t and (tonumber(t.count) or 0) > 1) then return false end
    return self:turnTo((((tonumber(t.index) or 1) - 1 + step) % t.count) + 1, at_end)
end

--- A page key the text had no use for (it is at its end, or needs no
--- scrolling): the next answer, or the one before from its end, as KOReader's
--- dictionary window has it. With one answer nothing. The key is the popup's
--- either way: it neither closes it nor turns the page under it.
function MinimalPopup:onReadNextResult()
    self:turnBy(1)
    return true
end

function MinimalPopup:onReadPrevResult()
    self:turnBy(-1, true)
    return true
end

--- A page key with Shift (or the key KOReader has for it): past what is left
--- of this answer, straight to the next one or the one before, from its start
function MinimalPopup:onChangeToNextDict()
    self:turnBy(1)
    return true
end

function MinimalPopup:onChangeToPrevDict()
    self:turnBy(-1)
    return true
end

--- A long answer from its end
function MinimalPopup:toEnd()
    local w = self.scroll_w
    if w and w.scrollToRatio and self:hasOverflow() then w:scrollToRatio(1) end
end

--- Whether a point is where a tap opens the list of the answers
function MinimalPopup:onListPlace(pos)
    local z = pos and self.list_place and onScreen(self.frame, self.list_place)
    return z ~= nil and pos.x >= z.x and pos.x < z.x + z.w and pos.y >= z.y and pos.y < z.y + z.h
end

function MinimalPopup:onTap(_arg, ges)
    if self.keep and self:onKeepMark(ges.pos) then
        self.keep.toggle(function(kept) self:setKept(kept) end, self)
        return true
    end
    local step = self:onTurnArrow(ges.pos)
    if step then return self:turnBy(step) end
    if self:onListPlace(ges.pos) then
        self.turn.list(self)
        return true
    end
    if self.more and (self:onKeepMark(ges.pos)
            or (self.frame.dimen and ges.pos:intersectWith(self.frame.dimen))) then
        self:openMenu()
        return true
    end
    if self.frame.dimen and ges.pos:intersectWith(self.frame.dimen) then
        return self:expand()
    end
    -- (between two buttons: neither the text nor beside the popup)
    if self.outer.dimen and ges.pos:intersectWith(self.outer.dimen) then return true end
    return self:onDismiss()
end

--- The way a tap inside leaves the popup: it closes and its caller's window
--- opens, with the way back in its hand (wayBack)
function MinimalPopup:expand()
    local place = self:placed()
    UIManager:close(self)
    if self.on_expand then self.on_expand(self:wayBack(place)) end
    return true
end

--- The way back from the window a tap inside opened (B707): a function that
--- shows this popup's answer again, where the popup stood (not on a screen
--- turned since). nil for a popup that cannot be shown again, and for one
--- beside text selected in a window: that window may be another one by then.
-- @param place table|nil placed(), as it was before the popup closed
-- @return function(now)|nil now = what is different this time, fields of
--   showForResponse's opts: on_expand (the window's own way in: a closed
--   window cannot be shown again), viewer (the window as the reader left it),
--   kept (the answer was kept there)
function MinimalPopup:wayBack(place)
    if not self.again or self.window_selection then return nil end
    local w, h = Screen:getWidth(), Screen:getHeight()
    return function(now)
        if w == Screen:getWidth() and h == Screen:getHeight() then now.stay = place end
        return self.again(self, now)
    end
end

function MinimalPopup:onSwipe(_arg, ges)
    local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
    -- several answers: a swipe left on the popup is the next one, right the
    -- one before, as in KOReader's dictionary window (the content scrolls up
    -- and down; no swipe moves the box)
    if self.turn_place then
        local at = self.outer.dimen
        local on_popup = at ~= nil and ges.pos ~= nil and ges.pos:intersectWith(at)
        if on_popup and (direction == "west" or direction == "east") then
            return self:turnBy(direction == "west" and 1 or -1)
        end
    end
    if self.style == "panel" and (direction == "south" or direction == "east") then
        return self:onDismiss()
    end
    return false
end

-- A hold, handed out. On the keep mark it is the mark's: its choices open at
-- once, while the finger still rests there (the window they open in gets the
-- release). Anywhere else it is the text's, under the names the content
-- widget knows (it comes first, then the handlers below)
local function toText(self, name, arg, ges)
    return self:handleEvent(require("ui/event"):new(name, arg, ges))
end

-- The lines of text on the page the answer shows, as boxes in the text
-- area's own coordinates: what tells a hold on text from a hold on white.
-- Read once a page from the page engine (KOReader's own text widget reads the
-- same boxes for a selection). nil in the Plain Text view, whose widget has
-- none to give: every point of its area is then the text's.
function MinimalPopup:textLines()
    local inner = self.scroll_w and self.scroll_w.htmlbox_widget
    if not (inner and inner.document and inner.page_number) then return nil end
    self.lines_of = self.lines_of or {}
    local lines = self.lines_of[inner.page_number]
    if lines == nil then
        local ok, got = pcall(function()
            local page = inner.document:openPage(inner.page_number)
            local boxes = page:getPageText()
            page:close()
            return boxes
        end)
        lines = ok and type(got) == "table" and got or false
        self.lines_of[inner.page_number] = lines
    end
    return lines or nil
end

-- A gesture as the box is handed it: the finger's place moved by `by`. A hold
-- that began in the strip outside the border is handed over as one that
-- began on the border (KOReader's movable container takes a hold that starts
-- on it), and every later point moves the same way, so the box travels
-- exactly as far as the finger did.
local function shifted(ges, by)
    local copy = {}
    for k, v in pairs(ges) do copy[k] = v end
    copy.pos = Geom:new{ x = ges.pos.x + by.x, y = ges.pos.y + by.y, w = 0, h = 0 }
    return copy
end

-- Where the box first stood (the place its selection gave it is an offset
-- of KOReader's container, set at its first paint): what a hold lifted in
-- place goes back to
function MinimalPopup:paintTo(bb, x, y)
    InputContainer.paintTo(self, bb, x, y)
    if self.movable and not self.home then
        local at = self.movable:getMovedOffset()
        self.home = { x = at.x, y = at.y }
    end
end

-- The box about to stand elsewhere or to look otherwise: everything between
-- the old place and the new is drawn again, as KOReader's container does after
-- a move
local function redrawBox(movable)
    local before = movable.dimen and movable.dimen:copy()
    UIManager:setDirty("all", function()
        local now = movable.dimen
        return "ui", before and now and before:combine(now) or now
    end)
end

--- The box taken along by its grip, as far as the finger went (slide)
function MinimalPopup:moveBox(dx, dy)
    local movable = self.movable
    local d = movable and movable.dimen
    if not (d and d.x and d.y) then return false end
    dx, dy = MinimalPopup.slide(d, dx, dy, Screen:getWidth(), Screen:getHeight())
    if dx ~= 0 or dy ~= 0 then
        redrawBox(movable)
        local at = movable:getMovedOffset()
        movable:setMovedOffset(Geom:new{ x = at.x + dx, y = at.y + dy })
    end
    return true
end

--- A hold on the box lifted where it began: the box goes back to where it
--- first stood; there, it turns see-through, and solid again at the next
function MinimalPopup:onBoxLifted()
    local movable = self.movable
    redrawBox(movable)
    local at, home = movable:getMovedOffset(), self.home
    if home and (at.x ~= home.x or at.y ~= home.y) then
        movable:setMovedOffset(Geom:new{ x = home.x, y = home.y })
    elseif movable.alpha == nil then
        movable.alpha = MinimalPopup.SEE_THROUGH
    else
        movable.alpha = nil
    end
    return true
end

function MinimalPopup:onPopupHold(arg, ges)
    self.keep_held = (self.keep ~= nil or self.more ~= nil) and self:onKeepMark(ges.pos)
    if self.keep_held then
        self:openMenu()
        return true
    end
    self.box_held, self.turn_held = nil, nil
    local frame = self.outer.dimen
    if frame then
        local strip = Screen:scaleBySize(MinimalPopup.GRAB)
        local owner
        if self.on_select or self.keep then
            local inner = self.scroll_w.htmlbox_widget or self.scroll_w.text_widget
            local area = inner and inner.dimen and inner.dimen.x and inner.dimen or self.scroll_w.dimen
            owner = area and MinimalPopup.holdOwner(ges.pos, frame, area, strip, self:textLines(),
                Screen:scaleBySize(MinimalPopup.LINE_SLACK))
        else
            -- a popup with no chat window behind it: nothing in it takes
            -- a selection, the whole box is the box's
            owner = MinimalPopup.holdOwner(ges.pos, frame, { x = 0, y = 0, w = 0, h = 0 }, strip)
        end
        -- (the grip reaches further over the frame than the strip does)
        if not owner and self:onGrip(ges.pos) then owner = "box" end
        -- on an arrow: the first answer or the last, at once (what is left of
        -- the hold lands in the popup that takes this one's place, or here
        -- where that answer is shown already). An arrow's touch reaches up
        -- over the start of the last lines: a hold on a line of text there is
        -- the text's as anywhere
        if owner ~= "text" then self.turn_held = self:onTurnArrow(ges.pos) end
        if self.turn_held then
            self:turnTo(self.turn_held < 0 and 1 or self.turn.count)
            return true
        end
        if owner == "box" and self.movable then
            -- (a point is on a rectangle for KOReader past its left and top
            -- edges, not on them)
            self.box_held = {
                x = math.max(frame.x + 1, math.min(ges.pos.x, frame.x + frame.w - 1)) - ges.pos.x,
                y = math.max(frame.y + 1, math.min(ges.pos.y, frame.y + frame.h - 1)) - ges.pos.y,
                from = { x = ges.pos.x, y = ges.pos.y },
            }
            return self.movable:onMovableHold(arg, shifted(ges, self.box_held))
        end
    end
    return toText(self, "HoldStartText", arg, ges)
end

function MinimalPopup:onPopupHoldPan(arg, ges)
    if self.keep_held or self.turn_held then return true end
    if self.box_held then return self.movable:onMovableHoldPan(arg, shifted(ges, self.box_held)) end
    return toText(self, "HoldPanText", arg, ges)
end

function MinimalPopup:onPopupHoldRelease(arg, ges)
    if self.keep_held or self.turn_held then
        self.keep_held, self.turn_held = false, nil
        return true
    end
    if self.box_held then
        local held = self.box_held
        self.box_held = nil
        local least = self.movable.move_threshold or Screen:scaleBySize(5)
        if math.abs(ges.pos.x - held.from.x) < least and math.abs(ges.pos.y - held.from.y) < least then
            -- lifted where it began: the box's own switch, not KOReader's
            -- (whose container is told its hold is over)
            if self.movable.resetEventState then self.movable:resetEventState() end
            return self:onBoxLifted()
        end
        return self.movable:onMovableHoldRelease(arg, shifted(ges, held))
    end
    return toText(self, "HoldReleaseText", arg, ges)
end

-- A hold the text did not take and the test above could not place (a view
-- whose lines are not known): the box's own
function MinimalPopup:onHoldStartText(arg, ges)
    return self.movable and self.movable:onMovableHold(arg, ges) or false
end

function MinimalPopup:onHoldPanText(arg, ges)
    return self.movable and self.movable:onMovableHoldPan(arg, ges) or false
end

function MinimalPopup:onHoldReleaseText(arg, ges)
    return self.movable and self.movable:onMovableHoldRelease(arg, ges) or false
end

--- Take a selection's highlight off the text
function MinimalPopup:clearHighlight()
    local w = self.scroll_w
    local inner = w and (w.htmlbox_widget or w.text_widget)
    if inner and inner.clearHighlight and inner:clearHighlight() and inner.redrawHighlight then
        inner:redrawHighlight()
    end
end

--- Closed without its caller's window: by one of its rows that leads
--- somewhere else, or by the reader (onDismiss)
function MinimalPopup:onClose()
    UIManager:close(self)
    if self.on_close then self.on_close() end
    return true
end

--- Closed by the reader with nothing after it (a tap outside, Back, the
--- panel's swipe): what it was about stays marked on the page a moment longer
--- (SelectionMark.linger)
function MinimalPopup:onDismiss()
    self.dismissed = true
    return self:onClose()
end

function MinimalPopup:onShow()
    UIManager:setDirty(self, function()
        return "ui", self:region()
    end)
    return true
end

function MinimalPopup:onCloseWidget()
    -- the selection's mark goes with the popup (not when the same answer is
    -- about to be shown again, at another font size): the page's, a moment
    -- after it where the reader closed it, or the one in the window the text
    -- was selected in
    if self.marks_selection and not self.reopening then
        local SelectionMark = require("koassistant.ui.selection_mark")
        if self.dismissed then SelectionMark.linger() else SelectionMark.clear() end
    end
    if self.window_selection and not self.reopening and self.window_selection.clear then
        self.window_selection.clear()
    end
    -- (a menu of its buttons acts on this popup: it goes with it)
    if self._more_menu then require("koassistant.ui.window_buttons").closeMore(self) end
    -- (after what closed it has run: a tap's on_expand or on_close comes
    -- after this close; a close by other code has none)
    if self.on_gone and not self.reopening then
        local gone, popup = self.on_gone, self
        UIManager:nextTick(function() gone(popup) end)
    end
    UIManager:setDirty(nil, function()
        return "partial", self:region()
    end)
end

--- The same answer in a new popup (the font size changed), or another one
--- (`again`: the next of several answers): this one closes without ending
--- anything (no on_close: the window behind it stays built, the selection
--- stays marked) and its layout is let go.
-- @param again function(popup)|nil what shows the new one (the popup's own `again` when nil)
-- @return boolean shown, and the new popup
function MinimalPopup:reopen(again)
    again = again or self.again
    if not again then return false end
    self.reopening = true
    UIManager:close(self)
    self:release()
    return again(self)
end

--- What the popup shows, shown again as the settings are by now: in the shape
--- and at the size they say, or, where they no longer put it in the popup
--- (`off`), in the window a tap inside opens
-- @return table|nil the new popup
function MinimalPopup:refresh()
    if self.off and self.off() then
        self:expand()
        return nil
    end
    -- (the next popup takes this one's shape)
    local style = MinimalPopup.liveFeatures(self.viewer).minimal_popup_style
    self.style = MinimalPopup.STYLES[style] and style or "box"
    local shown, popup = self:reopen()
    return shown and popup or nil
end

--- The buttons' list, their row's switch or Button Icons changed (the windows'
--- button engine asks each of its windows so): the same answer again, with the
--- buttons as they are by then. The icons are every window's: one of ours
--- under the popup (the word was looked up in it) is built again too.
function MinimalPopup:_rebuildWithThoseBelow()
    local icons = require("koassistant.ui.window_buttons").icons(MinimalPopup.liveFeatures(self.viewer))
    local below = {}
    if self._row_buttons and self._row_buttons.icons ~= icons then
        below = require("koassistant.ui.chatgptviewer")._windowsBelow(self)
    end
    self:reopen()
    for _idx, w in ipairs(below) do
        if type(w) == "table" and w._recreate_func and w._handleScreenChange then w:_handleScreenChange(true) end
    end
    return true
end

--- The row of the popup's menu that sets its own font size (B803). nil for a
--- popup with no chat window behind it.
-- @param after function() runs once another size is set
-- @return table|nil { text, callback }
function MinimalPopup:fontRow(after)
    local viewer = self.viewer
    if not (viewer and viewer.persistFeatureSetting and self.again) then return nil end
    local own = MinimalPopup.ownFontSize(MinimalPopup.liveFeatures(viewer))
    local popup = self
    return {
        text = (own and T(_("Popup font size: %1"), own) or _("Popup font size: as the chat window")) .. " ▾",
        callback = function() popup:askFontSize(after) end,
    }
end

--- The reader's settings as they are now, for a window built a while ago
function MinimalPopup.liveFeatures(viewer)
    local plugin = viewer and viewer._plugin
    local features = plugin and plugin.settings and plugin.settings:readSetting("features")
    return features or (viewer and viewer.configuration and viewer.configuration.features) or {}
end

--- The font size's spinner, over the popup and its menu; a change shows the
--- answer again at the new size (`after`; the popup alone without it)
function MinimalPopup:askFontSize(after)
    local viewer = self.viewer
    if not viewer then return end
    local SpinWidget = require("ui/widget/spinwidget")
    local window = tonumber(viewer.markdown_font_size) or 20
    local own = MinimalPopup.ownFontSize(MinimalPopup.liveFeatures(viewer))
    local popup = self
    local function set(value)
        viewer:persistFeatureSetting("minimal_popup_font_size", value)
        if after then after() else popup:refresh() end
    end
    UIManager:show(SpinWidget:new{
        title_text = _("Popup Font Size"),
        info_text = _("The text size in the Minimal Popup alone. The chat window keeps its own."),
        value = own or window,
        value_min = MinimalPopup.FONT_MIN,
        value_max = MinimalPopup.FONT_MAX,
        value_step = 1,
        default_value = window,
        ok_text = _("Set"),
        extra_text = _("As the chat window"),
        extra_callback = function() set(nil) end,
        callback = function(spin) set(spin.value) end,
    })
end

--- The row that opens a feature's settings from the menus that hang from the
--- popup's corner: a setting's door, so its place is under their double line,
--- after the font size. nil for a popup that cannot be shown again or whose
--- window knows no plugin.
-- @param text string|nil the row's words (the Minimal Popup's own when nil)
-- @param screen_id string|nil the Settings screen whose panel opens ("minimal_popup_settings" when nil)
-- @return table|nil { text, callback }
function MinimalPopup:settingsRow(text, screen_id)
    local plugin = self.viewer and self.viewer._plugin
    if not (plugin and plugin.showFeaturePanel and self.again) then return nil end
    local popup = self
    return {
        text = text or _("Minimal Popup Settings…"),
        callback = function() popup:openSettings(screen_id) end,
    }
end

--- The doors to settings, last in every menu that hangs from the popup's
--- corner (B983): first the settings of what the popup shows (a dictionary's
--- entry or an answer of the dictionary family, a translation; none for any
--- other answer), then the popup's own. What it shows is said by the window
--- behind it (ChatGPTViewer:noteKind, from the view the action uses), or by an
--- opener whose window does not know (`kind`: a kept note's).
-- @return table rows { { text, callback } }, empty where settingsRow gives none
function MinimalPopup:settingsRows()
    local kind = self.kind
    if not kind and self.viewer and self.viewer.noteKind then kind = self.viewer:noteKind() end
    local rows = {}
    if kind == "dictionary" then
        rows[#rows + 1] = self:settingsRow(_("Dictionary Settings…"), "dictionary_settings")
    elseif kind == "translate" then
        rows[#rows + 1] = self:settingsRow(_("Translate Settings…"), "translate_settings")
    end
    rows[#rows + 1] = self:settingsRow()
    return rows
end

--- A feature's settings from the popup's own menu: the panel a hold on that
--- feature's Quick Settings tile shows, over the popup. Closed, what the
--- popup shows is shown again as the settings are by then (its size, its
--- shape), or, where they no longer put it in the popup (`off`), in the
--- window a tap inside opens. On to the whole Settings screen, the popup
--- closes first.
-- @param screen_id string|nil ("minimal_popup_settings" when nil)
-- @return boolean the panel is shown
function MinimalPopup:openSettings(screen_id)
    local plugin = self.viewer and self.viewer._plugin
    if not (plugin and plugin.showFeaturePanel) then return false end
    local popup = self
    return plugin:showFeaturePanel(screen_id or "minimal_popup_settings", {
        on_close = function() popup:refresh() end,
        on_settings = function() popup:onClose() end,
    }) ~= nil
end

--- Convenience for the response flow: pull the latest assistant message out of
-- a MessageHistory and show it.
-- @param opts { history, viewer, style, selection_data, place (in its stead:
--               where the part of a page stands that was picked as a picture,
--               PageCapture.take's), ui, only_if_fits,
--               on_expand, on_close, on_gone, kept, auto, window_selection (the
--               answer is about text selected in a window: the popup stands
--               beside it there and takes its mark off when it goes, B819);
--               without a viewer also
--               rtl_language, features, is_dictionary; text = the answer
--               itself, for a caller that has no history (showForNote), whose
--               are also more = a kept note's menu { rows, title }, kind =
--               what the answer is (settingsRows; the window's to say when
--               nil) and cap_share = how tall the text may be; html = the text as
--               paragraphs of the caller's own making, for that window's
--               Markdown view (ChatGPTViewer:answerWidget; the X-Ray card),
--               dress = function(box): adds what is the caller's own to the
--               HTML widget that shows it, each time one is laid out (the
--               names on the card as links) }
--        viewer: the chat window a tap opens (built, not shown). The popup
--        shows the answer the way that window would (answerWidget): its view
--        mode, font, size, alignment and direction; a word or a passage held
--        in it goes to that window's own handler (handleTextSelection).
--        A viewer whose answer can be kept as a note (canKeepNote) gives the
--        popup its keep mark: a tap is that window's Save to Note or takes
--        the answer back out, a hold its choices. kept: what an automatic
--        save returned (the answer arrives kept). auto: the caller's switch
--        for saving this action's answers automatically, a row under the
--        hold's choices: { text = function() label, flip = function() -> on }.
--        off: function() -> boolean, asked when the popup's settings panel
--        closes (openSettings): true = the settings no longer put this in the
--        popup, and it goes to the window a tap inside opens.
--        style: "box" (default) or "panel".
--        only_if_fits: "When it fits" mode: build the popup, and if the whole
--        answer does not fit under the cap, discard it and return false so
--        the caller opens the full viewer instead.
--        Without a viewer (a caller that has none) the answer is shown as
--        plain text through the viewer's text-mode steps: rtl_language = the
--        language the response renders in (nil = auto-detect direction per
--        paragraph), features = the request's (strip_markdown_in_text_mode),
--        is_dictionary = dict-family launch (gates the IPA bidi reorder).
--        A definition of KOReader's dictionary (B832, dict_popup.lua): keep =
--        the caller's own mark (in place of the viewer's Save to Note; its
--        menu is handed the popup too), turn = several answers to turn
--        through (go shows one by its number, from its end where at_end is
--        true: toEnd; list opens the list of them, from the caption), caption
--        = a short grey line beside their count (the
--        dictionary's name), buttons = a row of buttons under the text (the
--        popup's field; a chat window behind the popup goes with it), stay =
--        where the popup this one takes the place
--        of stood (its placed(): the next of several answers), word_boxes =
--        the looked-up word's rectangles on the screen, marked = KOReader
--        marks the selection itself while it holds it (the popup's own mark
--        only once it does not), content =
--        function(w, h, dialog, font_size) the caller's own drawing of the
--        answer (B895: the entry as KOReader's window draws it; the viewer
--        still takes held words and the mark's rows), unshown = the popup is
--        built and returned, not shown (KOReader's showDict shows the window
--        it built, and this popup is built in its place).
-- @return boolean shown (false = nothing to show / does not fit; caller
--         should fall back to the full viewer), and the popup
function MinimalPopup.showForResponse(opts)
    opts = opts or {}
    local msgs = opts.history and opts.history.getMessages and opts.history:getMessages()
    local text = opts.text
    if msgs and not text then
        for i = #msgs, 1, -1 do
            local m = msgs[i]
            if m.role == "assistant" and m.content and m.content ~= "" then
                text = m.content
                break
            end
        end
    end
    if not text or not text:find("%S") then return false end
    local about = opts.selection_data or opts.place and { place = opts.place } or nil
    local spec = {
        style = MinimalPopup.STYLES[opts.style] and opts.style or "box",
        selection_data = about,
        window_selection = opts.window_selection,
        word_boxes = opts.word_boxes,
        turn = opts.turn,
        caption = opts.caption,
        buttons = opts.buttons,
        stay = opts.stay,
        ui = opts.ui,
        on_expand = opts.on_expand,
        on_close = opts.on_close,
        on_gone = opts.on_gone,
        more = opts.more,
        kind = opts.kind,
        off = opts.off,
        cap_share = opts.cap_share,
        -- A popup that scrolls stands beside its selection (B809). Under
        -- When it fits the whole answer is shown or the full window opens,
        -- so the box is what it was: as tall as the answer, up to the cap
        beside = not opts.only_if_fits,
    }
    local viewer = opts.viewer
    if viewer and viewer.answerWidget then
        -- the popup's own font size where the reader set one (B803), else the
        -- chat window's, whose lines the popup's then are
        local size = MinimalPopup.ownFontSize(MinimalPopup.liveFeatures(viewer))
        spec.viewer = viewer
        spec.content = function(w, h, dialog)
            local widget = viewer:answerWidget(text, w, h, dialog,
                (size or opts.html) and { font_size = size, html = opts.html } or nil)
            if opts.dress and widget.htmlbox_widget then opts.dress(widget.htmlbox_widget) end
            return widget
        end
        spec.font_size = size or viewer.markdown_font_size
        -- (a caller's own drawing at that size: an entry of KOReader's
        -- dictionary as its window draws it, B895)
        if opts.content then
            local draw, font_size = opts.content, spec.font_size
            spec.content = function(w, h, dialog) return draw(w, h, dialog, font_size) end
        end
        -- the same answer once more, for a change of that size and for the
        -- way back from its window (`now`: wayBack): kept or not as it is by
        -- then, never handed to the full window for its length
        spec.again = function(popup, now)
            local again = {}
            for k, v in pairs(opts) do again[k] = v end
            if popup and popup.keep and popup.keep.current then again.kept = popup.keep.current() end
            again.only_if_fits, again.unshown = false, nil
            again.beside = popup and popup.beside
            -- (in the shape of the one it follows: its settings panel may have changed it)
            if popup and popup.style then again.style = popup.style end
            for k, v in pairs(now or {}) do again[k] = v end
            return MinimalPopup.showForResponse(again)
        end
        -- (a caller that shows its own answer again: the dictionary's popup
        -- turns and changes its font size from the lookup's state, B832)
        if opts.again then spec.again = opts.again end
        if viewer.handleTextSelection then
            -- what that window does with a held word or passage, here
            spec.on_select = function(selected, hold_duration, clear_highlight, boxes, widget)
                viewer:handleTextSelection(selected, hold_duration, nil, nil, nil,
                    { clear_highlight = clear_highlight, boxes = boxes, widget = widget })
            end
        end
        if opts.keep then
            -- a caller's own mark (a definition of KOReader's dictionary, B832)
            spec.keep = opts.keep
        elseif viewer.canKeepNote and viewer:canKeepNote() then
            -- that window's Save to Note, on the popup's mark. `kept` = the
            -- save this answer is kept by, while it is
            local kept = opts.kept
            local function save(set, pick, popup)
                viewer:saveToNote(pick, {
                    popup = true,
                    before_edit = popup and function() popup:onClose() end,
                    anchor = popup and popup:keepAnchor(),
                    on_saved = function(saved)
                        kept = saved
                        set(true)
                    end,
                })
            end
            spec.keep = {
                kept = kept ~= nil,
                current = function() return kept end,
                toggle = function(set, popup)
                    if not kept then return save(set, false, popup) end
                    if viewer:dropNote(kept) then kept = nil end
                    set(kept ~= nil)
                end,
                menu = function(popup)
                    local function set(now) popup:setKept(now) end
                    -- what the note holds this time: the list a hold on that
                    -- window's Save to Note opens; KOReader's note editor first
                    local rows = {
                        { text = _("Save to Note…"), callback = function() save(set, true, popup) end },
                        { text = _("Edit before saving…"), callback = function() save(set, "edit", popup) end },
                    }
                    -- KOReader's own dictionary for the word this answer is
                    -- about (the popup stays under KOReader's window), and the
                    -- word into its Vocabulary builder, for a dictionary
                    -- answer about a word (B827)
                    rows[#rows + 1] = viewer.nativeDictionaryRow and viewer.nativeDictionaryRow(
                        viewer:aboutWord(),
                        viewer.configuration and viewer.configuration.features, opts.ui, opts.selection_data)
                    rows[#rows + 1] = viewer.vocabularyRow and viewer:vocabularyRow()
                    -- a machine translation again by the AI model (the popup
                    -- closes, the new answer takes its place)
                    rows[#rows + 1] = viewer.translateAgainRow
                        and viewer:translateAgainRow(function() popup:onClose() end)
                    return {
                        title = opts.history and opts.history.prompt_action,
                        rows = rows,
                        -- this action's answers saved by themselves from now
                        -- on, this one too
                        settings = opts.auto and function(_again, redraw)
                            return { { { text = opts.auto.text(), callback = function()
                                if opts.auto.flip() and not kept then save(set, false, popup) end
                                redraw()
                            end } } }
                        end or nil,
                    }
                end,
            }
        end
    else
        local para_direction_rtl = nil
        if opts.rtl_language then
            local ok, Languages = pcall(require, "koassistant.core.languages")
            if ok and Languages and Languages.isRTL and Languages.isRTL(opts.rtl_language) then
                para_direction_rtl = true
            end
        end
        -- The chat viewer's text-mode steps, in its order: the direction (the
        -- language's, else the answer's dominant one), stripMarkdown
        -- (strip_markdown_in_text_mode, default on), the IPA reorder under a
        -- right-to-left base for the dictionary family
        local f = opts.features
        local ok_v, Viewer = pcall(require, "koassistant.ui.chatgptviewer")
        if ok_v and Viewer then
            if para_direction_rtl == nil and not opts.rtl_language
                    and Viewer.hasDominantRTL and Viewer.hasDominantRTL(text) then
                para_direction_rtl = true
            end
            local strip = not f or f.strip_markdown_in_text_mode ~= false
            if strip and Viewer.stripMarkdown then
                text = Viewer.stripMarkdown(text, para_direction_rtl)
            end
            if opts.is_dictionary and para_direction_rtl and Viewer.fixIPABidi then
                text = Viewer.fixIPABidi(text)
            end
        end
        -- Trailing whitespace becomes a visible blank bottom line (and counts
        -- against the fit test): trim it whatever path produced the text
        spec.text = (text:gsub("%s+$", ""))
        spec.para_direction_rtl = para_direction_rtl
    end
    if opts.beside ~= nil then spec.beside = opts.beside end
    local popup = MinimalPopup:new(spec)
    if opts.only_if_fits and popup:hasOverflow() then
        popup:release()  -- constructed but never shown
        return false
    end
    -- The selection the answer is about stays marked on the page while the
    -- popup shows it (B810), unless the answer arrives kept (its passage is
    -- a highlight then). A kept note's popup hands no selection, only its
    -- highlight's rectangles: nothing to mark. A part of a page that was
    -- picked has a line around it instead
    -- An answer about text selected in a window has that window's own mark
    -- (popup.window_selection, taken off at the close): the page is not its
    local SelectionMark = require("koassistant.ui.selection_mark")
    if opts.marked and SelectionMark.plan(opts.ui and opts.ui.paging ~= nil, about) then
        -- KOReader marks it now (its own selection, which its dictionary
        -- window keeps too): the popup's own mark only once it does not
        popup.marks_selection = true
    elseif not opts.window_selection
            and SelectionMark.plan(opts.ui and opts.ui.paging ~= nil, about) then
        popup.marks_selection = true
        if popup.keep and popup.keep.kept then
            SelectionMark.clear()
        elseif not SelectionMark.shown() then
            SelectionMark.show(opts.ui, about)
        end
    end
    -- (built for a caller that shows it itself: KOReader's showDict shows the
    -- window it built, and the dictionary's popup is built in its place, B895)
    if not opts.unshown then UIManager:show(popup) end
    return true, popup
end

--- The chat window behind a popup that shows something other than a new
--- answer (a kept note, an X-Ray entry's card): built for this and never
--- shown. It draws the text the way the reader's windows do (the Markdown
--- view or Plain Text, the font, the size, each block's direction) and takes
--- a word or a passage held in it, on a copy of the settings: it reads its
--- view from them, and the marks of the last request have no business there.
-- @param spec { text, features = the reader's settings, document_path = the book the window is about,
--               plugin, ui, fields = more of the window's own fields }
-- @return table the window
-- @return function lets go of what the window's own layout made (the popup's
--   content is a widget of its own); safe to call any number of times
function MinimalPopup.windowBehind(spec)
    local f = {}
    for k, v in pairs(spec.features or {}) do f[k] = v end
    f.compact_view, f.dictionary_view, f.translate_view, f.minimal_buttons = nil, nil, nil, nil
    f.page_printed_lines, f.is_full_page_translate = nil, nil
    local o = {
        title = "",
        text = spec.text,
        configuration = { features = f, document_path = spec.document_path },
        _plugin = spec.plugin,
        _ui = spec.ui,
    }
    for k, v in pairs(spec.fields or {}) do o[k] = v end
    local viewer = require("koassistant.ui.chatgptviewer"):new(o)
    local released = false
    return viewer, function()
        if released then return end
        released = true
        if viewer.free then pcall(viewer.free, viewer) end
    end
end

--- The one kind of window a note's pieces belong to, pure: the kind they all
--- share, else "chat" (a translation and an explanation kept on one passage)
function MinimalPopup.noteKind(parts)
    local kind = parts[1] and parts[1].kind or "chat"
    for _idx, part in ipairs(parts) do
        if part.kind ~= kind then return "chat" end
    end
    return kind
end

--- A kept answer shown again: the note of a highlighted passage the plugin
--- saved an answer in (HighlightNote.popupParts decides; its caller is the
--- tap on the passage). The popup a new answer comes in, drawn by a chat
--- window of the note's kind (a translate window keeps a translation's lines
--- apart, a dictionary window follows Text Mode for Dictionary and the
--- dictionary language), built for this and never shown, so a word or a
--- passage held in the text is that window's too. The note is shown as it
--- is now, what the reader has written in it since included, as tall as it
--- is up to NOTE_CAP of the screen, and it scrolls beyond that (never handed
--- to another window for its length: When it fits is about new answers).
--- No keep mark: the answer is kept. In its corner the note's menu (`rows`):
--- what can be done with the note, behind a tap on the sign or anywhere
--- inside; without rows a tap inside is on_expand, as for a new answer.
-- @param opts { parts = the note's saved answers on record (HighlightNote.piecesOf: each with its kind,
--               and with from and text where it still stands as saved); note = the note's text as it is now
--               (without it the pieces' texts are shown one under the other); features = the reader's settings;
--               plugin, ui = the reader; boxes = the highlight's rectangles as KOReader has them (on the
--               screen, or in a PDF on its page: `page`);
--               rows = the menu's rows { { text, callback } | { separator = true } }, info = its title
--               (where the answers came from); on_expand }
-- @return boolean shown (false = there is nothing to show: KOReader's window is the caller's to open)
function MinimalPopup.showForNote(opts)
    local parts = opts.parts
    if type(parts) ~= "table" or #parts == 0 then return false end
    local features = opts.features or {}
    local kind = MinimalPopup.noteKind(parts)
    local Viewer = require("koassistant.ui.chatgptviewer")
    -- The note's text as that window draws it. In a note of several kinds a
    -- translation is a guest in a Markdown view, which reads one line break
    -- as a space: its lines are told apart first, as its own window does
    local markdown = features.render_markdown ~= false
    local function drawn(part)
        if kind == "chat" and part.kind == "translate" and markdown and Viewer._lineParagraphs then
            return Viewer._lineParagraphs(part.text)
        end
        return part.text
    end
    local text
    if type(opts.note) == "string" then
        -- The note as it is NOW: each answer that still stands as it was
        -- saved, drawn by its kind, and around them whatever the reader has
        -- written since (or in place of an answer), as they wrote it
        local out, at = {}, 1
        for _idx, part in ipairs(parts) do
            if part.text and type(part.from) == "number" and part.from >= at then
                out[#out + 1] = opts.note:sub(at, part.from - 1)
                out[#out + 1] = drawn(part)
                at = part.from + #part.text
            end
        end
        out[#out + 1] = opts.note:sub(at)
        text = table.concat(out)
    else
        -- a caller with the pieces alone: one under the other
        local pieces = {}
        for i, part in ipairs(parts) do pieces[i] = part.text and drawn(part) or "" end
        text = table.concat(pieces, "\n\n")
    end
    -- That window is never shown: what its own layout made is let go once
    -- the popup is done with it
    local viewer, release = MinimalPopup.windowBehind({
        text = text,
        features = features,
        document_path = opts.ui and opts.ui.document and opts.ui.document.file,
        plugin = opts.plugin,
        ui = opts.ui,
        fields = {
            compact_view = kind == "dictionary" or nil,
            translate_view = kind == "translate" or nil,
        },
    })
    local shown = MinimalPopup.showForResponse({
        text = text,
        viewer = viewer,
        style = features.minimal_popup_style,
        selection_data = opts.boxes and { sboxes = opts.boxes, page = opts.page } or nil,
        ui = opts.ui,
        cap_share = MinimalPopup.NOTE_CAP,
        more = type(opts.rows) == "table" and #opts.rows > 0 and { rows = opts.rows, title = opts.info } or nil,
        kind = kind,
        on_expand = function()
            release()
            if opts.on_expand then opts.on_expand() end
        end,
        on_close = release,
    })
    if not shown then release() end
    return shown
end

return MinimalPopup
