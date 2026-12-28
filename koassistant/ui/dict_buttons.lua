--[[--
Pure helpers for registering KOAssistant actions as dictionary-popup buttons.

This module holds the dependency-free decision logic shared by the two
dictionary-button adapters in main.lua:
  * the new-API adapter (AskGPT:syncDictButtons → ReaderDictionary:addToDictButtons,
    KOReader PR #15184+), and
  * the legacy fallback (AskGPT:onDictButtonsReady, the DictButtonsReady event).

Keeping the id/row formatting, stale-key detection, visibility gating, and row
splitting here (no KOReader requires) makes them unit-testable in isolation —
main.lua itself can't be loaded under the test harness.
]]

local DictButtons = {}

-- Buttons per row in the popup (mirrors the legacy layout).
DictButtons.PER_ROW = 3

-- Prefix that marks a dict-button id as ours (used for stale-key clearing).
DictButtons.ID_PREFIX = "koassistant_dict_"

--- Stable button id for the i-th (1-based) action. Zero-padded so KOReader's
--- alphabetical `orderedPairs` iteration preserves our configured order.
function DictButtons.specId(index, action_id)
    return string.format("koassistant_dict_%02d_%s", index, tostring(action_id))
end

--- Row-group key for the i-th action — groups buttons into rows of PER_ROW.
function DictButtons.rowGroup(index)
    return "koassistant_dict_row" .. tostring(math.ceil(index / DictButtons.PER_ROW))
end

--- Button label: action display text + our " (KOA)" suffix, by the reader's
--- choice for the dictionary popup (`features`: every button, only a name
--- KOReader has too, never; B348, B875). `action` = the action the button
--- runs, whose plain name the middle choice goes by (nil = a button that is
--- no action, named by `display_text`).
function DictButtons.label(display_text, features, action)
    return require("koassistant.core.constants").koaLabel(tostring(display_text), "dictionary", features, action)
end

--- Static spec scaffold for `addToDictButtons` (caller attaches show_func/callback,
--- which need plugin/runtime state). Buttons are `conditional` so they always
--- render (gated only by show_func) regardless of the user's saved button layout.
function DictButtons.scaffold(action, index, display_text, features)
    return {
        id = DictButtons.specId(index, action.id),
        text = DictButtons.label(display_text, features, action),
        font_bold = true,
        conditional = true,
        row_group = DictButtons.rowGroup(index),
    }
end

--- Collect the keys in a `_dict_buttons` table that belong to us, so the caller
--- can nil them before re-registering (KOReader exposes no removal API).
--- Returned as a list — never delete while iterating the source table.
function DictButtons.ourKeys(dict_buttons)
    local keys = {}
    for id in pairs(dict_buttons or {}) do
        if type(id) == "string" and id:sub(1, #DictButtons.ID_PREFIX) == DictButtons.ID_PREFIX then
            table.insert(keys, id)
        end
    end
    return keys
end

--- Visibility decision for a dict-popup button (the gating part of show_func).
--- Pure: `has_document` is a boolean; `has_xray_fn` is called only when the
--- action needs an X-Ray cache (so the lookup is skipped for normal actions).
--- Non-reader-lookup flag consumption is a side-effect handled by the caller.
function DictButtons.shouldShow(popup, action, has_document, has_xray_fn)
    -- (the chat button is about what the window shows, a Wikipedia article
    -- too, where there is something shown; the actions are about the
    -- looked-up word and stay off Wikipedia popups)
    if action.local_handler == "lookup_chat" then
        return DictButtons.shownDefinition(popup) ~= nil
    end
    if popup.is_wiki then return false end                       -- never on Wikipedia popups
    if not popup.word or popup.word == "" then return false end  -- skip no-result windows
    if action.requires_open_book and not has_document then return false end
    if action.requires_xray_cache then                           -- conditional X-Ray button
        if not (has_xray_fn and has_xray_fn()) then return false end
    end
    return true
end

-- What goes along with a lookup, left on KOReader's dictionary module: KOReader
-- is handed the word alone and builds the window for it later, so all else
-- waits there for whatever answers the lookup (that window, the dictionary's
-- small popup, the dictionary bypass's run)
local LOOKUP_MARKS = {
    "_koassistant_non_reader_lookup",  -- the word stood in a window, not on the page
    "_koassistant_lookup_book",        -- whose window that is
    "_koassistant_lookup_window",      -- what the window is, for the word's sentence (lookupWindowFor)
    "_koassistant_lookup_spot",        -- where the word stands on the screen (DictPopup.spotFor)
    "_koassistant_keep_selection",     -- the passage a definition is kept on (takeKeepSelection)
}

--- Take what a lookup left on the dictionary module away: it was answered, or
--- another one starts.
function DictButtons.dropMarks(dict)
    for _idx, mark in ipairs(LOOKUP_MARKS) do dict[mark] = nil end
end

--- Start a lookup of the plugin's own, with what goes along with it and with
--- nothing an earlier one left (B1019).
-- @param dict KOReader's dictionary module
-- @param marks table what goes along, by the names in LOOKUP_MARKS
-- @param lookup function starts it
-- @return boolean, any pcall's: a lookup that failed leaves nothing behind
function DictButtons.withMarks(dict, marks, lookup)
    for _idx, mark in ipairs(LOOKUP_MARKS) do dict[mark] = marks[mark] end
    dict._koassistant_own_lookup = true  -- for this one call (startClean)
    local ok, err = pcall(lookup)
    dict._koassistant_own_lookup = nil
    if not ok then DictButtons.dropMarks(dict) end
    return ok, err
end

--- A lookup starts on KOReader's dictionary module, whoever asked for it:
--- called by main.lua's wrapper of its onLookupWord, before a mark is read.
--- Not every lookup ends in a window that takes its marks: KOReader can answer
--- with a box of its own ("No results found": its fuzzy search is off, or the
--- reader has dictionary presets) and the reader taps Cancel there, or taps the
--- search away, or has another app for a dictionary. So a lookup the plugin did
--- not start itself (withMarks) starts clean: what lies there is an earlier
--- one's, and no word of the page is to go out as a word of that window
--- (B1019). One kind of call is KOReader's own dictionary going ON: Search with
--- preset (in that box, in its window, in its search) and its window made
--- larger, the only ones with a word that needs no cleaning AND something to do
--- at the end. What lies there is this lookup's then.
-- @param is_sane, close_callback as KOReader hands them to onLookupWord
-- @return boolean such a call: KOReader's dictionary is meant, by name (B1161)
function DictButtons.startClean(dict, is_sane, close_callback)
    local own = dict._koassistant_own_lookup
    dict._koassistant_own_lookup = nil
    local goes_on = is_sane == true and close_callback ~= nil
    if not (own or goes_on) then DictButtons.dropMarks(dict) end
    return goes_on
end

--- What a lookup carried, on the dictionary module once more: for KOReader's
--- window of that lookup (a tap inside the small popup), or for the same word
--- looked up again (madeInside, larger).
-- @param dict the dictionary module (or a table of marks, for withMarks)
-- @param known { non_reader, lookup_book, lookup_window, keep_selection } (knownBy, the small popup's flags)
function DictButtons.handOn(dict, known)
    dict._koassistant_non_reader_lookup = known.non_reader or nil
    dict._koassistant_lookup_book = known.lookup_book
    dict._koassistant_keep_selection = known.keep_selection or nil
    local window
    if type(known.lookup_window) == "table" then
        -- (good for a moment only: lookupWindowFor)
        window = {}
        for k, v in pairs(known.lookup_window) do window[k] = v end
        window.at = os.time()
    end
    dict._koassistant_lookup_window = window
end

--- What KOReader's window knows of its lookup, for handOn. One opened from
--- inside another settles its passage again from that one, which is how it
--- says that its word is another (takeKeepSelection). Pure.
function DictButtons.knownBy(popup)
    return {
        word = popup.word,
        non_reader = popup._koassistant_non_reader,
        lookup_book = popup._koassistant_lookup_book,
        lookup_window = popup._koassistant_lookup_window,
        keep_selection = not popup._koassistant_keep_onward and popup._koassistant_keep_selection or nil,
    }
end

--- KOReader's window made larger (two fingers moved apart on it; Shift and
--- Home): KOReader looks the word up again for a larger window and closes this
--- one after it, with the word and its own selection alone. All this window
--- knew goes along (B1161: a word of a chat lost the chat's sentence).
-- @param native function(window) KOReader's own; false = nothing was looked up (it is large already)
function DictButtons.larger(dict, window, native)
    local marks, made = {}, nil
    DictButtons.handOn(marks, DictButtons.knownBy(window))
    local ok, err = DictButtons.withMarks(dict, marks, function() made = native(window) end)
    if not ok then error(err, 0) end
    if not made then DictButtons.dropMarks(dict) end
    return made
end

--- A lookup made inside a dictionary window, KOReader's or the small popup
--- (B1161): a word typed there, a link of an entry, a word held in one with
--- Selection Menu in KOReader's Windows off. KOReader hands it on alone, while its selection
--- on the page is still there: a word typed over the page's "lantern" went out
--- in the middle of lantern's sentence. The word one of the windows is about
--- (looked up again, with another preset) is still that window's, with all it
--- knows. Any other word stands nowhere in the text: no sentence goes with it,
--- and it is for the book the first lookup was for. Nothing is done for a
--- lookup that says itself where its word stands; the passage a definition is
--- kept on has a rule of its own (takeKeepSelection).
-- @param word string the word looked up
-- @param windows what the open windows know, the first one first ({ word, non_reader, lookup_book, lookup_window })
-- @param how as sameWord's
function DictButtons.madeInside(dict, word, windows, how)
    local first = windows[1]
    if not first or dict._koassistant_non_reader_lookup or dict._koassistant_lookup_window then return end
    local known = { non_reader = true, lookup_book = first.lookup_book }
    for i = #windows, 1, -1 do
        if DictButtons.sameWord(word, windows[i].word, how) then
            known = windows[i]
            break
        end
    end
    DictButtons.handOn(dict, { non_reader = known.non_reader, lookup_book = known.lookup_book,
        lookup_window = known.lookup_window, keep_selection = dict._koassistant_keep_selection })
end

-- How long a window's description, handed over with a lookup, waits on the
-- dictionary module for that lookup's window (KOReader looks a word up off
-- the main loop; a slow device takes seconds)
local LOOKUP_WINDOW_SECONDS = 30

--- The description of the window a looked-up word stands in
--- (`_koassistant_lookup_window`, ChatGPTViewer.windowAt's), where it is THIS
--- lookup's (B857): handed over with this very word and, while it still waits
--- on the dictionary module, a moment ago. A lookup that never reached a
--- window (cancelled while KOReader searched) leaves its description behind;
--- it must not become the context of a later lookup of the same word on the
--- book's page. Pure.
-- @param window any what stands there (`for_word` = the word as it was selected, `looked_up` = as
--   KOReader looks it up, without the comma after it: ChatGPTViewer.lookupFromWindow)
-- @param word string the word being looked up
-- @param now number|nil the time, to judge its age by (nil = not judged: it
--   was taken over by its window already)
-- @return table|nil
function DictButtons.lookupWindowFor(window, word, now)
    if type(window) ~= "table" or type(word) ~= "string"
        or (window.for_word ~= word and window.looked_up ~= word) then return nil end
    if now and type(window.at) == "number" and now - window.at > LOOKUP_WINDOW_SECONDS then return nil end
    return window
end

--- Consume the pending non-reader-lookup flag once, transferring it from the
--- dictionary onto the popup. Idempotent: a later call (e.g. a pagination/resize
--- rebuild) keeps the value already captured for this popup. `dict` may be nil.
--- Also transfers `_koassistant_lookup_book` (the originating surface's own
--- book, set by chat-viewer/selection-popup lookups) so the X-Ray button can
--- target the chat's book instead of whatever the reader has open, and
--- `_koassistant_lookup_window` (what window the word stands in, B857).
--- A Wikipedia window gets none of them: a module of its own looks articles up,
--- and what lies on the dictionary's may be an earlier lookup's (B1019).
--- Returns the captured boolean.
function DictButtons.consumeNonReader(popup, dict)
    if popup._koassistant_non_reader == nil then
        local from = not popup.is_wiki and dict or nil
        popup._koassistant_non_reader = (from and from._koassistant_non_reader_lookup) or false
        popup._koassistant_lookup_book = from and from._koassistant_lookup_book or nil
        -- what window the looked-up word stands in, where its window said
        -- (B857: a button's run gets the word's sentence from that window)
        popup._koassistant_lookup_window = from and DictButtons.lookupWindowFor(
            from._koassistant_lookup_window, popup.word, os.time()) or nil
        if dict then
            dict._koassistant_non_reader_lookup = nil
            dict._koassistant_lookup_book = nil
            dict._koassistant_lookup_window = nil
        end
    end
    return popup._koassistant_non_reader
end

-- The selection KOReader itself handed a window (a lookup made in the book)
local function liveSelection(popup)
    local hl = popup and popup.highlight
    local live = hl and hl.selected_text
    if type(live) == "table" and live.pos0 ~= nil and live.pos1 ~= nil then return live end
    return nil
end

--- The passage a dictionary window's definition would be kept on: the
--- selection KOReader handed the window (a lookup made in the book), else the
--- one the window took over (takeKeepSelection): sent along by the plugin
--- when it opened the window from one of its answers, or the passage of the
--- dictionary window the lookup was made in. Pure.
-- @return table|nil { pos0, pos1, text, ... }
function DictButtons.selectionOf(popup)
    if not popup then return nil end
    local live = liveSelection(popup)
    if live then return live end
    local sent = popup._koassistant_keep_selection
    if type(sent) == "table" and sent.pos0 ~= nil and sent.pos1 ~= nil then return sent end
    return nil
end

--- The place in the book of the word a dictionary window is about, where the
--- window knows it: a run reads the word's sentence there. Not a passage that
--- is another word's (a definition of a word looked up onward is kept on the
--- first one's), nor for a word that stood in a window. Pure.
-- @param how as sameWord's
-- @return table|nil { pos0, pos1, text, ... }
function DictButtons.wordPlace(popup, how)
    if type(popup) ~= "table" or popup._koassistant_non_reader or popup._koassistant_keep_onward then return nil end
    local place = DictButtons.selectionOf(popup)
    return place and DictButtons.sameWord(popup.word, place.text, how) and place or nil
end

--- A call made while KOReader holds a word's place as its selection: a run
--- reads the word's sentence, and its place for a note, off that selection,
--- which is gone once the word is a highlight. For this one call: KOReader
--- reads a tap while it holds a selection as that selection's end.
-- @param highlight KOReader's highlight module (one that holds a selection keeps it)
-- @param place table|nil nil: the call alone
function DictButtons.lend(highlight, place, call)
    local lent
    -- (KOReader has no words at a picked part of a page's image)
    if highlight and highlight.selected_text == nil and type(place) == "table"
        and not (type(place.pos0) == "table" and place.pos0.picked) then
        lent = {}
        for k, v in pairs(place) do lent[k] = v end
        highlight.selected_text = lent
    end
    local ok, err = pcall(call)
    if lent and highlight.selected_text == lent then highlight.selected_text = nil end
    if not ok then error(err, 0) end
end

--- The passage of the dictionary window a lookup was made in (B800): a window
--- opened from inside another one (a word held in a definition, a link, a
--- typed word) has no passage of its own, and what the reader keeps there
--- belongs with the word they started from. Pure.
-- @param windows KOReader's list of the open dictionary windows, oldest first
-- @return table|nil the nearest other window's passage
function DictButtons.passageUnder(popup, windows)
    if type(windows) ~= "table" then return nil end
    for i = #windows, 1, -1 do
        local window = windows[i]
        if type(window) == "table" and window ~= popup then
            local passage = DictButtons.selectionOf(window)
            if passage then return passage end
        end
    end
    return nil
end

--- Settle, once, the passage a window that has none of its own keeps a
--- definition on (as consumeNonReader does for its flags; a rebuild of the
--- window's buttons keeps what was taken): the selection the plugin sent
--- along with the lookup, moved from the dictionary module onto the window,
--- else the passage of the dictionary window the lookup was made in, and the
--- window then says so (`_koassistant_keep_onward`: its definition is of
--- another word than the passage's own).
-- @param dict the dictionary module (nil where the caller has none: nothing sent is taken;
--   nor by a Wikipedia window, as in consumeNonReader)
-- @param windows KOReader's list of the open dictionary windows (optional)
function DictButtons.takeKeepSelection(popup, dict, windows)
    if popup._koassistant_keep_selection == nil then
        local sent = dict and not popup.is_wiki and dict._koassistant_keep_selection or nil
        if dict then dict._koassistant_keep_selection = nil end
        if not sent and not liveSelection(popup) then
            sent = DictButtons.passageUnder(popup, windows)
            if sent then popup._koassistant_keep_onward = true end
        end
        popup._koassistant_keep_selection = sent or false
    end
    return popup._koassistant_keep_selection or nil
end

--- Whether a definition on KOReader's dictionary window can be kept as the
--- looked-up word's note (the "+Note" button, a selected part of a definition):
--- there is a passage to keep it on (selectionOf); a real result is shown;
--- never on a Wikipedia window. Pure.
function DictButtons.canKeepDefinition(popup)
    if not popup or popup.is_wiki then return false end
    if not popup.word or popup.word == "" then return false end
    local result = type(popup.results) == "table" and popup.results[popup.dict_index or 1]
    if not result or result.no_result then return false end
    return DictButtons.selectionOf(popup) ~= nil
end

--- Whether the "+Note" button shows: the reader's switch for the button
--- (Menus & Buttons and Dictionary Settings, Show +Note; on unless turned off) and something to keep.
--- The switch is the button's alone: a selected part of a definition is saved
--- by its own switch or its own row, whatever this one says. Pure.
function DictButtons.showNoteButton(popup, features)
    if features and features.show_note_in_dictionary == false then return false end
    return DictButtons.canKeepDefinition(popup)
end

--- The result a dictionary window shows, as a note's text, and where it came
--- from. Pure: `to_plain` turns an HTML definition into text (KOReader's own
--- helper). The window's own `definition` field is not read: KOReader adds a
--- "(query : word)" line to it under a fuzzy match.
-- @return string|nil the definition
-- @return table|nil { dictionary = its name, headword }
function DictButtons.shownDefinition(popup, to_plain)
    local result = popup and type(popup.results) == "table" and popup.results[popup.dict_index or 1]
    if not result or result.no_result or type(result.definition) ~= "string" then return nil end
    local text = result.definition
    if result.is_html and to_plain then text = to_plain(text) end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil end
    return text, { dictionary = result.dict, headword = result.word }
end

--- What KOReader's lookup window shows, for a chat about it or about words
--- selected in it (B824, B842): the entry on screen, of a lookup source
--- (named: its name says what the entry is, a dictionary, a commentary, a
--- plugin's own source) or of Wikipedia. `to_plain` turns an HTML entry into
--- text; the text is read when it is asked for.
function DictButtons.windowOf(popup, to_plain)
    -- (the name alone: no conversion of the entry's text for it)
    local _shown, from = DictButtons.shownDefinition(popup)
    return {
        kind = popup.is_wiki and "wikipedia" or "dictionary",
        word = popup.displayword or popup.lookupword or popup.word,
        title = (not popup.is_wiki and type(from) == "table"
            and type(from.dictionary) == "string") and from.dictionary or nil,
        text = function() return (DictButtons.shownDefinition(popup, to_plain)) end,
    }
end

-- Marks that stand around a word in running text, beyond the ASCII ones
local EDGE_MARKS = {
    "\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}", "\u{201E}", "\u{00AB}", "\u{00BB}", "\u{2039}", "\u{203A}",
    "\u{2026}", "\u{2014}", "\u{2013}", "\u{00BF}", "\u{00A1}", "\u{00A0}",
    "\u{3001}", "\u{3002}", "\u{300C}", "\u{300D}", "\u{300E}", "\u{300F}",
    "\u{FF08}", "\u{FF09}", "\u{FF0C}", "\u{FF1A}", "\u{FF1B}", "\u{FF01}", "\u{FF1F}",
    "\u{060C}", "\u{061B}", "\u{061F}",
}

-- A word without the space and the marks around it
local function bare(text)
    text = type(text) == "string" and text or ""
    local changed = true
    while changed do
        changed = false
        local stripped = text:gsub("^[%s%p]+", ""):gsub("[%s%p]+$", "")
        if stripped ~= text then text, changed = stripped, true end
        for _idx, mark in ipairs(EDGE_MARKS) do
            if text:sub(1, #mark) == mark then text, changed = text:sub(#mark + 1), true end
            if #text >= #mark and text:sub(-#mark) == mark then text, changed = text:sub(1, #text - #mark), true end
        end
    end
    return text
end

--- Whether two words are the same word to a reader, pure: the marks around
--- them and their capitals aside. Accents count ("él" is not "el"): to a
--- learner that difference is the point of a headword.
-- @param how { fold = function(text) a lowercase that knows more than ASCII (string.lower when nil),
--               clean = function(text) the word as a lookup cleans it (KOReader's own; optional) }
function DictButtons.sameWord(a, b, how)
    how = how or {}
    local fold = how.fold or string.lower
    local function word(text)
        text = type(text) == "string" and text or ""
        if how.clean then text = how.clean(text) or text end
        return fold(bare(text))
    end
    a, b = word(a), word(b)
    return a ~= "" and a == b
end

--- A dictionary's headword as one line of text, or nil when there is none. Pure.
function DictButtons.headword(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return text ~= "" and text or nil
end

-- Whether a text starts with a word as a word of its own (a homograph's
-- number after it counts: "sow2")
local function startsWith(text, word, fold)
    local head, body = fold(word), fold(text:sub(1, #word * 2 + 8))
    if body:sub(1, #head) ~= head then return false end
    local rest = body:sub(#head + 1)
    if rest == "" or rest:find("^[%s%p%d]") then return true end
    for _idx, mark in ipairs(EDGE_MARKS) do
        if rest:sub(1, #mark) == mark then return true end
    end
    return false
end

--- The modes of the reader's choice (Dictionary Settings, Headword of a Saved
--- Definition): what is stored, and what an unknown value is read as
DictButtons.HEADWORD_MODES = { differs = true, always = true, never = true }
function DictButtons.headwordMode(value)
    return DictButtons.HEADWORD_MODES[value] and value or "differs"
end

--- The line a kept definition's headword gets above it in the note, pure
--- (B794): nil = none. A dictionary files "sowed" under "sow"; the highlight
--- is the word as the book prints it, so the headword can only stand in the
--- note. By the reader's choice: "differs" (the default) = where the headword
--- is not the word the note is kept on, "always", "never". Never twice: not
--- where the definition itself starts with its headword, and not where the
--- saved answer the note ends with is of the same headword (a second part of
--- one entry). A definition that follows another entry's answer gets its
--- line whatever the word, so that each answer stands under its own.
-- @param headword the dictionary's entry word
-- @param word the passage the note is kept on
-- @param definition the text about to be saved
-- @param mode "differs" | "always" | "never" (headwordMode reads the setting)
-- @param how { fold, clean = as sameWord's; after = the headword of the saved
--   answer the note ends with now, nil = none (HighlightNote.endsWith) }
function DictButtons.headwordLine(headword, word, definition, mode, how)
    how = how or {}
    mode = DictButtons.headwordMode(mode)
    local line = DictButtons.headword(headword)
    if not line or mode == "never" then return nil end
    local after = DictButtons.headword(how.after)
    if after and DictButtons.sameWord(after, line, how) then return nil end
    if type(definition) == "string" and startsWith(definition, line, how.fold or string.lower) then return nil end
    if mode == "always" or after then return line end
    if DictButtons.sameWord(line, word, how) then return nil end
    return line
end

--- The headword's line as the note holds it, pure: in bold, as a dictionary
--- prints a headword (a kept definition is drawn as Markdown, in the plugin's
--- popup and in KOReader's note window), so it reads as the head of what
--- follows and not as one more line of a definition. Plain where the word
--- holds a mark Markdown would read as its own.
function DictButtons.headwordText(line)
    if type(line) ~= "string" or line == "" then return nil end
    if line:find("[%*_`\\%[%]<>#]") then return line end
    return "**" .. line .. "**"
end

--- Run KOReader's build of a lookup window's button rows on a COPY of the
--- dictionary module's stored default layout, and put the stored one back
--- whatever happens (B856). KOReader builds a WIKIPEDIA window's rows on the
--- stored layout itself (a dictionary window gets a copy) and appends every
--- plugin's transient rows to it: each Wikipedia window built left one more
--- row of whatever plugin button shows there in the layout every later lookup
--- window starts from.
-- @param dictionary KOReader's dictionary module (holds `default_layout`)
-- @param copy function(table) -> table, a deep copy (KOReader's util.tableDeepCopy)
-- @param build function() -> rows, KOReader's own build
function DictButtons.withLayoutCopy(dictionary, copy, build)
    local stored = type(dictionary) == "table" and dictionary.default_layout or nil
    if type(stored) ~= "table" or type(copy) ~= "function" then return build() end
    dictionary.default_layout = copy(stored)
    local ok, rows = pcall(build)
    dictionary.default_layout = stored
    if not ok then error(rows, 0) end
    return rows
end

--- A button put into a window's fixed row of buttons, before the row's last
--- one (Close keeps its corner): the full-page Wikipedia article has two
--- buttons and takes none a plugin registers (B856). Pure; nothing without a
--- button.
function DictButtons.intoFixedRow(rows, button)
    if type(rows) ~= "table" or type(button) ~= "table" then return rows end
    local row = rows[#rows]
    if type(row) ~= "table" then return rows end
    table.insert(row, math.max(#row, 1), button)
    return rows
end

--- Split a flat list of buttons into rows of `per_row` (default PER_ROW),
--- last row partial. Used by the legacy path's row insertion.
function DictButtons.splitRows(buttons, per_row)
    per_row = per_row or DictButtons.PER_ROW
    local rows, current = {}, {}
    for _idx = 1, #buttons do
        table.insert(current, buttons[_idx])
        if #current == per_row then
            table.insert(rows, current)
            current = {}
        end
    end
    if #current > 0 then
        table.insert(rows, current)
    end
    return rows
end

return DictButtons
