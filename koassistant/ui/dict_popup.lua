--[[--
KOReader's dictionaries in the Minimal Popup (B832): a lookup KOReader has
finished is shown in the popup beside the word, in place of KOReader's own
dictionary window, where the reader turned that on (Dictionary Settings,
Show KOReader's Dictionary in the Minimal Popup; `dictionary_in_popup`).

No AI and no network: the definitions are the ones KOReader's window would
show (its lookup is done when KOReader hands them to `showDict`, which
main.lua wraps), each drawn as it is kept in a note (`entryText`: plain text,
every line a paragraph, the headword above it by the reader's choice) by a
dictionary window built for this and never shown, as a kept definition is
drawn when its passage is tapped. Several dictionaries' answers: the popup's
foot turns from one to the next (the arrows and a count; a swipe left or
right, as in KOReader's window).

The word stays selected as KOReader's own window keeps it while it is open:
the selection is KOReader's. A tap inside closes the popup and opens
KOReader's window for the same lookup, so its Highlight and +Note work as if
it had opened at once; a tap outside closes the popup and clears the
selection as that window's close does, and the lookup's close callback runs.
The keep mark keeps the shown definition as the word's note, the record
KOReader's window's +Note makes (AskGPT:keepDictionaryDefinition); the word
is a highlight from then on, and a tap on the tick takes it out again. A hold
on the mark: KOReader's dictionary, the Vocabulary builder, the Bypass Action
on the word, the popup's font size.

A word held in the popup's text is looked up again (the dictionary window's
own handling) and its definition stands beside it, over the first; what is
kept there goes on the first word's passage, as a lookup made inside
KOReader's window keeps on the passage that window was opened for (B800).

Which lookups it takes is `takes` (pure); the rest is the reader's own
dictionary window, as before.
]]

local DictButtons = require("koassistant.ui.dict_buttons")
local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")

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

--- What the popup shows of one result, pure: the definition as it is
--- written into the note when it is kept (AskGPT:keepDictionaryDefinition):
--- plain text, every line a paragraph, the headword in bold above it by the
--- reader's choice (Headword in the Note). nil for a result with nothing to
--- show.
-- @param results KOReader's results
-- @param index which one
-- @param word the looked-up word as it stands in the text
-- @param features the reader's settings (dict_note_headword)
-- @param how { to_plain = KOReader's HTML to text; fold, clean = DictButtons.sameWord's }
-- @return string|nil the text, table|nil { dictionary, headword }
function DictPopup.entryText(results, index, word, features, how)
    how = how or {}
    local text, from = DictButtons.shownDefinition({ results = results, dict_index = index }, how.to_plain)
    if not text then return nil end
    text = require("koassistant.chat.highlight_note").linesAsParagraphs(text)
    if text == "" then return nil end
    local line = DictButtons.headwordText(DictButtons.headwordLine(from and from.headword, word, text,
        type(features) == "table" and features.dict_note_headword or nil, how))
    if line then text = line .. "\n\n" .. text end
    return text, from
end

--- The next result's number, pure: one step on or back, round the ends as
--- KOReader's window turns.
function DictPopup.turned(index, count, step)
    if type(count) ~= "number" or count < 1 then return 1 end
    return ((((tonumber(index) or 1) - 1 + step) % count) + 1)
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

--- Take a lookup KOReader has finished, where the popup shows it: called by
--- main.lua's wrapper of `ReaderDictionary:showDict`, with what KOReader
--- handed it.
-- @param plugin the plugin instance whose dictionary module this is
-- @param dict KOReader's dictionary module (ReaderDictionary)
-- @param window function(dict, word, results, boxes, link, close_callback): KOReader's own window for
--   a lookup (the wrapper's own path: the plugin's buttons on it)
-- @return boolean taken (false: the caller opens KOReader's window)
function DictPopup.take(plugin, dict, window, word, results, boxes, link, close_callback)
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
    if not selection then
        local under = DictPopup.open[1]
        if under and under.selection then
            selection, onward = under.selection, true
        end
    end
    if dict.dismissLookupInfo then pcall(dict.dismissLookupInfo, dict) end
    local state = {
        plugin = plugin, dict = dict, ui = ui, window = window,
        word = word, results = results, boxes = place, link = link, close_callback = close_callback,
        highlight = selection and not onward and highlight or nil,
        selection = selection, onward = onward, flags = flags,
        index = 1,
    }
    if not DictPopup.show(state) then
        -- (KOReader's window after all: with everything the lookup carried)
        handBack(dict, flags, flags.keep_selection)
        return false
    end
    DictPopup.open[#DictPopup.open + 1] = state
    -- As KOReader's window does after a slow lookup: taps the reader made
    -- while waiting do not close what finally came
    local start, quick = dict._lookup_start_time, dict.quick_dismiss_before_delay
    if not results.lookup_cancelled and start and quick then
        local ok_t, time = pcall(require, "ui/time")
        if ok_t and time and time.now() - start > quick then
            local ok_i, Input = pcall(function() return require("device").input end)
            if ok_i and Input and Input.inhibitInputUntil then Input:inhibitInputUntil(true) end
        end
    end
    return true
end

-- This lookup is over: out of the list of open popups
local function forget(state)
    for i = #DictPopup.open, 1, -1 do
        if DictPopup.open[i] == state then table.remove(DictPopup.open, i) end
    end
end

-- KOReader's selection of the word comes off, as its window's close takes it
-- off (at once: the popup stands beside the word, and KOReader reads a tap
-- while it holds a hold's place as that hold's end)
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

--- The lookup ends with the popup (a tap outside, a swipe, a key): the word's
--- selection comes off and the lookup's close callback runs.
function DictPopup.finish(state)
    release(state)
    forget(state)
    clearSelection(state)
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

-- The rows that hang from the keep mark (a hold): one-offs above the double
-- line, the popup's font size under it. A row closes the menu, then runs.
local function menuRows(state, popup)
    local rows = {}
    rows[#rows + 1] = {
        text = _("Open KOReader's dictionary"),
        callback = function()
            UIManager:close(popup)
            DictPopup.expand(state)
        end,
    }
    local vocab = state.viewer and state.viewer.vocabularyRow and state.viewer:vocabularyRow()
    if vocab then rows[#rows + 1] = vocab end
    local features = state.plugin.settings:readSetting("features") or {}
    local action = bypassAction(state.plugin, features)
    if action and state.plugin.executeDictAction then
        local ActionService = require("koassistant.prompts.action_service")
        rows[#rows + 1] = {
            text = ActionService.getActionDisplayText(action, features),
            callback = function()
                -- the run reads the word's sentence off KOReader's selection
                -- now; the popup goes after (its answer has its own place)
                state.plugin:executeDictAction(action, state.word, { word = state.word,
                    _koassistant_lookup_window = state.flags.lookup_window },
                    state.flags.non_reader, state.flags.lookup_book)
                popup:onClose()
            end,
        }
    end
    local font = popup:fontRow()
    if font then
        rows[#rows + 1] = { separator = true }
        rows[#rows + 1] = font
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
    -- (the headword's line is judged against the passage the note goes on,
    -- as the save judges it)
    local text, from = DictPopup.entryText(state.results, state.index,
        state.selection and state.selection.text or state.word, features, {
        to_plain = util.htmlToPlainTextIfHtml, fold = fold,
        clean = state.dict.cleanSelection and function(w) return state.dict:cleanSelection(w) end or nil,
    })
    if not text then return false end
    state.from = from
    -- The window that draws a kept definition: a dictionary window on a copy
    -- of the settings (as MinimalPopup.showForNote builds one), told the word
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
    }
    state.viewer = viewer
    local MinimalPopup = require("koassistant.ui.minimal_popup")
    local count = #state.results
    local shown, popup = MinimalPopup.showForResponse({
        text = text,
        viewer = viewer,
        style = features.minimal_popup_style,
        ui = ui,
        word_boxes = state.boxes,
        -- KOReader marks the word while it holds it; the popup's own mark
        -- once it does not (a kept definition taken back out)
        selection_data = not state.onward and state.selection or nil,
        marked = state.highlight ~= nil,
        keep = keepSpec(state),
        turn = count > 1 and {
            index = state.index,
            count = count,
            go = function(index, current)
                state.index = index
                current:reopen()
            end,
        } or nil,
        -- (shown again, at another font size or for another result: from the
        -- lookup's state, kept or not as it is by then; a result with nothing
        -- to show opens KOReader's window, as a first look with nothing does)
        again = function()
            if DictPopup.show(state) then return true end
            DictPopup.expand(state)
            return false
        end,
        on_expand = function() DictPopup.expand(state) end,
        on_close = function() DictPopup.finish(state) end,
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
    if old and old ~= viewer and old.free then pcall(old.free, old) end
    if not shown then
        release(state)
        return false
    end
    state.popup = popup
    return popup ~= nil
end

return DictPopup
