--[[
Core Constants for KOAssistant Plugin

Centralized definitions for values used across multiple modules.
Prevents drift when adding features or changing configuration.

Pattern follows: koassistant/ui/constants.lua (UI sizing constants)

Usage:
    local Constants = require("koassistant.core.constants")
    for _idx, ctx in ipairs(Constants.getAllContexts()) do
        -- Process each context
    end
]]

local _ = require("koassistant.core.gettext")

local Constants = {}

--- Whether an error is the reader's own cancel. It arrives as these words, translated or (the
--- stream's) in English, sometimes behind "Error: " or with a hint after it.
--- @param err any
--- @return boolean
function Constants.isUserCancel(err)
    return type(err) == "string"
        and (err:find(_("Request cancelled by user."), 1, true) ~= nil
            or err:find("Request cancelled by user.", 1, true) ~= nil)
end

-- Context types (used in actions, message building, dialogs)
-- These are the four standard contexts for AI interactions
Constants.CONTEXTS = {
    HIGHLIGHT = "highlight",      -- Selected text context
    BOOK = "book",                -- Single book metadata
    LIBRARY = "library",          -- Multiple books
    GENERAL = "general",          -- Standalone questions
}

-- Compound contexts (shorthand for multiple contexts)
-- These are convenience values that expand to multiple standard contexts
Constants.COMPOUND_CONTEXTS = {
    BOTH = "both",                            -- highlight + book
    HIGHLIGHT_GENERAL = "highlight+general",  -- highlight + general
    BOOK_GENERAL = "book+general",            -- book + general
    BOTH_GENERAL = "both+general",            -- highlight + book + general
}

--- Get ordered list of all standard contexts
--- Returns contexts in display order (not alphabetical)
--- @return table: Array of context names ["highlight", "book", "library", "general"]
function Constants.getAllContexts()
    return {
        Constants.CONTEXTS.HIGHLIGHT,
        Constants.CONTEXTS.BOOK,
        Constants.CONTEXTS.LIBRARY,
        Constants.CONTEXTS.GENERAL,
    }
end

--- Expand compound context to individual contexts
--- Handles special compound values like "both", "book+general", etc.
--- @param context string: Context name (can be compound or standard)
--- @return table: Array of individual context names
function Constants.expandContext(context)
    if context == "both" then
        return { "highlight", "book" }
    elseif context == "highlight+general" then
        return { "highlight", "general" }
    elseif context == "book+general" then
        return { "book", "general" }
    elseif context == "both+general" then
        return { "highlight", "book", "general" }
    else
        -- Return as single-item array for standard contexts
        return { context }
    end
end

--- Whether a context is, or is made of, the given one ("both" is highlight
--- and book, and so on)
--- @param context string|nil: Context name (can be compound; nil = none)
--- @param name string: One of the four contexts
--- @return boolean
function Constants.contextIncludes(context, name)
    for _idx, ctx in ipairs(Constants.expandContext(context)) do
        if ctx == name then return true end
    end
    return false
end

--- Check if a context name is valid
--- Validates against both standard and compound contexts
--- @param context string: Context name to validate
--- @return boolean: true if valid context (standard or compound)
function Constants.isValidContext(context)
    -- Check standard contexts
    for _idx, ctx in ipairs(Constants.getAllContexts()) do
        if context == ctx then return true end
    end

    -- Check compound contexts
    for _idx, compound in pairs(Constants.COMPOUND_CONTEXTS) do
        if context == compound then return true end
    end

    return false
end

-- GitHub repository URLs
-- Used for update checking and HTTP headers (OpenRouter)
-- Single source of truth for repository location
Constants.GITHUB = {
    REPO_OWNER = "zeeyado",
    REPO_NAME = "koassistant.koplugin",
    URL = "https://github.com/zeeyado/koassistant.koplugin",
    -- per_page=5: the checker only needs the newest releases; the default (30, with
    -- full markdown bodies) is hundreds of KB json.decode'd on the UI thread
    API_URL = "https://api.github.com/repos/zeeyado/koassistant.koplugin/releases?per_page=5",
}

-- Text extraction defaults (single source of truth)
-- Referenced by: context_extractor (fallback), settings_schema (UI default)
-- Callers should NOT hardcode their own fallbacks — pass nil to let extractor use these
Constants.EXTRACTION_DEFAULTS = {
    MAX_BOOK_TEXT_CHARS = 4000000,
    MAX_PDF_PAGES = 2000,
}

-- Threshold for "large extraction" warning (in characters)
-- ~125K tokens — at this point most models except Gemini are near their context limit
Constants.LARGE_EXTRACTION_THRESHOLD = 500000

-- Quick Actions Panel Utilities
-- Non-action items shown in the Quick Actions panel (below the actions)
-- Each utility has: id (settings key suffix), callback (method name), default (enabled by default)
-- and, where a long press opens the small panel of its settings: settings (that Settings
-- screen's id), about (the line under the panel's title)
-- Display text is handled by consumers using gettext
-- Settings path: features.qa_show_{id}
Constants.QUICK_ACTION_UTILITIES = {
    { id = "translate_page",     callback = "onKOAssistantTranslatePage",       default = true },
    { id = "select_from_page",   callback = "onKOAssistantSelectFromPage",      default = true,
      settings = "select_from_page_settings", about = _("Pick a word, a passage or a drawing from the picture of the page.") },
    { id = "new_book_chat",      callback = "onKOAssistantBookChat",            default = true },
    { id = "continue_last_chat", callback = "onKOAssistantContinueLastOpened",  default = true },
    { id = "general_chat",       callback = "startGeneralChat",                 default = true },
    { id = "chat_history",       callback = "onKOAssistantChatHistory",         default = true },
    { id = "notebook",           callback = "onKOAssistantNotebook",            default = true },
    { id = "view_caches",        callback = "viewCache",                        default = true },  -- "View Artifacts": single button, opens cache picker
    { id = "background_tasks",   callback = "showBackgroundTasks",              default = true },  -- "Background tasks (N)": only rendered while something runs or waits in the background (dynamic, like view_caches)
    { id = "book_group",         callback = "onKOAssistantBookGroup",           default = true },  -- "Group": only rendered when this book is IN a group (dynamic, like view_caches)
    { id = "book_overview",      callback = "onKOAssistantBookOverview",        default = true },  -- the Book Hub page (before book_settings per maintainer; stored orders append it at tail — reorder via the manager; id stays book_overview — settings keys never rename)
    { id = "book_settings",      callback = "onKOAssistantBookSettings",        default = true },  -- per-book settings (domain, research, AI title/author)
    { id = "ai_quick_settings",  callback = "onKOAssistantAISettings",          default = true },
}

--- Get display text for a Quick Action utility
--- Must be called from a context where _ (gettext) is available
--- @param id string: Utility ID
--- @param _ function: gettext function
--- @return string: Translated display text
function Constants.getQuickActionUtilityText(id, _)
    local texts = {
        translate_page = _("Translate Page"),
        select_from_page = _("Select from Page"),
        new_book_chat = _("Book Chat/Action"),
        continue_last_chat = _("Continue Last Chat"),
        general_chat = _("General Chat/Action"),
        chat_history = _("Chat History"),
        notebook = _("Notebook"),
        view_caches = _("View Artifacts"),
        background_tasks = _("Background tasks"),
        book_group = _("Group Hub"),
        -- Rename alongside BookPage.pageName()/entryLabel() (can't require
        -- book_page from here — cycle)
        book_overview = _("Book Hub"),
        ai_quick_settings = _("Quick Settings"),
        book_settings = _("Book Settings"),
    }
    return texts[id]
end

-- Quick Settings Panel Default Order
-- Defines the default sequence of items in the Quick Settings panel
-- Used as fallback when no user-customized order is stored
-- Settings path: features.qs_show_{id} (visibility toggles)
Constants.QS_ITEMS_DEFAULT_ORDER = {
    -- (temperature retired from the panel 2026-08-15, maintainer pick: most
    -- current frontier models reject or pin it, actions set their own, and the
    -- dial lives on in Settings > Advanced. processOrderedList prunes the id
    -- from stored orders automatically.)
    "provider", "model", "behavior", "domain",
    "extended_thinking", "web_search",
    "book_tools", "quick_answer", "spoiler",
    "minimal_popup",
    "h_bypass", "d_bypass",
    -- (text_extraction moved after the language rows 2026-08-17, maintainer;
    -- new_book_chat retired the same day -- it only rendered with a book open,
    -- exactly when the QA panel offers the same entry. processOrderedList
    -- prunes retired ids from stored orders automatically.)
    "language", "translation_language", "dictionary_language",
    "text_extraction",
    "chat_history", "browse_notebooks", "browse_artifacts", "background_tasks", "book_groups",
    "library_actions",
    "general_chat", "continue_last_chat",
    "manage_actions", "quick_actions",
    "more_settings",
}

-- QS items that are not always there (dynamic): Quick Actions only with a
-- book open, Background tasks only while something runs or waits in the
-- background
Constants.QS_DYNAMIC_ITEMS = { quick_actions = true, background_tasks = true }

-- The toolbar: the row of buttons right under the box where the reader types. It
-- holds the session chips, in this order as shipped, and Send after them. Which ones
-- show and in which order is the reader's ("Toolbar Buttons", in that window's gear
-- menu and in Settings: Menus & Buttons). features.session_chips = the shown ids in
-- the reader's order, Send among them (a list from before Send could move holds the
-- chips alone); anything but a list = as shipped. features._dismissed_session_chips =
-- the ones the reader took off.
--
-- ADDING A CHIP: append the id here and it reaches existing users automatically —
-- resolveSessionChips() injects any id they have never seen. Do NOT write a
-- `_session_chips_*` migration; that pattern is retired (defaults_propagation_plan.md G1,
-- which is exactly the bug this registry removes: three hand-written migrations were needed
-- for scope/attach/quick, and forgetting one silently hid the chip forever).
Constants.SESSION_CHIP_IDS = {
    "domain", "web_search", "book_tools", "quick", "scope", "attach", "spoiler",
}
-- Send stands in that list so that it can move. It cannot be taken off
Constants.TOOLBAR_SEND = "send"

-- The sign each chip shows in place of its name while Emoji Menu Icons is on (the
-- list of the toolbar's buttons shows it before the name)
Constants.SESSION_CHIP_SIGNS = {
    domain = "\u{1F3DB}\u{FE0F}", web_search = "\u{1F310}", book_tools = "\u{1F50D}", quick = "\u{26A1}",
    scope = "\u{1F3AF}", attach = "\u{1F4CE}", spoiler = "\u{1F6E1}\u{FE0F}",
}

--- Every button the toolbar can hold, in the shipped order: the chips, then Send
function Constants.toolbarIds()
    local ids = {}
    for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do ids[#ids + 1] = id end
    ids[#ids + 1] = Constants.TOOLBAR_SEND
    return ids
end

--- The toolbar's buttons in the reader's order: THE one reader of the stored list.
--- PURE (no settings/UI access) so it is unit-testable and safe to call on every render.
---
--- Mirrors the auto-injection that action lists already get from action_service's
--- processActionList: unseen ids are added, deliberately removed ids stay removed, unknown
--- ids (a chip we deleted) are dropped. An added one stands right after the button that
--- is shipped before it, wherever the reader put that one; Send is always there.
---
--- @param saved any       features.session_chips (anything but a list = as shipped: all of them)
--- @param dismissed table|nil features._dismissed_session_chips (ids the reader took off).
---   Left out = the whole order, each hidden chip at the place it would come back to
--- @return table ordered array of ids
function Constants.resolveSessionChips(saved, dismissed)
    local known = Constants.toolbarIds()
    local ids = Constants.pickedButtons(known, known, saved)
    if type(saved) ~= "table" then return ids end

    local shown, is_dismissed = {}, {}
    for _idx, id in ipairs(ids) do shown[id] = true end
    for _idx, id in ipairs(dismissed or {}) do is_dismissed[id] = id ~= Constants.TOOLBAR_SEND end

    local before
    for _idx, id in ipairs(known) do
        if not shown[id] and not is_dismissed[id] then
            local at = 1
            for i, other in ipairs(ids) do
                if other == before then at = i + 1 end
            end
            table.insert(ids, at, id)
            shown[id] = true
        end
        if shown[id] then before = id end
    end
    return ids
end

--- Whether Send stands in the toolbar's first half. A Reply box, whose Send has a row
--- with Close, has it on the same side.
--- @param saved any       features.session_chips
--- @param dismissed table|nil features._dismissed_session_chips
function Constants.toolbarSendFirst(saved, dismissed)
    local ids = Constants.resolveSessionChips(saved, dismissed)
    for i, id in ipairs(ids) do
        if id == Constants.TOOLBAR_SEND then return i * 2 <= #ids end
    end
    return false
end

-- Actions registered for the minimal popup view by default (Minimal Popup
-- settings). Actions are just actions — "minimal popup" is not an action type
-- but a registration: highlight actions on this list open their response in the
-- chrome-less anchored popup (koassistant/ui/minimal_popup.lua) per the
-- minimal_popup_mode setting (off / "short" = when it fits / always);
-- everything else keeps its normal view.
Constants.DEFAULT_MINIMAL_POPUP_ACTIONS = {
    "translate", "quick_define", "quick_explain", "simplify",
}

--- The actions made for a picture of the page (`picture_only`) whose answers arrive in
--- the popup by default. They have a list of their own (features.picture_popup_actions,
--- read as the one above): the selection menu follows the list above, where they have no
--- business, and a reader who picked that list before these came has their default too.
Constants.DEFAULT_PICTURE_POPUP_ACTIONS = { "read_as_text" }

--- The Minimal Popup's view for a reader who never picked one: every answer of
--- a listed action, a long one scrolling beside its selection. It was "short"
--- (When it fits) until v0.26; migrations.lua moved the stored old default once.
Constants.DEFAULT_MINIMAL_POPUP_MODE = "always"

--- THE read of the Minimal Popup's view (features.minimal_popup_mode). PURE.
--- Every place that asks whether the popup is on, or which view it has, asks
--- here, so the default is written once.
--- @param features table|nil
--- @return string "off" | "short" (When it fits) | "always"
function Constants.minimalPopupMode(features)
    local mode = type(features) == "table" and features.minimal_popup_mode or nil
    if mode == "off" or mode == "short" or mode == "always" then return mode end
    return Constants.DEFAULT_MINIMAL_POPUP_MODE
end

--- Resolve the minimal-popup action registry into a lookup set. PURE.
--- nil saved list = never customized → defaults (read-through, so new default
--- registrations reach never-customized users automatically). A user-edited list
--- is taken verbatim — including empty (deliberate "none"). An action that joins
--- the defaults later is added to an edited list once, behind a stamp
--- (migrations.lua, `_minimal_popup_simplify_migrated`; test_migrations.lua).
--- @param saved table|nil features.minimal_popup_actions (array of action ids)
--- @return table set: { [action_id] = true }
function Constants.resolveMinimalPopupActions(saved)
    local list = type(saved) == "table" and saved or Constants.DEFAULT_MINIMAL_POPUP_ACTIONS
    local set = {}
    for _idx, id in ipairs(list) do set[id] = true end
    return set
end

--- The same for the actions on a picture of the page.
--- @param saved table|nil features.picture_popup_actions
function Constants.resolvePicturePopupActions(saved)
    return Constants.resolveMinimalPopupActions(type(saved) == "table" and saved or Constants.DEFAULT_PICTURE_POPUP_ACTIONS)
end

--- THE rule whether an action's answers arrive in the Minimal Popup: the view
--- is on and the action is on the popup's list. PURE. (What else a run needs
--- to end there is the dispatch's own: a highlight action, no page
--- translation, no dictionary window over the word.)
--- @param features table|nil
--- @param action_id string|nil
--- @return boolean
function Constants.answersInPopup(features, action_id)
    if action_id == nil or Constants.minimalPopupMode(features) == "off" then return false end
    local f = type(features) == "table" and features or {}
    return Constants.resolveMinimalPopupActions(f.minimal_popup_actions)[action_id] == true
        or Constants.resolvePicturePopupActions(f.picture_popup_actions)[action_id] == true
end

--- The actions whose saved answers go into a book's file for Anki (Highlight
--- Settings: Answers Exported for Anki; koassistant/chat/anki_export.lua): the
--- short answers a card is made of. A long explanation or a whole chat kept as
--- a note is no card unless the reader ticks its action.
Constants.DEFAULT_ANKI_EXPORT_ACTIONS = {
    "translate", "quick_define", "dictionary",
}

--- That list as a lookup set. PURE. nil = never customized, the defaults (read
--- through, as the minimal popup's list is); an edited list is taken as it is,
--- an empty one included.
---@param saved table|nil features.anki_export_actions (array of action ids)
---@return table set: { [action_id] = true }
function Constants.resolveAnkiExportActions(saved)
    local list = type(saved) == "table" and saved or Constants.DEFAULT_ANKI_EXPORT_ACTIONS
    local set = {}
    for _idx, id in ipairs(list) do set[id] = true end
    return set
end

--- The actions whose answers are saved as a note automatically (Highlight
--- Settings: Auto-save Answers as Notes) as a lookup set. PURE. None unless the
--- reader ticked some: a note is never written on a book unasked.
--- @param saved table|nil features.auto_note_actions (array of action ids)
--- @return table set: { [action_id] = true }
function Constants.resolveAutoNoteActions(saved)
    local set = {}
    for _idx, id in ipairs(type(saved) == "table" and saved or {}) do set[id] = true end
    return set
end

--- The action rows of the menu a text selection gets inside a window, in
--- their order (Menus & Buttons: Selection Menu Actions; B824). PURE.
--- nil = never customized: the menu FOLLOWS the Minimal Popup's list, as it
--- is at that moment (the quick answers are what a selection in a window is
--- for), with Translate first and always there (a selection could always be
--- translated; the popup's list says how a translation is SHOWN, not whether
--- one is offered). The caller puts the followed actions in name order. An
--- own list is taken as it is, in its order, an empty one included.
--- @param saved table|nil features.selection_menu_actions (array of action ids)
--- @param popup_saved table|nil features.minimal_popup_actions
--- @return table list (array of action ids)
--- @return boolean following (the list is the popup's, not the reader's own)
--- The id of the row "Chat/Action" in that list (B824 step 3). No action:
--- it opens the input window on the selection. Its tick is a switch of its
--- own (features.selection_menu_chat, on unless false), so that ticking it
--- never changes whether the list follows the Minimal Popup's; the list only
--- says where the row stands (last, until the reader moves it).
Constants.SELECTION_MENU_CHAT_ID = "chat_about"

function Constants.resolveSelectionMenuList(saved, popup_saved)
    local list, seen = {}, {}
    if type(saved) == "table" then
        for _idx, id in ipairs(saved) do
            if type(id) == "string" and id ~= "" and not seen[id] then
                seen[id] = true
                list[#list + 1] = id
            end
        end
        return list, false
    end
    list[1] = "translate"
    local rest = {}
    for id in pairs(Constants.resolveMinimalPopupActions(popup_saved)) do
        if id ~= "translate" then rest[#rest + 1] = id end
    end
    table.sort(rest)
    for _idx, id in ipairs(rest) do list[#list + 1] = id end
    return list, true
end

--- A list in the reader's own order (B858): the ids of `order` that the list
--- holds, in that order, then the list's others where they stood (an action
--- the Minimal Popup's list gained later). PURE. The selection menu's list
--- keeps FOLLOWING the Minimal Popup's while only its order is the reader's:
--- what is in the menu is one thing, where it stands another.
--- @param list table array of ids
--- @param order table|nil features.selection_menu_order
--- @return table
function Constants.orderedBy(list, order)
    if type(order) ~= "table" or #order == 0 then return list end
    local member, placed, out = {}, {}, {}
    for _idx, id in ipairs(list) do member[id] = true end
    for _idx, id in ipairs(order) do
        if member[id] and not placed[id] then
            placed[id] = true
            out[#out + 1] = id
        end
    end
    for _idx, id in ipairs(list) do
        if not placed[id] then out[#out + 1] = id end
    end
    return out
end

--- Get display text for a Quick Settings item
--- @param id string: QS item ID
--- @param _ function: gettext function
--- @return string: Translated display text
function Constants.getQsItemText(id, _)
    local texts = {
        provider = _("Provider"),
        model = _("Model"),
        behavior = _("Behavior"),
        domain = _("Domain"),
        extended_thinking = _("Reasoning"),
        web_search = _("Web Search"),
        book_tools = _("Text Search"),
        quick_answer = _("Quick Answer"),
        spoiler = _("Spoiler Protection"),
        minimal_popup = _("Minimal Popup"),
        language = _("Language"),
        translation_language = _("Translation Language"),
        dictionary_language = _("Dictionary Language"),
        h_bypass = _("H.Bypass"),
        d_bypass = _("D.Bypass"),
        text_extraction = _("Privacy & Data"),
        chat_history = _("Chat History"),
        browse_notebooks = _("Browse Notebooks"),
        browse_artifacts = _("Browse Artifacts"),
        background_tasks = _("Background tasks"),
        book_groups = _("Groups"),
        library_actions = _("Library Chat/Action"),
        general_chat = _("General Chat/Action"),
        continue_last_chat = _("Continue Last Chat"),
        manage_actions = _("Manage Actions"),
        quick_actions = _("Quick Actions"),
        more_settings = _("More Settings"),
    }
    return texts[id] or id
end

-- The signs of what no emoji says, or only as a black box among line drawings:
-- KOReader's own icons (its symbols font, which every KOReader has and draws
-- its interface with), standing where an emoji would and shown by the emojis'
-- switches. The globe is the language's alone (Quick Settings had it on
-- Translate and Dictionary too). `other_panel` = a tap swaps the panel for the
-- other one: Quick Settings' door to Quick Actions, and the one back. `follows`
-- = a group that keeps in step with a folder or a collection. (The emojis of
-- arrows are all black boxes.)
Constants.SIGNS = {
    translate = "\u{ECC9}",
    bypass = "\u{EDD0}",
    continue_chat = "\u{EC4C}",
    other_panel = "\u{EB55}",
    follows = "\u{EBE5}",
    restore_point = "\u{E76E}",
}
-- An icon of that font stands in a narrower cell than an emoji (0.946 of the
-- letter size against 1.270), each in the middle of its own. With a thin space
-- (0.166) on both sides it stands where an emoji would, and so do its words.
local THIN_SPACE = "\u{2009}"

--- Get text with optional emoji prefix
--- Returns emoji version if enable_emoji_icons is true, otherwise text-only version
--- @param emoji string: The emoji to show when enabled (e.g., "🔍")
--- @param text string: The text to show (e.g., "Web ON")
--- @param enable_emoji boolean: Whether emoji icons are enabled
--- @return string: Either "🔍 Web ON" or "Web ON" depending on setting
function Constants.getEmojiText(emoji, text, enable_emoji)
    if enable_emoji then
        if emoji:find("^[\238\239]") then emoji = THIN_SPACE .. emoji .. THIN_SPACE end
        return emoji .. " " .. text
    end
    return text
end

-- The "(KOA)" mark on KOAssistant's buttons where they sit beside KOReader's
-- own (B348, B875): one choice of three per surface under its Menus & Buttons
-- header. The stored values are the two of the switch it was (true = every
-- button; false = never) and one more, KOA_SAME_NAME: only a button that could
-- be taken for KOReader's own. Unset = KOA_MARK_DEFAULT. Read through koaMode
-- alone.
Constants.KOA_SUFFIX_KEYS = {
    highlight = "show_koa_suffix_in_highlight",
    dictionary = "show_koa_suffix_in_dictionary",
    file_browser = "show_koa_suffix_in_file_browser",
}
Constants.KOA_SAME_NAME = "same_name"
-- The mark as shipped, in all three menus (the maintainer, 2026-12-09): only
-- where a button could be taken for KOReader's own. It was every button until
-- v0.26; migrations.lua moved a stored "every button" once. The schema's
-- three rows and koaMode both read this.
Constants.KOA_MARK_DEFAULT = Constants.KOA_SAME_NAME
-- What a button that is no action hands koaLabel to keep the mark under that
-- choice: a name that alone reads as one of KOReader's own ("Book Settings"
-- beside its "Book information", "Folder Settings"; the maintainer, 2026-12-25)
Constants.KOA_KEEP = { keeps_koa_mark = true }

-- The names of KOReader's own buttons in the three menus the plugin's buttons
-- stand in (its highlight menu, its lookup window, the file browser's
-- long-press menu), as KOReader's source spells them: a plain string, or
-- { context, name } where KOReader names one with a context. What the reader
-- sees is KOReader's own translation of each (koreaderButtonNames).
-- tests/unit/test_constants.lua finds every one in the installed app's source.
Constants.KOREADER_BUTTON_NAMES = {
    -- the highlight menu
    "Select", "Extend", "Highlight", { "Text", "Copy" }, "Add note", "Wikipedia",
    "Dictionary", "Translate", "Search", "View HTML", "Follow Link", "Hyphenate",
    -- the lookup window (dictionary and Wikipedia)
    "Unhighlight", { "Wikipedia", "Full article" }, "Text selection", "Save as EPUB", "Close",
    -- the file browser's long-press menu
    { "File", "Paste" }, { "File", "Copy" }, "Rename", "Delete", "Cut", "Open with…",
    "Reset", "Show folder", "Book information", "Book cover", "Book description",
}

-- A name as it is compared: no blanks around it, runs of blanks as one,
-- ASCII capitals as small letters
local function foldName(text)
    if type(text) ~= "string" then return "" end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")):lower()
end

-- KOReader's own translation of one of its names (the name itself where
-- KOReader's gettext is not there or has none)
local function koreaderLabel(name, context)
    local ok, gettext = pcall(require, "gettext")
    if not ok or gettext == nil then return name end
    local text
    if context then
        local got, value = pcall(function() return gettext.pgettext(context, name) end)
        text = got and value or nil
    else
        local got, value = pcall(gettext, name)
        text = got and value or nil
    end
    return type(text) == "string" and text ~= "" and text or name
end

--- The set of KOReader's button names as its interface shows them, folded.
--- Pure with `translate` (name, context → label); without one, KOReader's own
--- gettext.
function Constants.koreaderButtonNames(translate)
    translate = translate or koreaderLabel
    local set = {}
    for _idx, entry in ipairs(Constants.KOREADER_BUTTON_NAMES) do
        local name, context = entry, nil
        if type(entry) == "table" then context, name = entry[1], entry[2] end
        local key = foldName(translate(name, context))
        if key ~= "" then set[key] = true end
    end
    return set
end

local koreader_names  -- built at the first ask: KOReader's language holds for a run of the app

--- Whether KOReader has a button of this name, as the reader sees both (a
--- KOReader in another language than the plugin's label shares no name with it)
--- @param text string a button's plain name
--- @param names table|nil a set from koreaderButtonNames (default: KOReader's own)
function Constants.isKoreaderButtonName(text, names)
    if not names then
        koreader_names = koreader_names or Constants.koreaderButtonNames()
        names = koreader_names
    end
    local key = foldName(text)
    return key ~= "" and names[key] == true
end

-- What each stored value of the three keys means
local KOA_MODE_OF = { [true] = "all", [false] = "none", [Constants.KOA_SAME_NAME] = "same_name" }

--- The reader's choice for the mark on one surface: "all" (every KOAssistant
--- button), "same_name" (only a button that could be taken for KOReader's
--- own) or "none". Unset, or a value this version does not know, is the
--- shipped choice (KOA_MARK_DEFAULT). A surface with no setting of its own
--- is "all".
--- @param surface string|nil "highlight" | "dictionary" | "file_browser"
--- @param features table|nil the saved features
function Constants.koaMode(surface, features)
    local key = Constants.KOA_SUFFIX_KEYS[surface]
    if not key then return "all" end
    local value = features and features[key]
    return KOA_MODE_OF[value] or KOA_MODE_OF[Constants.KOA_MARK_DEFAULT]
end

-- Highlight Settings → Surrounding Context as shipped (B876; the maintainer,
-- 2026-12-08): the sentence a selection stands in goes along with a question
-- or an action about it, as it does for a dictionary lookup and for words
-- selected in a window. It was "none" until v0.26. The schema's default and
-- the one resolver (BookSettings.resolveHighlightContext) both read this.
Constants.DEFAULT_HIGHLIGHT_CONTEXT_MODE = "sentence"

--- The Content Filter setting (Settings → Advanced → Provider Settings, and a
--- door under Image Generation): whether a request asks its provider for the
--- least strict content filter the provider offers. True as shipped; false
--- when the reader chose Provider default, and then nothing about a filter is
--- sent. THE one reader: a chat handler or an image request with such a
--- setting asks here (Gemini's filter categories for answers and pictures,
--- OpenAI's moderation for pictures, a Replicate model's tolerance or safety
--- checker). The stored key is `gemini_safety`, with the values "relaxed" and
--- "google", from when Gemini's was the only filter a request could loosen.
function Constants.leastStrictFilter(features)
    return not (type(features) == "table" and features.gemini_safety == "google")
end

--- What a provider's Region row says in Settings → Advanced → Provider Settings
--- ("Qwen Region: China"): the row's own text, and the name a refused key's tip
--- gives the region (ModelConstraints.regionTip), so the reader finds the row by
--- the words of the tip. nil for a provider with one server for everybody.
--- @param provider string|nil
--- @param features table|nil the saved features
--- @return string|nil
function Constants.providerRegionLabel(provider, features)
    features = type(features) == "table" and features or {}
    local T = require("ffi/util").template
    if provider == "bedrock" then
        return T(_("Amazon Bedrock Region: %1"), features.bedrock_region or "us-east-1")
    end
    local names = { international = _("International"), china = _("China"), us = _("US") }
    local function name(key)
        local region = features[key] or "international"
        return names[region] or region
    end
    if provider == "zai" then return T(_("Z.AI Region: %1"), name("zai_region")) end
    if provider == "qwen" then return T(_("Qwen Region: %1"), name("qwen_region")) end
    if provider == "kimi" then return T(_("Kimi Region: %1"), name("kimi_region")) end
    return nil
end

--- The names of what a copy, a note or a saved file holds, one copy for every
--- list that offers them (the settings' pickers, the long-press lists, the
--- chat history's export). "qa" is the whole chat as it is shown: every
--- message the reader typed and every answer, not one question and one
--- answer (it read "Question + Response" until v0.26). The dictionary and
--- translate windows name the last answer their own way (`kind`).
function Constants.contentLabel(value, kind)
    if value == "full" then return _("Whole chat + metadata") end
    if value == "qa" then return _("Whole chat") end
    if value == "response" then
        if kind == "translate" then return _("Translation only") end
        if kind == "dictionary" then return _("Definition only (Recommended)") end
        return _("Last response only")
    end
    if value == "everything" then return _("Everything (debug)") end
    return value
end

--- What Text Search is, in one sentence: the first row of its settings and the
--- head of its picker. Nothing about what a chat does with the search off: the
--- text can still go along by the reader's own hand (Scope, Attach) or with an
--- action.
function Constants.textSearchLine()
    return _("The AI can search the text and read what it needs.")
end

--- A KOAssistant button's label on a surface it shares with KOReader's own
--- buttons: " (KOA)" appended by the reader's choice for that surface
--- (koaMode). Under "same_name" the mark stays only where the button could be
--- taken for KOReader's own: its plain name is one KOReader's buttons have too
--- (Translate, Dictionary), or the action says so itself (`keeps_koa_mark`:
--- the Chat button, which stands in KOReader's own lookup windows, and About
--- in the file browser, a name that alone could be KOReader's). A button that
--- is no action says it with KOA_KEEP: Book Settings, Book Hub and a folder's
--- two in the file browser's long-press menu.
--- @param text string the label as shown (an action's may carry indicators)
--- @param surface string|nil "highlight" | "dictionary" | "file_browser"
--- @param features table|nil the saved features
--- @param action table|nil the action the button runs: its plain name is
---   `action.text` (nil = `text` is the name)
--- @return string
function Constants.koaLabel(text, surface, features, action)
    local mode = Constants.koaMode(surface, features)
    if mode == "none" then return text end
    if mode == "same_name" then
        local own = type(action) == "table" and action or nil
        if not (own and own.keeps_koa_mark)
                and not Constants.isKoreaderButtonName(own and own.text or text) then
            return text
        end
    end
    return text .. " (KOA)"
end

--- Format a timestamp as relative time string (e.g., "3d ago", "1m2d ago")
--- @param timestamp number Unix timestamp
--- @return string Relative time string, or empty if invalid
function Constants.formatRelativeTime(timestamp)
    if not timestamp then return "" end
    local now = os.time()
    if now - timestamp < 0 then return "" end
    local today_t = os.date("*t", now)
    today_t.hour, today_t.min, today_t.sec = 0, 0, 0
    local cached_t = os.date("*t", timestamp)
    cached_t.hour, cached_t.min, cached_t.sec = 0, 0, 0
    local days = math.floor((os.time(today_t) - os.time(cached_t)) / 86400)
    if days == 0 then
        return _("today")
    elseif days < 30 then
        return string.format(_("%dd ago"), days)
    else
        local months = math.floor(days / 30)
        local years = math.floor(days / 365)
        if years == 0 then
            local rd = days - (months * 30)
            if rd > 0 then
                return string.format(_("%dm%dd ago"), months, rd)
            else
                return string.format(_("%dm ago"), months)
            end
        else
            local rm = months - (years * 12)
            if rm > 0 then
                return string.format(_("%dy%dm ago"), years, rm)
            else
                return string.format(_("%dy ago"), years)
            end
        end
    end
end

--- Meta suffix shared by every artifact-row surface (Book Hub rows, the
--- View-Artifacts popups, the artifact-browser selector): percent ALWAYS when
--- tracked (2026-08-09 decision — position-irrelevant artifacts store 1.0 and
--- honestly cover the whole book, 100% included) + compact age.
--- @param data table|nil Cache entry data (progress_decimal, timestamp)
--- @return string|nil e.g. "65%, today" — nil when there is nothing to show
function Constants.formatArtifactMeta(data)
    if type(data) ~= "table" then return nil end
    local parts = {}
    local p = tonumber(data.progress_decimal)
    if p then
        parts[#parts + 1] = math.floor(p * 100 + 0.5) .. "%"
    end
    local rel = Constants.formatRelativeTime(data.timestamp)
    if rel ~= "" then parts[#parts + 1] = rel end
    if #parts > 0 then return table.concat(parts, ", ") end
    return nil
end

-- The buttons a reader may have on an X-Ray entry's page (B943), in the order
-- the list that picks them shows the ones not on the page. The page shows the
-- ids of features.xray_entry_buttons in the reader's order; every one of them
-- is a row of the entry's menu too, so what is not on the page is under the
-- page's More….
Constants.XRAY_ENTRY_BUTTON_IDS = { "connections", "appearances", "history", "chat", "wiki",
    "illustrate", "pictures", "highlights", "group" }
Constants.DEFAULT_XRAY_ENTRY_BUTTONS = { "connections", "appearances", "history", "chat" }

--- A reader's own list of buttons (an X-Ray entry's page, a window's row:
--- koassistant/ui/window_buttons.lua): of the stored ids the ones the list
--- knows, once each, in the reader's order; the shipped ones while the reader
--- set none. THE one reader of such a list.
--- @param known table every id the list can hold
--- @param shipped table the list as shipped
--- @param stored any the reader's list (anything but a table: none set)
--- @return table ids A list of its own
function Constants.pickedButtons(known, shipped, stored)
    if type(stored) ~= "table" then stored = shipped end
    local is_known, ids, seen = {}, {}, {}
    for _idx, id in ipairs(known) do is_known[id] = true end
    for _idx, id in ipairs(stored) do
        if is_known[id] and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    return ids
end

--- The ids of the buttons on an X-Ray entry's page, in the reader's order.
--- @param features table|nil The reader's settings
--- @return table ids A list of its own: the shipped ones while the reader set none
function Constants.xrayEntryButtons(features)
    return Constants.pickedButtons(Constants.XRAY_ENTRY_BUTTON_IDS, Constants.DEFAULT_XRAY_ENTRY_BUTTONS,
        type(features) == "table" and features.xray_entry_buttons or nil)
end

--- Whether an X-Ray entry's page also draws its connections as buttons, one
--- per name (Settings: X-Ray, Entry Page Connections). As shipped they are
--- one button that opens their list.
--- @param features table|nil The reader's settings
function Constants.xrayConnectionNames(features)
    return type(features) == "table" and features.xray_entry_connections == "names"
end

return Constants
