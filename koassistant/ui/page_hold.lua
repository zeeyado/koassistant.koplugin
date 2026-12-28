--[[--
A long press in the book that picks from the picture of the page, as Select from Page Image
does on a screen of its own (B1039): for a scan, whose pages hold no text, and for a
PDF whose text comes out wrong. The reader turns it on for a book, a group, a folder or
for all books (Read Pages as Images; BookSettings.resolvePageHold).

The finger does what it does on a page with text. The word under it is marked, with
the finger kept down everything up to another word, and when it lifts the menu opens
(picture_menu.lua), with KOReader's own highlight menu one row further. Where there is
no word it takes what a tap on that screen takes (a drawing, a table), or it draws a
frame. The bypasses take their touch here too, so a held word can go straight to
Quick Define, and a very long press opens the menu whatever they say.

KOReader's highlight module has no part in such a touch: its `hold_pos` and
`selected_text` stay empty, so the next tap is a tap. What is marked on the page is
our own mark (selection_mark.lua). The three functions KOReader calls for a finger
that rests, moves and lifts are wrapped once for each book, and the setting is read at
every touch.

The same choice says what Translate Page takes of a page: its text, or its image
(`pageImage`, B1152).

A passage that goes on on the next page (B1151) begins as KOReader's do: Select in the
menu on what was picked, then a long press on its last word (`begin`). KOReader marks the
beginning and shows its sign in the corner. That one long press is ours whatever the
reader's choice says, and the menu then comes for all of it.

@module koassistant.ui.page_hold
]]

local Frame = require("koassistant.ui.page_frame")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local PageHold = {}

--- What the reader picks from, at every one of these places.
PageHold.CHOICES = {
    { value = "off", label = _("Off") },
    { value = "no_text", label = _("Pages without text") },
    { value = "always", label = _("Every page") },
}

--- Whether a long press on a page is ours, pure.
--- @param state table { mode = the value of one of CHOICES, by_book = it was said of
---   the book, its group or its folder, not of all books, disabled = KOReader's
---   Long-press on text is on "Do nothing", select_mode = KOReader waits for the end of a
---   highlight, reflow = it shows the page's text laid out anew, panel_zoom = its Panel
---   zoom is on, has_text = function: it finds text there }
function PageHold.takes(state)
    if state.mode == "off" or state.disabled or state.select_mode or state.reflow then return false end
    -- (Panel zoom is on as shipped for comics: a choice for all books leaves them as they are)
    if state.panel_zoom and not state.by_book then return false end
    return state.mode == "always" or not state.has_text()
end

-- The page touched last, with what was read from it (page_capture.lua's view): the next
-- touch on it waits for nothing
local seen
-- The finger that is on it now, a Touch
local touch
-- KOReader is given a touch again (`passOn`)
local passing = false
-- What was picked where Select was tapped, until the long press that ends it: { item =
-- KOReader's highlight of it, page = the document's number of its page, number = the one
-- the reader knows it by, span = its first and its last word (page_capture.lua) }
local begun

local function bookOf(ui)
    return require("koassistant.storage.doc_settings").resolve(ui.document.file, ui)
end

--- What the reader has it on for the open book: the value of one of CHOICES.
--- @return string mode
--- @return string layer  who says so ("global" = the choice for all books)
function PageHold.mode(plugin)
    return require("koassistant.books.book_settings").resolvePageHold(
        bookOf(plugin.ui), plugin.settings:readSetting("features"))
end

-- What decides about a long press on a page of the open book, as `takes` reads it
local function stateOf(plugin, page)
    local ui = plugin.ui
    local hl, doc = ui.highlight, ui.document
    local mode, layer = PageHold.mode(plugin)
    return {
        mode = mode, by_book = layer ~= "global", disabled = hl.view.highlight.disabled,
        select_mode = hl.select_mode, reflow = doc.configurable.text_wrap == 1, panel_zoom = hl.panel_zoom_enabled,
        has_text = function() return require("koassistant.request.fixed_page").hasText(doc, page) end,
    }
end

--- The page in view that is taken as an image by what works on a whole page (Translate
--- Page), where the reader's choice says so.
--- @return number|nil page  nil: its text is taken
function PageHold.pageImage(plugin)
    local ui = plugin.ui
    local mode = ui and ui.paging and PageHold.mode(plugin) or "off"
    local page = mode ~= "off" and require("koassistant.ui.page_capture").pages(ui)[1]
    if page and (mode == "always" or not require("koassistant.request.fixed_page").hasText(ui.document, page)) then
        return page
    end
    return nil
end

--- Whether nobody has decided yet for the open book, a PDF or a DjVu: it is off for all
--- books, with no word about this one, its group or its folder.
function PageHold.undecided(plugin)
    if not (plugin.ui and plugin.ui.paging) then return false end
    local mode, layer = PageHold.mode(plugin)
    return mode == "off" and layer == "global"
end

--- Whether a selection without words (main.lua: _saidNoText) was made where this would
--- have taken the touch, and nobody has said yet whether it should (`undecided`): the page
--- has no text.
--- @param selected table|nil  KOReader's selected_text
function PageHold.isFor(plugin, selected)
    local place = type(selected) == "table" and selected.pos0
    if not (type(place) == "table" and place.page and PageHold.undecided(plugin)) then return false end
    local state = stateOf(plugin, place.page)
    state.mode, state.by_book = "no_text", true
    return PageHold.takes(state)
end

--- It is turned on for the open book, on its pages without text.
function PageHold.turnOn(plugin)
    local book = bookOf(plugin.ui)
    book:saveSetting(require("koassistant.books.book_settings").KEY_PAGE_HOLD, "no_text")
    book:flush()
end

--- Select was tapped on what was picked: the next long press on a word ends it.
--- @param began table  { passage = PageCapture.take's, with its text, span, page, number }
---   (`begun`)
function PageHold.begin(plugin, began)
    local ui = plugin.ui
    began.item = require("koassistant.chat.highlight_note").begin(ui, began.passage)
    if not began.item then return end
    began.passage, begun = nil, began
    if not require("device"):isTouchDevice() then
        -- (KOReader's cross, moved with keys; its place has changed between releases)
        local keys = ui.keyselection
        if keys and keys.startHighlightIndicator then
            keys:startHighlightIndicator()
        elseif ui.highlight.onStartHighlightIndicator then
            ui.highlight:onStartHighlightIndicator()
        end
    end
    require("ui/uimanager"):show(require("ui/widget/notification"):new{
        text = _("Now long-press the last word, here or on the next page"), timeout = 4,
    })
end

-- What waits for its end, or nil (the reader has ended it, or closed its book)
local function waiting(ui)
    if begun and not require("koassistant.chat.highlight_note").isOpen(ui, begun.item) then begun = nil end
    return begun
end

--------------------------------------------------------------------------------
-- A touch, from the finger's coming to rest to the end of the menu
--------------------------------------------------------------------------------

-- { plugin, hl, view, from, to = where the finger came down and where it is, on the
-- screen, x, y = where it came down on the page (0 to 1), word = the word there, last =
-- the word it has come to since, framed = it draws a frame, found = what the place it
-- came down on means (false: nothing), began = what it ends (`begun`), what = what is
-- marked }. For the menu it stands where the picking screen stands (picture_menu.lua:
-- choose, boxes, rows, dismissed, close).
local Touch = {}
Touch.__index = Touch

-- What is picked, marked: words in KOReader's own grey, anything else with a line around it
function Touch:mark(what)
    local marked = what and self.view:marked(what)
    self.what, self.marked = what, marked
    local ui = self.plugin.ui
    local SelectionMark = require("koassistant.ui.selection_mark")
    if marked then SelectionMark.show(ui, marked) else SelectionMark.clear() end
    -- (a reader without a touch screen: KOReader's cross would put back the page as it was)
    local keys = ui.keyselection
    if keys and keys.clearOverlay and keys:isActive() then keys:clearOverlay() end
end

-- What the place means that the finger came down on
function Touch:meant()
    if self.found == nil then self.found = self.view:held(self.x, self.y) or false end
    return self.found or nil
end

-- KOReader's very long press, by its own clock and with its own sign: where a switch
-- would take the touch it opens the menu, as on a page with text
function Touch:arm()
    local hl = self.hl
    hl:_resetHoldTimer(true)
    -- (for a reader who selects with keys it is a key, and there is no clock)
    if not hl.long_hold_reached_action or hl.long_hold_disabled then return end
    local on = require("koassistant.core.long_press").switches(self.plugin.settings:readSetting("features"))
    if not (on.dictionary_bypass or on.highlight_bypass) then return end
    require("ui/uimanager"):scheduleIn(G_reader_settings:readSetting("highlight_long_hold_threshold_s")
        or require("device/gesturedetector").LONG_HOLD_INTERVAL_S, hl.long_hold_reached_action)
end

-- The finger moves: from a word to another one, or it draws a frame
function Touch:move(pos)
    local view = self.view
    local at = self.hl.view:screenToPageTransform(pos)
    -- (another page on the screen, where KOReader scrolls: it stays on its own)
    if not (at and at.page == view.page) then return end
    self.to = pos:copy()
    local x, y = at.x / view.w, at.y / view.h
    if self.word or self.began then
        local before = self.last or self.word
        -- (beside a line's end it is still about that line)
        local last = view:wordAt(x, y, 6) or before
        if last == before then return end
        self.last = last
        self:mark(self.began and self:upTo(last) or view:between(self.word, last))
    else
        local least = require("device").screen:scaleBySize(10)
        if not self.framed and math.abs(pos.x - self.from.x) < least and math.abs(pos.y - self.from.y) < least then return end
        self.framed = true
        self:mark({ frame = Frame.between(self.x, self.y, x, y) })
    end
    self:arm()
end

-- What was begun with Select, as far as a word: what of it is on this page, or the word
-- alone where that is too far away
function Touch:upTo(word)
    return (require("koassistant.ui.page_capture").reach(self.view, self.began, word)) or self.view:between(word, word)
end

-- The finger is up on the word it goes on to: all of it is taken, and what KOReader kept
-- for its beginning goes
function Touch:finish(long)
    local word, began = self.last or self.word, self.began
    local what, whole
    if word then what, whole = require("koassistant.ui.page_capture").reach(self.view, began, word) end
    if not what then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = word and T(_("Your selection began on page %1. It can end there, or on the page before or after."), began.number)
                or _("There is no word there. Long-press the last word of your selection."),
            timeout = 5,
        })
        return self:close()
    end
    if require("koassistant.ui.picture_menu").refused(self.plugin) then return self:close() end
    if whole then self.view, what = whole() end
    require("koassistant.chat.highlight_note").finish(self.plugin.ui, began.item)
    begun = nil
    self:choose(what, not long)
end

-- The finger is up: what is marked is taken
function Touch:lift()
    local long = self.hl.long_hold_reached
    self.hl:_resetHoldTimer(true)
    if self.began then return self:finish(long) end
    local what = self.what
    if self.framed then
        local view = self.view
        what = view:fitted(what.frame)
        if not what.words then
            local least = require("device").screen:scaleBySize(20) / self.zoom
            what.frame = Frame.atLeast(what.frame, least / view.w, least / view.h)
        end
    elseif not self.last or self.last == self.word then
        what = self:meant()
    end
    if not what then
        -- (the picking screen's words for it)
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = require("koassistant.ui.page_picker").helpText("nothing"), timeout = 3,
        })
        return self:close()
    end
    if require("koassistant.ui.picture_menu").refused(self.plugin) then return self:close() end
    self:choose(what, not long)
end

-- The action that a bypass runs at once in place of the menu, or nil
function Touch:switched(record)
    local LongPress = require("koassistant.core.long_press")
    local ActionService = require("koassistant.prompts.action_service")
    local features = self.plugin.settings:readSetting("features") or {}
    local on = LongPress.switches(features)
    local take = LongPress.onPicture(LongPress.read(G_reader_settings), {
        held_word = record.unit == "word" and not self.last,
        as_word = (record.words or math.huge) <= on.short_words,
    }, on)
    if not take then return nil end
    local id = take == "dictionary" and (features.dictionary_bypass_action or "quick_define")
        or features.highlight_bypass_action or "translate"
    local action = self.plugin.action_service:getAction("highlight", id)
    if not action then return nil end
    return (action.bypass_too or ActionService.takesPicture(action, record)) and action or nil
end

--- What is picked is marked, and its picture handed to the menu, or, where `at_once`
--- allows it, to the action of a bypass.
function Touch:choose(what, at_once)
    self:mark(what)
    local PictureMenu = require("koassistant.ui.picture_menu")
    local pick = require("koassistant.ui.page_picker").picture(self.view, what)
    if not pick then return self:close() end
    local action = at_once and self:switched(pick.record)
    if not action then return PictureMenu.show(self.plugin, pick, self) end
    self:close()
    pick.bb:free()
    pick.bb = nil
    if action.local_handler == "selection_chat" then return PictureMenu.chat(self.plugin, pick) end
    PictureMenu.run(self.plugin, action, pick)
end

--- Where it stands on the screen.
function Touch:boxes()
    return require("koassistant.ui.selection_mark").boxes(self.plugin.ui, self.marked)
end

--- The menu is gone, with a row's tap or without one: so is the mark.
function Touch:close()
    require("koassistant.ui.selection_mark").clear()
end
Touch.dismissed = Touch.close

-- The same touch once more, for KOReader: the words it finds there, and its own menu
-- (a very long press, which no switch takes)
function Touch:passOn()
    local hl = self.hl
    passing = true
    -- (a panel it shows in place of words is not what was asked for)
    local zoom = hl.panel_zoom_enabled
    hl.panel_zoom_enabled = false
    local found = hl:onHold(nil, { ges = "hold", pos = self.from:copy() })
    hl.panel_zoom_enabled = zoom
    if found and (self.last or self.framed) then hl:onHoldPan(nil, { ges = "hold_pan", pos = self.to:copy() }) end
    if hl.selected_text then
        hl.long_hold_reached = true
        hl:onHoldRelease()
        hl.long_hold_reached = false
    else
        hl:clear()
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = _("KOReader finds no words there."), timeout = 3,
        })
    end
    passing = false
end

--- The menu's rows that are about this page of the book: the picking screen, for
--- another frame, and KOReader's own menu, for a highlight. (No screen shows two pages,
--- and KOReader would find the words of the last long press alone.)
function Touch:rows(menu)
    if self.what.parts then return {} end
    local row = { { text = require("koassistant.ui.page_picker").NAME, callback = function()
        menu.close()
        require("koassistant.ui.picture_menu").pick(self.plugin, self.view.page, self.what)
    end } }
    if not self.began then
        row[2] = { text = _("Open KOReader's menu"), callback = function()
            menu.close()
            self:passOn()
        end }
    end
    return { row }
end

-- What was read of a page goes, and the touch on it
local function letGo()
    if touch then touch.hl:_resetHoldTimer(true) end
    if seen then seen:free() end
    touch, seen = nil, nil
end

-- A finger has come to rest on the page.
-- @return boolean  the touch is ours
local function rest(plugin, hl, pos)
    touch = nil
    local at = hl.view:screenToPageTransform(pos)
    if not (at and at.page) then return false end
    local state, began = stateOf(plugin, at.page), waiting(plugin.ui)
    -- (the end of what Select began is ours wherever the page is shown as the file has it)
    if not (began and not state.reflow or PageHold.takes(state)) then return false end
    if not PageHold.seen(at.page) then
        letGo()
        seen = require("koassistant.ui.page_capture").open(plugin.ui, at.page)
    end
    if not (seen and seen.finds) then return false end
    -- (its own page: the words it began with are among these)
    if began and began.page == at.page then seen.words = began.span.page end
    local x, y = at.x / seen.w, at.y / seen.h
    if x < 0 or y < 0 or x > 1 or y > 1 then return false end
    -- (an earlier selection of KOReader's goes, as at its own long press)
    hl:clear()
    hl.selected_text = nil
    local word = seen:wordAt(x, y)
    touch = setmetatable({ plugin = plugin, hl = hl, view = seen, from = pos:copy(), to = pos:copy(),
        x = x, y = y, zoom = at.zoom, word = word, began = began }, Touch)
    -- (a word of a sentence shows at once: what else it can mean is looked for when
    -- the finger lifts)
    if began then
        if word then touch:mark(touch:upTo(word)) end
    elseif word and require("koassistant.ui.page_words").running(word) then
        touch:mark(seen:between(word, word))
    else
        touch:mark(touch:meant())
    end
    touch:arm()
    return true
end

--- The long presses on this book's pages, taken where the reader wants it. Once for each
--- book; a book whose text flows has KOReader's own.
function PageHold.install(plugin)
    local ui = plugin.ui
    local hl = ui and ui.paging and ui.highlight
    if not hl or hl._koassistant_page_hold then return end
    hl._koassistant_page_hold = true
    local function wrap(name, ours)
        local kept = rawget(hl, name) or true
        hl[name] = function(hl_self, ...)
            if not passing and ours(...) then return true end
            return plugin.nativeMethod(hl_self, name, kept)(hl_self, ...)
        end
    end
    wrap("onHold", function(_arg, ges) return rest(plugin, hl, ges.pos) end)
    wrap("onHoldPan", function(_arg, ges)
        if touch then touch:move(ges.pos) end
        return touch ~= nil
    end)
    wrap("onHoldRelease", function()
        local lifted = touch
        touch = nil
        if lifted then lifted:lift() end
        return lifted ~= nil
    end)
end

--- What was read from a page that was touched, while it is kept, or nil.
function PageHold.seen(page)
    return seen and seen.page == page and seen:isThere() and seen or nil
end

--- Nothing of a book's pages is kept any longer (it is closed).
function PageHold.forget()
    letGo()
    begun = nil
end

--- Another page is shown.
function PageHold.onPage(pageno)
    if seen and seen.page ~= pageno then letGo() end
end

return PageHold
