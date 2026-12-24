--[[--
KOReader's dictionaries in the Minimal Popup (B832): a lookup KOReader has
finished is shown in the popup beside the word, in place of KOReader's own
dictionary window, where the reader turned that on (Dictionary Settings,
Show KOReader's Dictionary in the Minimal Popup; `dictionary_in_popup`).

No AI and no network: the definitions are the ones KOReader's window would
show. The popup is built where KOReader builds that window (B895: `around`
and `install`): KOReader's showDict builds it at its end, once every patch
another plugin put on showDict has done its part (a Quran plugin picks the
entry of the place the word was held at), and KOReader shows the popup in
that window's place. Each entry is drawn as that window draws it
(`entryHtml`: an HTML dictionary's own HTML on KOReader's stylesheet for
dictionaries and the dictionary's own, a plain one's text line by line), the
headword above it in bold by the reader's choice (Headword in the Popup), by
a dictionary window built for this and never shown, which takes a word held
in the text and the mark's rows. Several dictionaries' answers: the popup's
foot turns from one to the next (the arrows and a count; a swipe left or
right and the page keys, as in KOReader's window; a held arrow goes to the
first or the last), each entry in the place of the one before
(the same side of the word, the same width), with the dictionary's name in
small grey beside the count by the reader's choice (Dictionary Name in the
Popup, B921). A tap on that name opens the list of the entries (showList).
No swipe and no drag moves this popup, as the text of KOReader's window
moves nothing (a hold and a drag does).

The word stays selected as KOReader's own window keeps it while it is open:
the selection is KOReader's. A tap inside closes the popup and opens
KOReader's window for the same lookup, so its Highlight and +Note work as if
it had opened at once; a tap outside closes the popup and clears the
selection as that window's close does (the word stays marked for the moment
that window leaves it so), and the lookup's close callback runs.
The keep mark keeps the shown definition as the word's note, the record
KOReader's window's +Note makes (AskGPT:keepDictionaryDefinition); the word
is a highlight from then on, and a tap on the tick takes it out again. A hold
on the mark: KOReader's dictionary, another word to look up, the Vocabulary
builder, the Bypass Action on the word, the popup's font size.

A row of buttons under the entry for a reader who turned it on (Buttons in
the Popup, `dict_popup_row`, off as shipped; B1009): the reader's picks in
their order, as in the plugin's other windows (window_buttons.lua, the list
"dictionary"), rowButtons their code. As shipped what leads on from an entry
and has no sign of its own on the popup: Wikipedia (over the popup, as over
KOReader's window), Search in the book, Translate, the AI button (the Bypass
Action; a hold lists the reader's other actions for a word) and More….

A word held in the popup's text is looked up again (the dictionary window's
own handling) and its definition stands beside it, over the first; what is
kept there goes on the first word's passage, as a lookup made inside
KOReader's window keeps on the passage that window was opened for (B800).
A tapped link to another entry ("bword://word", or the word alone) is looked
up by KOReader's own function for its window's links, in that dictionary,
and shown the same way, beside the link (B921); a link of any other kind is
a link as in any answer. Another word is typed in KOReader's own box, with
this one in it to change (askAnotherWord), and shown the same way, beside the
word this popup stands at.

Which lookups it takes is `takes` (pure); the rest is the reader's own
dictionary window, as before.
]]

local DictButtons = require("koassistant.ui.dict_buttons")
local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local DictPopup = {
    --- The popups showing a lookup now, the first one first: a lookup made
    --- inside one keeps its definition on the first one's passage
    open = {},
}

-- How long a word's place on the screen, handed over with a lookup made in a
-- window, waits for that lookup's results (KOReader looks a word up off the
-- main loop; a slow device takes seconds)
DictPopup.SPOT_SECONDS = 30

--- Whether a lookup's rectangles say where the word stands on the screen. Pure.
function DictPopup.hasPlace(boxes)
    if type(boxes) ~= "table" then return false end
    for _idx, box in ipairs(boxes) do
        if type(box) == "table" and type(box.x) == "number" and type(box.y) == "number"
                and type(box.w) == "number" and type(box.h) == "number" then
            return true
        end
    end
    return false
end

--- Whether the popup shows a finished lookup, pure: the reader's switch is
--- on, and the lookup is of a word held in some text, with a place on the
--- screen, and answered. KOReader's own window keeps the rest: a lookup made
--- inside it (a word held in a definition, a link, a typed word), Wikipedia,
--- a word inside a link of the book (that window offers to follow it), a
--- lookup with no place (the dictionary search of the menu), the word the
--- Vocabulary builder is reviewing (its Forgot and Got it buttons are on that
--- window), and no result or an interrupted lookup (that window offers the
--- next step: a fuzzy search, Wikipedia, another word).
-- @param l { on = the reader's switch, is_wiki, link = the link the held word is part of
--            (KOReader's), boxes = the word's rectangles on the screen, results = KOReader's,
--            open_windows = how many of KOReader's dictionary windows are open,
--            review = the word is the one under review }
-- @return boolean
function DictPopup.takes(l)
    if type(l) ~= "table" or l.on ~= true then return false end
    if l.is_wiki or l.link ~= nil or l.review then return false end
    if (tonumber(l.open_windows) or 0) > 0 then return false end
    if not DictPopup.hasPlace(l.boxes) then return false end
    local results = l.results
    if type(results) ~= "table" or type(results[1]) ~= "table" then return false end
    if results.lookup_cancelled or results[1].no_result then return false end
    return true
end

--- Where a word looked up from a window stands on the screen, handed over
--- with the lookup (`_koassistant_lookup_spot`, ChatGPTViewer.lookupFromWindow:
--- KOReader is handed the word alone), where it is THIS lookup's: of this
--- word, a moment ago. Pure.
-- @param spot { boxes, word = the text as selected, at = os.time() }
-- @param word the word KOReader looked up (it cleaned the selected text first)
-- @param now number|nil the time (nil = not judged)
-- @param clean function(text)|nil the word as KOReader's lookup cleans it
-- @return table|nil the rectangles
function DictPopup.spotFor(spot, word, now, clean)
    if type(spot) ~= "table" or not DictPopup.hasPlace(spot.boxes) then return nil end
    if type(spot.at) == "number" and type(now) == "number" and now - spot.at > DictPopup.SPOT_SECONDS then
        return nil
    end
    local said = spot.word
    if type(said) ~= "string" then return nil end
    if clean then said = clean(said) or said end
    if said ~= word then return nil end
    return spot.boxes
end

--- The reader's choice of the headword above an entry (Headword in the
--- Popup, `dict_popup_headword`), pure: "always" as shipped (KOReader's
--- window always shows it), "differs", "never".
function DictPopup.headwordMode(features)
    local mode = type(features) == "table" and features.dict_popup_headword or nil
    return DictButtons.HEADWORD_MODES[mode] and mode or "always"
end

--- The reader's choice of the dictionary's name at the popup's foot
--- (Dictionary Name in the Popup, `dict_popup_name`), pure: "several" as
--- shipped (a lookup with more than one entry to tell apart), "always",
--- "never".
DictPopup.NAME_MODES = { several = true, always = true, never = true }
function DictPopup.nameMode(features)
    local mode = type(features) == "table" and features.dict_popup_name or nil
    return DictPopup.NAME_MODES[mode] and mode or "several"
end

--- The line at the popup's foot, pure: the name of the dictionary the shown
--- entry is from, by the reader's choice (nameMode); nil = no line.
-- @param count how many entries the lookup has
function DictPopup.footName(mode, name, count)
    if type(name) ~= "string" or not name:find("%S") then return nil end
    if mode == "never" then return nil end
    if mode ~= "always" and (tonumber(count) or 0) < 2 then return nil end
    return name
end

--- The word a link of a dictionary's entry leads to, pure, as KOReader's
--- window reads one: "bword://word", or the word alone. nil for an address
--- of any other kind (a web page) and for none.
function DictPopup.linkedWord(uri)
    if type(uri) ~= "string" then return nil end
    local word
    if uri:sub(1, 8) == "bword://" then
        word = uri:sub(9)
    elseif uri:find("://", 1, true) then
        return nil
    else
        word = uri
    end
    if word == "" then return nil end
    return word
end

--- A link's rectangle on the screen, pure: KOReader's HTML widget gives a
--- link's place in the entry's own page, in fractions of a pixel; the popup
--- that shows the linked entry stands beside it on the screen.
-- @param link { uri, x0, y0, x1, y1 }
-- @param at { x, y } where the HTML widget stands on the screen (nil = at the origin)
-- @return table|nil the link, placed
function DictPopup.linkOnScreen(link, at)
    if type(link) ~= "table" then return nil end
    for _idx, key in ipairs({ "x0", "y0", "x1", "y1" }) do
        if type(link[key]) ~= "number" then return nil end
    end
    local dx = type(at) == "table" and tonumber(at.x) or 0
    local dy = type(at) == "table" and tonumber(at.y) or 0
    return {
        uri = link.uri,
        x0 = math.floor(link.x0 + dx), y0 = math.floor(link.y0 + dy),
        x1 = math.ceil(link.x1 + dx), y1 = math.ceil(link.y1 + dy),
    }
end

-- Text as HTML text
local function escaped(text)
    return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- A plain dictionary's entry as KOReader's window lays it out: every line
-- kept as it is (its spaces too), each in the direction its first letter
-- gives (that window's text widget finds each paragraph's direction so)
local function plainHtml(text, text_align)
    local Bidi = require("koassistant.ui.bidi")
    local out = {}
    text = text:gsub("\r\n", "\n"):gsub("^%s*\n", ""):gsub("%s+$", "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        local first
        for token in line:gmatch("%S+") do
            first = Bidi.tokenDirection(token)
            if first then break end
        end
        out[#out + 1] = '<div class="koa-line"' .. (first == "rtl" and Bidi.rtlAttributes(text_align) or "") .. ">"
            .. (line:find("%S") and escaped(line) or "&#160;") .. "</div>"
    end
    return table.concat(out)
end

--- The stylesheet's part of the popup's own: the headword's line, a plain
--- entry's lines. After KOReader's and the dictionary's own.
DictPopup.OWN_CSS = [[

.koa-headword {
    font-weight: bold;
    font-size: 1.1em;
    margin: 0 0 0.3em 0;
}

.koa-line {
    white-space: pre-wrap;
    margin: 0;
}
]]

--- What the popup shows of one result, pure (B895): the entry as KOReader's
--- window shows it. An HTML dictionary's own HTML (its comments out: marks
--- for a program, never drawn); a plain dictionary's text with every line
--- kept (plainHtml). Above it, in bold, the headword, which KOReader's window
--- shows in its word bar, by the reader's choice (headwordMode), never where
--- the entry starts with it. nil for a result with nothing to show.
--- An entry mostly in a right-to-left script is laid out from the right, its
--- headword with it (B1017). Not an HTML one with a list: MuPDF draws no
--- numbers in a right-to-left list.
-- @param results KOReader's results
-- @param index which one
-- @param word the looked-up word as it stands in the text
-- @param mode "always" | "differs" | "never"
-- @param how { to_plain = KOReader's HTML to text; fold, clean = DictButtons.sameWord's;
--              text_align = the reader's Alignment setting }
-- @return string|nil the HTML, string|nil the entry as text (as a note keeps it), table|nil { dictionary, headword }
function DictPopup.entryHtml(results, index, word, mode, how)
    how = how or {}
    local text, from = DictButtons.shownDefinition({ results = results, dict_index = index }, how.to_plain)
    if not text then return nil end
    local result = results[index]
    local from_right = require("koassistant.ui.bidi").blockAttributes(text, how)
    local body
    if result.is_html then
        body = result.definition:gsub("<!%-%-.-%-%->", "")
        if body:find("<li", 1, true) then from_right = "" end
        if from_right ~= "" then body = "<div" .. from_right .. ">" .. body .. "</div>" end
    else
        body = plainHtml(result.definition, how.text_align)
    end
    local line = DictButtons.headwordLine(from.headword, word, text, mode, how)
    if line then body = '<div class="koa-headword"' .. from_right .. ">" .. escaped(line) .. "</div>" .. body end
    return body, text, from
end

-- KOReader's stylesheet for a dictionary's entries (its own function: its
-- margins) with the dictionary's own after it, then the popup's (OWN_CSS).
-- Between the first two the reader's Alignment setting, as for an answer in
-- this popup: KOReader's sheet justifies unless the switch for its own window
-- is off (B1017), and a dictionary that aligns its entries itself still does.
local function entryCss(result, text_align)
    local after = require("koassistant.ui.bidi").pageRule(text_align) .. "\n"
        .. (type(result.css) == "string" and result.css or "")
    local css
    local ok, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
    if ok and type(DictQuickLookup) == "table" and type(DictQuickLookup.getHtmlDictionaryCss) == "function" then
        local got_ok, got = pcall(DictQuickLookup.getHtmlDictionaryCss, { css = after })
        if got_ok and type(got) == "string" then css = got end
    end
    return (css or after) .. DictPopup.OWN_CSS
end
DictPopup._entryCss = entryCss  -- test seam

--- The next result's number, pure: one step on or back, round the ends as
--- KOReader's window turns.
function DictPopup.turned(index, count, step)
    if type(count) ~= "number" or count < 1 then return 1 end
    return ((((tonumber(index) or 1) - 1 + step) % count) + 1)
end

--- Whether the reader has the row of buttons under an entry (Buttons in the
--- Popup, `dict_popup_row`), pure: off as shipped.
function DictPopup.hasRow(features)
    return type(features) == "table" and features.dict_popup_row == true
end

-- KOReader's selection of the word, captured (the fields a note's highlight
-- is made of), while it holds one
local function captured(highlight)
    local st = type(highlight) == "table" and highlight.selected_text or nil
    if type(st) ~= "table" or st.pos0 == nil or st.pos1 == nil then return nil end
    return {
        text = st.text, pos0 = st.pos0, pos1 = st.pos1, sboxes = st.sboxes, pboxes = st.pboxes,
        ext = st.ext, drawer = st.drawer, color = st.color,
    }
end

-- What the lookup was handed along, back on the dictionary module: KOReader's
-- window takes it from there when its buttons are built
local function handBack(dict, flags, keep_selection)
    dict._koassistant_non_reader_lookup = flags.non_reader
    dict._koassistant_lookup_book = flags.lookup_book
    dict._koassistant_keep_selection = keep_selection
    if type(flags.lookup_window) == "table" then
        local copy = {}
        for k, v in pairs(flags.lookup_window) do copy[k] = v end
        copy.at = os.time()
        dict._koassistant_lookup_window = copy
    end
end

-- The Bypass Action, for the row that asks the AI about the word
local function bypassAction(plugin, features)
    local id = features.dictionary_bypass_action or "quick_define"
    local service = plugin and plugin.action_service
    local action = service and service.getAction and service:getAction("highlight", id) or nil
    if not action then
        local Actions = require("koassistant.prompts.actions")
        action = Actions.special and Actions.special[id] or nil
    end
    return action
end

-- This lookup is over: out of the list of open popups
local function forget(state)
    for i = #DictPopup.open, 1, -1 do
        if DictPopup.open[i] == state then table.remove(DictPopup.open, i) end
    end
end

-- KOReader's selection of the word comes off, as its window's close takes it
-- off (at once: KOReader reads a tap while it holds a hold's place as that
-- hold's end; the mark KOReader's window leaves for a moment is the plugin's
-- own, `finish`)
local function clearSelection(state)
    local highlight = state.highlight
    state.highlight = nil
    if highlight and highlight.clear then pcall(highlight.clear, highlight) end
end

-- The popup's chat window (never shown) is let go
local function release(state)
    local viewer = state.viewer
    state.viewer = nil
    if viewer and viewer.free then pcall(viewer.free, viewer) end
end

--- Take a lookup KOReader has finished, where the popup shows it: called
--- where KOReader builds its window for the lookup (`install`), with what
--- that window would be given.
-- @param plugin the plugin instance whose dictionary module this is
-- @param dict KOReader's dictionary module (ReaderDictionary)
-- @param window function(dict, word, results, boxes, link, close_callback): KOReader's own window for
--   the lookup, built and shown (a tap inside; the plugin's buttons on it)
-- @param opts { unshown = the popup is built and returned, not shown: KOReader shows it }
-- @return boolean taken (false: the caller opens KOReader's window), and the popup
function DictPopup.take(plugin, dict, window, word, results, boxes, link, close_callback, opts)
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    if features.dictionary_in_popup ~= true or type(dict) ~= "table" then return false end
    local clean = type(dict.cleanSelection) == "function"
        and function(text) return dict:cleanSelection(text) end or nil
    local place = DictPopup.hasPlace(boxes) and boxes
        or DictPopup.spotFor(dict._koassistant_lookup_spot, word, os.time(), clean)
    local ui = plugin.ui
    local vocab = ui and ui.vocabbuilder  -- the plugin, by its folder name
    local ok_list, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
    local windows = ok_list and type(DictQuickLookup) == "table" and DictQuickLookup.window_list or {}
    if not DictPopup.takes({
        on = true, is_wiki = dict.is_wiki, link = link, boxes = place, results = results,
        open_windows = #windows,
        review = vocab and vocab.widget and vocab.widget.current_lookup_word == word,
    }) then
        return false
    end
    -- What the lookup was handed along (a window's book and description, a
    -- passage to keep on): the popup's now, given back to KOReader's window
    -- if a tap inside opens it
    local flags = {
        non_reader = dict._koassistant_non_reader_lookup,
        lookup_book = dict._koassistant_lookup_book,
        keep_selection = dict._koassistant_keep_selection,
        lookup_window = DictButtons.lookupWindowFor(dict._koassistant_lookup_window, word, os.time()),
    }
    dict._koassistant_non_reader_lookup = nil
    dict._koassistant_lookup_book = nil
    dict._koassistant_keep_selection = nil
    dict._koassistant_lookup_window = nil
    dict._koassistant_lookup_spot = nil
    -- The passage a definition is kept on: the word's own where KOReader
    -- holds it selected (a word held on the page), else the one of the popup
    -- the lookup was made in (B800's rule)
    local highlight = dict.highlight
    local selection = captured(highlight)
    local onward = false
    local under = not selection and DictPopup.open[1] or nil
    if under then
        if under.selection then selection, onward = under.selection, true end
        -- (and the word stands in a popup, a link of its entry or typed
        -- there, never on the page: no sentence of the book goes with it,
        -- and it is the book's the first lookup is for)
        flags.non_reader = true
        if flags.lookup_book == nil then flags.lookup_book = under.flags.lookup_book end
    end
    -- (KOReader's "Looking up" notice goes, and taps made while waiting for
    -- a slow lookup are held back, as for its own window: its showDict does
    -- both for the window it builds, which the popup is)
    local state = {
        plugin = plugin, dict = dict, ui = ui, window = window,
        word = word, results = results, boxes = place, link = link, close_callback = close_callback,
        highlight = selection and not onward and highlight or nil,
        selection = selection, onward = onward, flags = flags,
        index = 1, unshown = opts and opts.unshown or nil,
    }
    local ok, shown = pcall(DictPopup.show, state)
    if not ok then logger.warn("KOAssistant: the dictionary's popup failed, KOReader's window instead:", tostring(shown)) end
    if not (ok and shown) then
        -- (KOReader's window after all: with everything the lookup carried)
        release(state)
        handBack(dict, flags, flags.keep_selection)
        return false
    end
    DictPopup.open[#DictPopup.open + 1] = state
    return true, state.popup
end

--- The lookup ends with the popup (a tap outside, a swipe, Back, a row that
--- leads on): the word's selection comes off and the lookup's close callback
--- runs. Closed by the reader with nothing after it, the word stays marked a
--- moment longer, as KOReader leaves it after its own window.
function DictPopup.finish(state)
    local marked = state.highlight ~= nil and state.popup ~= nil and state.popup.dismissed == true
    release(state)
    forget(state)
    clearSelection(state)
    if marked then require("koassistant.ui.selection_mark").linger(state.ui, state.selection) end
    if state.close_callback then
        local ok, err = pcall(state.close_callback)
        if not ok then logger.warn("KOAssistant: a dictionary lookup's close callback failed:", tostring(err)) end
    end
end

--- KOReader's own window for the same lookup, at the result the popup shows
--- (a tap inside, or the row in the mark's menu): what the lookup was handed
--- along is given back to the dictionary module first, KOReader's selection
--- and the close callback are that window's from here on.
function DictPopup.expand(state)
    release(state)
    forget(state)
    local dict = state.dict
    local flags = state.flags
    -- (a passage of the plugin's: KOReader's selection is gone once the
    -- definition was kept, or the word is another popup's onward one)
    handBack(dict, flags, flags.keep_selection
        or ((state.onward or not captured(state.highlight)) and state.selection or nil))
    dict.highlight = state.highlight
    state.window(dict, state.word, state.results, state.boxes, state.link, state.close_callback)
    if state.index > 1 and type(dict.dict_window) == "table" and dict.dict_window.changeDictionary then
        pcall(dict.dict_window.changeDictionary, dict.dict_window, state.index)
    end
end

-- How large the list's rows are written, and how much of a row its second
-- column (the dictionary) takes: KOReader's own size for its window's list,
-- and more than its half, since a dictionary's name is the longer of the two
DictPopup.LIST = { font = 18, dictionary = 0.6 }

-- The list of a lookup's entries, to go straight to one (a tap on the
-- dictionary's name): a row each, the word and its dictionary, the one that
-- is shown in bold, as the list of KOReader's window has them. As wide as the
-- popup, it hangs from it.
local function showList(state, popup)
    local ButtonDialog = require("ui/widget/buttondialog")
    local region = popup:region()
    local width = region and region.w or nil
    local dialog
    local buttons = {}
    for i, result in ipairs(state.results) do
        local function cell(text, lang, w)
            return {
                text = text, lang = lang, width = w, align = "left",
                font_size = DictPopup.LIST.font, font_bold = i == state.index,
                callback = function()
                    UIManager:close(dialog)
                    popup:turnTo(i)
                end,
            }
        end
        -- (the two languages a dictionary names, for the letters' forms)
        local langs = type(result.ifo_lang) == "table" and result.ifo_lang or {}
        buttons[i] = {
            cell(result.word, langs.lang_in),
            cell(result.dict, langs.lang_out, width and math.floor(width * DictPopup.LIST.dictionary) or nil),
        }
    end
    local place = popup:keepAnchor()
    dialog = ButtonDialog:new{
        width = width,
        buttons = buttons,
        anchor = function() return place(dialog) end,
    }
    UIManager:show(dialog)
end

-- A word's rectangles, as a table of the lookup's own (KOReader's windows
-- write on what they are given)
local function copied(boxes)
    local out = {}
    for _idx, box in ipairs(boxes) do
        if type(box) == "table" then out[#out + 1] = { x = box.x, y = box.y, w = box.w, h = box.h } end
    end
    return out
end

-- The lookup KOReader is about to start for a word typed in its box: given
-- this popup's place, so that its popup stands there too (its results come
-- back through `take`), and no selection, which stays the first lookup's.
-- KOReader's dictionary by name: neither the X-Ray's card nor the dictionary
-- bypass takes it (the mark is main.lua's, for that one call). KOReader's
-- function is stood in for that one call, or until the box's own code has run
-- (Cancel); whatever stood on the module before is put back first.
local function placeNext(state)
    local dict = state.dict
    local own = rawget(dict, "onLookupWord")
    local stand_in
    local function restore()
        if rawget(dict, "onLookupWord") == stand_in then dict.onLookupWord = own end
    end
    stand_in = function(this, word, is_sane, boxes, _highlight, link, close_callback)
        restore()
        this._koassistant_explicit_dictionary = true
        local result = this:onLookupWord(word, is_sane, boxes or copied(state.boxes), nil, link, close_callback)
        this._koassistant_explicit_dictionary = nil
        return result
    end
    dict.onLookupWord = stand_in
    UIManager:nextTick(restore)
end

-- Another word to look up: KOReader's own box for one, with this lookup's
-- word in it to change. It closes right before the lookup it asks for, in the
-- same call (with one of the reader's presets too).
local function askAnotherWord(state)
    local dict = state.dict
    dict:onShowDictionaryLookup(state.word)
    local box = dict.dictionary_lookup_dialog
    if type(box) ~= "table" then return end
    -- (the box of an older release opens empty)
    if box.getInputText and box:getInputText() == "" then box:setInputText(state.word) end
    local close = box.onCloseWidget
    box.onCloseWidget = function(this, ...)
        placeNext(state)
        if close then return close(this, ...) end
    end
end

-- An action run on the word, the way KOReader's window runs one: the run
-- reads the word's place and its sentence off KOReader's selection now, and
-- the popup goes after it (the answer has its own place). A word whose
-- definition was kept is a highlight and no selection any more: its place is
-- lent to KOReader for that one call.
-- @param variant table|nil a run option (the long-press menu's Run once with…)
local function runAction(state, popup, action, variant)
    local highlight = state.ui and state.ui.highlight
    local lent = highlight and highlight.selected_text == nil and not state.onward
        and captured({ selected_text = state.selection }) or nil
    if lent then highlight.selected_text = lent end
    local ok, err = pcall(state.plugin.executeDictAction, state.plugin, action, state.word,
        { word = state.word, _koassistant_lookup_window = state.flags.lookup_window },
        state.flags.non_reader, state.flags.lookup_book, variant)
    if lent and highlight.selected_text == lent then highlight.selected_text = nil end
    if not ok then error(err, 0) end
    popup:onClose()
end

-- An action's words on a button or a row that runs it, with its marks
local function actionText(state, action, features)
    local ActionService = require("koassistant.prompts.action_service")
    return ActionService.getActionDisplayText(action, features,
        ActionService.tapIndicatorOpts(state.plugin, features))
end

-- An action's long-press menu, as on its button in KOReader's window
local function holdAction(state, popup, action)
    require("koassistant.ui.action_hold").show(state.plugin, action, {
        surface = "dictionary",
        run = function(variant) runAction(state, popup, action, variant) end,
    })
end

-- Whether an action has anything to do for this word (one that needs an
-- X-Ray, in a book without one), as for its button in KOReader's window
local function offered(state, action)
    local open = state.ui and state.ui.document
    local path = state.flags.lookup_book or open and open.file
    return DictButtons.shouldShow({ word = state.word }, action, open ~= nil, function()
        return path ~= nil and require("koassistant.artifacts.action_cache").hasAnyXray(path)
    end)
end

-- The reader's actions for a word (the list of KOReader's window, Dictionary
-- Popup, with the AI button's own where that list lacks it): a tap runs one
-- for this word, a hold on one is its long-press menu. Under the double line
-- what the button runs from now on, and that list.
-- @param id string the button the list hangs from
local function showActions(state, popup, id)
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin = state.plugin
    local features = plugin.settings:readSetting("features") or {}
    local anchor = require("koassistant.ui.window_buttons").anchor(popup, id)
    local dialog
    local rows, listed = {}, {}
    local function row(text, callback, hold)
        rows[#rows + 1] = { {
            text = text,
            align = "left",
            callback = function()
                UIManager:close(dialog)
                callback()
            end,
            hold_callback = hold and function()
                UIManager:close(dialog)
                hold()
            end or nil,
        } }
    end
    local function actionRow(action)
        listed[action.id] = true
        row(actionText(state, action, features), function() runAction(state, popup, action) end,
            function() holdAction(state, popup, action) end)
    end
    local open = state.ui and state.ui.document
    local own = bypassAction(plugin, features)
    local list = plugin.action_service:getDictionaryPopupActionObjects(open ~= nil,
        state.flags.lookup_book or open and open.file)
    local has_own = false
    for _idx, action in ipairs(list) do has_own = has_own or (own ~= nil and action.id == own.id) end
    if own and not has_own and offered(state, own) then actionRow(own) end
    for _idx, action in ipairs(list) do
        -- (a button that is no action, the model's or the chat's, has its own place)
        if not action.menu_button and not listed[action.id] then actionRow(action) end
    end
    if #rows > 0 then rows[#rows + 1] = {} end
    local dial = require("koassistant.ui.quick_panel").row(plugin, "dictionary_bypass_action")
    if dial then
        row(T(_("Always: %1"), dial.value), function()
            dial.pick(function() popup:reopen() end, anchor)
        end)
    end
    if plugin.showDictionaryPopupManager then
        row(_("Choose Actions…"), function() plugin:showDictionaryPopupManager() end)
    end
    dialog = ButtonDialog:new{ buttons = rows, shrink_unneeded_width = true, anchor = anchor }
    UIManager:show(dialog)
end

local function notify(text)
    UIManager:show(require("ui/widget/notification"):new{ text = text, timeout = 2 })
end

-- A button's words after a tap changed what it says; one that shows its icon
-- keeps it
local function relabel(popup, id, text)
    local WindowButtons = require("koassistant.ui.window_buttons")
    if not WindowButtons.showsIcon(popup, id) then WindowButtons.relabel(popup.button_table, id, text) end
end

-- Highlight: the word marked in the book without its definition, as the
-- button of that name in KOReader's window does. Tapped again the mark comes
-- off, and what was kept on it meanwhile with it. A word that is a highlight
-- already stays as it is.
local function toggleHighlight(state, popup)
    local HighlightNote = require("koassistant.chat.highlight_note")
    if state.made then
        HighlightNote.deleteHighlight(state.ui, state.made)
        state.made = nil
        if state.kept then
            state.kept = nil
            popup:setKept(false)
        else
            popup:setHighlighted(false)
        end
    else
        local made = HighlightNote.mark(state.ui, state.selection)
        if not (made and made.created) then
            notify(made and _("This word is highlighted already") or _("Could not highlight the word"))
            return
        end
        state.made = made.annotation
        clearSelection(state)
        popup:setHighlighted(true)
    end
    relabel(popup, "highlight", state.made and _("Unhighlight") or _("Highlight"))
end

-- Every button this lookup has for the popup's row (window_buttons.lua's list
-- "dictionary"): which stand on it, and in which order, is the reader's
local function rowButtons(state, popup)
    local plugin, ui, viewer = state.plugin, state.ui, state.viewer
    local features = plugin.settings:readSetting("features") or {}
    -- the word stands on the open book's page
    local on_page = state.selection ~= nil and not state.onward
    local defs = {}
    local function button(id, text, callback, more)
        local def = { id = id, text = text, callback = callback }
        for k, v in pairs(more or {}) do def[k] = v end
        defs[#defs + 1] = def
    end

    if ui and ui.wikipedia then
        button("wikipedia", _("Wikipedia"), function()
            ui:handleEvent(require("ui/event"):new("LookupWikipedia", state.word, false, copied(state.boxes)))
        end)
    end
    if on_page and ui.document and ui.search and ui.search.searchText then
        button("search", _("Search"), function()
            -- (the popup first: the word's selection comes off with it, and
            -- after the search that would take a hit's mark along)
            popup:onClose()
            ui.search:searchText(state.word)
        end)
    end
    if plugin.executeDictAction and plugin.action_service then
        local own = bypassAction(plugin, features)
        if own and not offered(state, own) then own = nil end
        local translate = plugin._translateAction and plugin:_translateAction() or nil
        if translate and not (own and own.id == translate.id) then
            button("translate", actionText(state, translate, features),
                function() runAction(state, popup, translate) end,
                { hold_callback = function() holdAction(state, popup, translate) end })
        end
        if own then
            button("ai_action", actionText(state, own, features),
                function() runAction(state, popup, own) end,
                { hold_callback = function() showActions(state, popup, "ai_action") end })
        end
        button("ai_actions", _("AI Actions…"), function() showActions(state, popup, "ai_actions") end)
    end

    if on_page and ui.annotation then
        button("highlight", nil, function() toggleHighlight(state, popup) end, { text_func = function()
            return state.made and _("Unhighlight") or _("Highlight")
        end })
    end
    local Device = require("device")
    if Device.hasClipboard and Device:hasClipboard() then
        button("copy_definition", _("Copy"), function()
            Device.input.setClipboardText(viewer.text)
            notify(_("Copied"))
        end)
    end
    -- (greyed once the word is in KOReader's builder, as in the dictionary windows)
    local vocab = viewer.vocabularyRow and viewer:vocabularyRow()
    if vocab then
        button("vocab_add", _("+Vocab"), function()
            vocab.callback()
            if not viewer._vocab_word_added then return end
            state.vocab_added = true
            local shown = popup.button_table and popup.button_table:getButtonById("vocab_add")
            if shown then shown:disable() end
            relabel(popup, "vocab_add", _("Added"))
        end, { menu_when = function() return not state.vocab_added end })
    elseif ui and ui.vocabbuilder
            and (viewer._vocab_word_added or viewer.configuration.features.vocab_word_auto_added) then
        button("vocab_add", _("Added"), nil, { enabled = false, menu_when = function() return false end })
    end
    if type(state.dict.onShowDictionaryLookup) == "function" then
        button("look_up", _("Look Up…"), function() askAnotherWord(state) end)
    end
    if plugin.chatAboutLookup then
        button("lookup_chat", _("→ Chat"), function()
            plugin:chatAboutLookup({ results = state.results, dict_index = state.index, word = state.word,
                _koassistant_lookup_book = state.flags.lookup_book })
        end)
    end
    button("koreader_window", "KOReader", function() popup:expand() end)
    return defs
end

-- The rows that hang from the keep mark (a hold): one-offs above the double
-- line, settings under it: the popup's font size, the row of buttons (turned
-- on, or its list once there is one), then the doors to the dictionary's
-- settings and to the popup's own. What the row and its More… hold is not
-- here a second time: this menu is then what a window's gear is. (The doors
-- are the popup's rows and opener,
-- MinimalPopup:settingsRows, on the tiles' panels: closed, the entry is shown
-- again as the settings are by then, its name and its headword, or in
-- KOReader's own window where the popup was switched off there, `off` below).
-- A row closes the menu, then runs.
local function menuRows(state, popup)
    local rows = {}
    local with_row = popup.button_table ~= nil
    if not with_row then
        rows[#rows + 1] = {
            text = _("Open KOReader's dictionary"),
            callback = function()
                UIManager:close(popup)
                DictPopup.expand(state)
            end,
        }
        if type(state.dict.onShowDictionaryLookup) == "function" then
            rows[#rows + 1] = {
                text = _("Look up another word…"),
                callback = function() askAnotherWord(state) end,
            }
        end
    end
    -- (where the popup shows no dictionary's name to tap)
    if #state.results > 1 and not popup.list_place then
        rows[#rows + 1] = {
            text = T(_("Show all %1 entries…"), #state.results),
            callback = function() showList(state, popup) end,
        }
    end
    if not with_row then
        local vocab = state.viewer and state.viewer.vocabularyRow and state.viewer:vocabularyRow()
        if vocab then rows[#rows + 1] = vocab end
        local features = state.plugin.settings:readSetting("features") or {}
        local action = bypassAction(state.plugin, features)
        if action and state.plugin.executeDictAction then
            rows[#rows + 1] = {
                text = actionText(state, action, features),
                callback = function() runAction(state, popup, action) end,
            }
        end
    end
    local settings = {}
    local font = popup:fontRow()
    if font then settings[#settings + 1] = font end
    local viewer = state.viewer
    if with_row then
        local WindowButtons = require("koassistant.ui.window_buttons")
        settings[#settings + 1] = {
            text = T(_("%1…"), WindowButtons.listName("dictionary")),
            callback = function() WindowButtons.arrange(popup) end,
        }
    elseif viewer and viewer.persistFeatureSetting then
        settings[#settings + 1] = {
            text = _("Show a row of buttons"),
            callback = function()
                viewer:persistFeatureSetting("dict_popup_row", true)
                popup:reopen()
            end,
        }
    end
    for _idx, door in ipairs(popup:settingsRows()) do settings[#settings + 1] = door end
    if #settings > 0 then
        if #rows > 0 then rows[#rows + 1] = { separator = true } end
        for _idx, row in ipairs(settings) do rows[#rows + 1] = row end
    end
    return rows
end

local function showMenu(state, popup, anchor)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    for _idx, row in ipairs(menuRows(state, popup)) do
        if row.separator then
            buttons[#buttons + 1] = {}
        else
            buttons[#buttons + 1] = {{
                text = row.text,
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    row.callback()
                end,
            }}
        end
    end
    dialog = ButtonDialog:new{
        title = state.from and state.from.dictionary or nil,
        info_face = require("ui/font"):getFace("x_smallinfofont"),
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = anchor and function() return anchor(dialog) end or nil,
    }
    UIManager:show(dialog)
end

-- A tap on a link of the shown entry. One that leads to another entry is
-- looked up as KOReader's window looks one up (its own function: in that
-- dictionary, the word as the link names it; KOReader's selection of the
-- first word stays this lookup's to clear, the popup holds it), and the
-- lookup comes back through `take` with the link's place: its popup stands
-- beside the link, over this one.
-- @return boolean taken (false: a link as in any answer)
local function followLink(state, result, link, box)
    if not DictPopup.linkedWord(type(link) == "table" and link.uri or nil) then return false end
    local dict = state.dict
    if type(dict.onHtmlDictionaryLinkTapped) ~= "function" then return false end
    local placed = DictPopup.linkOnScreen(link, type(box) == "table" and box.dimen or nil)
    if not placed then return false end
    local ok, err = pcall(dict.onHtmlDictionaryLinkTapped, dict, result.dict, placed)
    if not ok then logger.warn("KOAssistant: a dictionary link's lookup failed:", tostring(err)) end
    return true
end

-- The keep mark: the shown definition as the word's note, and back out
local function keepSpec(state)
    if not state.selection then return nil end
    return {
        kept = state.kept ~= nil,
        current = function() return state.kept end,
        toggle = function(set)
            if not state.kept then
                local stand_in = {
                    results = state.results, dict_index = state.index, word = state.word,
                    _koassistant_keep_selection = state.selection,
                    _koassistant_keep_onward = state.onward or nil,
                }
                local ok, saved = state.plugin:keepDictionaryDefinition(stand_in, nil, { stay = true })
                if ok and saved then
                    state.kept = saved
                    -- the word is a highlight now: KOReader's selection of it goes
                    clearSelection(state)
                    set(true)
                end
            elseif state.viewer and state.viewer:dropNote(state.kept) then
                state.kept = nil
                set(false)
            end
        end,
        menu = function(_set, _close, anchor, popup)
            showMenu(state, popup, anchor)
        end,
    }
end

--- Show the result `state.index` of a lookup in the popup (again, for
--- another result or another font size).
-- @return boolean shown
function DictPopup.show(state)
    local features = state.plugin.settings:readSetting("features") or {}
    local fold = require("koassistant.xray.xray_parser").foldCase
    local util = require("util")
    -- (the headword's line is judged against the word as it stands in the
    -- text: the passage the note goes on)
    local html, text, from = DictPopup.entryHtml(state.results, state.index,
        state.selection and state.selection.text or state.word, DictPopup.headwordMode(features), {
        to_plain = util.htmlToPlainTextIfHtml, fold = fold,
        clean = state.dict.cleanSelection and function(w) return state.dict:cleanSelection(w) end or nil,
        text_align = features.text_align,
    })
    if not html then return false end
    state.from = from
    local result = state.results[state.index]
    local css, folder = entryCss(result, features.text_align), result.dictionary_resource_directory
    -- The window behind the popup: a dictionary window on a copy of the
    -- settings (as MinimalPopup.showForNote builds one), never shown, which
    -- takes a word held in the entry and gives the mark's rows; told the word
    -- and its passage (the Vocabulary builder's row) and whether KOReader's
    -- Vocabulary builder took the word already
    local f = {}
    for k, v in pairs(features) do f[k] = v end
    f.compact_view, f.dictionary_view, f.translate_view = nil, nil, nil
    f.page_printed_lines, f.is_full_page_translate = nil, nil
    f.minimal_buttons = true
    local vocab_settings = G_reader_settings and G_reader_settings:readSetting("vocabulary_builder") or {}
    f.vocab_word_auto_added = vocab_settings.enabled and true or nil
    local ui = state.ui
    local Viewer = require("koassistant.ui.chatgptviewer")
    local old = state.viewer
    local viewer = Viewer:new{
        title = "",
        text = text,
        configuration = { features = f, document_path = ui and ui.document and ui.document.file },
        compact_view = true,
        original_highlighted_text = state.word,
        selection_data = not state.onward and state.selection or nil,
        _plugin = state.plugin,
        _ui = ui,
        -- (a run on words held in the definition is told what it is: an entry
        -- of the reader's dictionary, as KOReader's window tells it)
        describe_window = function()
            return DictButtons.windowOf({ results = state.results, dict_index = state.index, word = state.word },
                require("koassistant.ui.window_chat").htmlText)
        end,
        -- (added by hand from the entry before this one)
        _vocab_word_added = state.vocab_added,
    }
    state.viewer = viewer
    local MinimalPopup = require("koassistant.ui.minimal_popup")
    local count = #state.results
    -- (where the popup this one follows stood: another entry, another size)
    local stay = state.stay
    state.stay = nil
    local shown, popup = MinimalPopup.showForResponse({
        text = text,
        viewer = viewer,
        -- the entry as KOReader's window draws it, at the popup's font size;
        -- its links to other entries are followed
        content = function(w, h, dialog, font_size)
            return viewer:entryWidget(html, w, h, dialog, { css = css, folder = folder, font_size = font_size,
                on_link = function(link, box) return followLink(state, result, link, box) end })
        end,
        -- the dictionary's name beside the count, by the reader's choice
        caption = DictPopup.footName(DictPopup.nameMode(features), from and from.dictionary, count),
        stay = stay,
        -- (the first look: built where KOReader builds its window, and shown
        -- by KOReader in its place)
        unshown = state.unshown,
        style = features.minimal_popup_style,
        ui = ui,
        word_boxes = state.boxes,
        -- KOReader marks the word while it holds it; the popup's own mark
        -- once it does not (a kept definition taken back out)
        selection_data = not state.onward and state.selection or nil,
        marked = state.highlight ~= nil,
        keep = keepSpec(state),
        buttons = DictPopup.hasRow(features) and {
            name = "dictionary",
            defs = function(current) return rowButtons(state, current) end,
        } or nil,
        turn = count > 1 and {
            index = state.index,
            count = count,
            go = function(index, current, at_end)
                state.index, state.at_end = index, at_end or nil
                current:reopen()
            end,
            list = function(current) showList(state, current) end,
        } or nil,
        -- (shown again, at another font size or for another result: from the
        -- lookup's state, kept or not as it is by then; one of several
        -- entries in the place of the popup it follows, while a single
        -- entry's box, as narrow as its text, is placed by its word again; a
        -- result with nothing to show opens KOReader's window, as a first
        -- look with nothing does)
        again = function(before)
            state.stay = count > 1 and type(before) == "table" and before.placed and before:placed() or nil
            if DictPopup.show(state) then return true end
            DictPopup.expand(state)
            return false
        end,
        on_expand = function() DictPopup.expand(state) end,
        on_close = function() DictPopup.finish(state) end,
        -- (asked when the Dictionary panel closes over the popup: switched
        -- off there, the entry is KOReader's own window's)
        off = function()
            local now = state.plugin.settings:readSetting("features") or {}
            return now.dictionary_in_popup ~= true
        end,
        -- (closed by other code: the lookup leaves the list of open popups, as
        -- KOReader's window leaves its own at any close; the selection and the
        -- close callback stay with what closed it, as they do for that window)
        on_gone = function(gone)
            if state.popup == gone then
                release(state)
                forget(state)
            end
        end,
    })
    state.unshown = nil
    -- (turned back to with a page key: read on from its end)
    local at_end = state.at_end
    state.at_end = nil
    if shown and at_end and popup then popup:toEnd() end
    if old and old ~= viewer and old.free then pcall(old.free, old) end
    if not shown then
        release(state)
        return false
    end
    state.popup = popup
    return popup ~= nil
end

-- KOReader's window for a lookup the popup took, as its showDict builds and
-- shows it, from the arguments it was going to build it with (`o`): every
-- plugin's patch on showDict did its part before, and none runs twice
local function koreaderWindow(c, o, inherited, DictQuickLookup)
    return function(dict, word, results, boxes, link, close_callback)
        local hooks = c.hooks or {}
        if hooks.before then hooks.before(dict) end
        local args = {}
        for k, v in pairs(o) do args[k] = v end
        args.word, args.results, args.word_boxes, args.selected_link = word, results, boxes, link
        args.dict_close_callback, args.highlight = close_callback, dict.highlight
        dict.dict_window = inherited(DictQuickLookup, args)
        UIManager:show(dict.dict_window)
        if hooks.after then hooks.after(dict) end
    end
end

--- The marks another plugin sets on KOReader's dictionary window class for
--- the next lookup when that lookup opens a window of its own, with buttons
--- the popup does not have: the Quran plugin's for an ayah's long-press, a
--- surah's overview and its panel's "open in" rows (turning from ayah to
--- ayah, a medium-height window); its ordinary held word carries none.
DictPopup.OWN_WINDOW_MARKS = { "_quran_next_lookup" }

local function markedOwnWindow(DictQuickLookup)
    for _i, mark in ipairs(DictPopup.OWN_WINDOW_MARKS) do
        if rawget(DictQuickLookup, mark) then return true end
    end
    return false
end

--- The moment KOReader builds its dictionary window for a lookup (B895).
--- Its showDict builds that window (`DictQuickLookup:new{...}`) at its end,
--- after every patch another plugin put on showDict has done its part (a
--- Quran plugin picks the entry of the place the word was held at, takes
--- doubled headers out, answers an ayah's long-press with a view of its own
--- and no window): the popup takes the lookup there, from what that window
--- would be given, and KOReader shows the popup in the window's place (its
--- "Looking up" notice goes and taps made while waiting are held back, as for
--- its own window). The class's `new` is wrapped once per app run; it acts
--- only during a lookup `around` watches, once, for that dictionary module,
--- and builds KOReader's window as before otherwise (and when the popup fails).
--- A lookup another plugin has marked to open as a window of its own stays
--- that window (OWN_WINDOW_MARKS).
function DictPopup.install(DictQuickLookup)
    if type(DictQuickLookup) ~= "table" or rawget(DictQuickLookup, "_koassistant_new") ~= nil then return end
    local inherited = DictQuickLookup.new
    if type(inherited) ~= "function" then return end
    DictQuickLookup._koassistant_new = inherited
    DictQuickLookup.new = function(class, o)
        local c = DictPopup.capturing
        if c and not c.done and class == DictQuickLookup and type(o) == "table"
                and type(o.results) == "table" and type(c.dict) == "table" and o.ui == c.dict.ui
                and not markedOwnWindow(DictQuickLookup) then
            c.done = true
            local ok, taken, popup = pcall(DictPopup.take, c.plugin, c.dict,
                koreaderWindow(c, o, inherited, DictQuickLookup),
                o.word, o.results, o.word_boxes, o.selected_link, o.dict_close_callback, { unshown = true })
            if not ok then
                logger.warn("KOAssistant: the dictionary's popup failed, KOReader's window instead:", tostring(taken))
            elseif taken and popup then
                c.popup = popup
                return popup
            end
        end
        return inherited(class, o)
    end
end

--- A lookup handed to showDict, with the popup ready to take it where
--- KOReader builds its window (main.lua's wrapper of showDict calls this).
-- @param plugin the plugin instance whose dictionary module this is
-- @param dict KOReader's dictionary module
-- @param show function(dict, ...) the showDict the lookup goes to (another plugin's patch, KOReader's own under it)
-- @param hooks { before = function(dict), after = function(dict) }: what KOReader's window needs from
--   the plugin before it is built (its buttons) and once it is (its passage), for the window a tap
--   inside the popup builds
-- @return what `show` returns, and the popup when it took the lookup
function DictPopup.around(plugin, dict, show, hooks, ...)
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    if features.dictionary_in_popup ~= true or type(dict) ~= "table" then return show(dict, ...) end
    local ok_q, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
    if not ok_q or type(DictQuickLookup) ~= "table" then return show(dict, ...) end
    DictPopup.install(DictQuickLookup)
    local c = { plugin = plugin, dict = dict, hooks = hooks }
    local outer = DictPopup.capturing
    DictPopup.capturing = c
    local ok, result = pcall(show, dict, ...)
    DictPopup.capturing = outer
    if not ok then error(result, 0) end
    return result, c.popup
end

return DictPopup
