--[[--
Every tile a panel can hold, each written once: its name, its sign, the words
on it, what a tap does, and what a long press says and lets one change. Any of
them can stand on any panel. Which ones a panel has and in which order is the
reader's (koassistant/ui/panel_store.lua), how they are drawn is
koassistant/ui/panels.lua, the lists they are picked from are
koassistant/ui/panel_editor.lua.

A tile:

    id      what a panel's list keeps for it (panel_store.lua: the ids of tiles)
    kind    "setting", "action", "page" (a page or a chat), "panel", "koreader"
            (one of KOReader's own functions), "line"
    name    its name
    emoji   the sign before its words (Emoji Panel Icons)
    sign    function(ctx): that sign, where it depends on a value
    value   function(ctx): what it is set to; the tile then reads "Name: value"
    short   with its sign on, the tile reads the value alone
    text    function(ctx): its words, where they are neither of the two above
    needs   "book": there only while a book is open
    shown   function(ctx): false while it has nothing to show
    usable  function(ctx): false while a tap on it could change nothing (grey)
    tap     function(ctx)
    window  in place of `tap`: a tap opens a small window over the panel, shaped as
            the one of the long press: { rows = where they are not the tile's own,
            place = function(ctx, win) -> the row above its foot, bare = true: without
            the sentence }
    path    the setting it stands for, by its path in the Settings menu: a row of
            that menu for the same setting is this tile (PanelTiles.idOfSetting)
    gesture its name in KOReader's list of actions, where that has it anyway
            (koassistant/ui/gesture_targets.lua: any other gets one with its
            first gesture)
    panel_id  the panel it opens
    action  the action it runs
    run     what KOReader is given to run (koassistant/ui/koreader_functions.lua)

Its long press opens one window over the panel (PanelTiles.hold,
koassistant/ui/hold_window.lua). A button elsewhere that stands for the same
setting (the input window's and the Reply box's toolbar, the highlight menu)
has the same window (PanelTiles.window):

    about   one sentence: what it is or does. EVERY tile has one
    help    more than that, where there is more to say: a long press on its row in the
            lists a tile is picked from
    title   its name there, where the one on the tile is cut short
    layered function(ctx) -> spec: a setting a book can have its own value of
            (BookSettings' spec of it), as the window's first rows
    panel   the id of the Settings page whose short panel is its rows
            (koassistant/ui/quick_panel.lua, AskGPT:featurePanelRows)
    rows    { function(ctx, win) -> a row of buttons, or nil, ... }: what else
            can be changed or opened there
    settings  the id of its page in Settings (All Settings…; never a path)
    page    function(plugin): what that button opens, for a page elsewhere
    hold    function(ctx): in place of all that, an action's own window

A gesture does what a tap on the tile does (PanelTiles.run), with no panel on
the screen. (KOReader's own functions have theirs from KOReader.)

`ctx` is the panel that is being drawn (PanelTiles.context, then the panel's own):

    plugin, features        the plugin's instance, its settings as they are now
    ui                      KOReader's reader while a book is open, else nil
    emoji                   whether the panels show signs
    panel                   the panel's id
    close()                 closes the panel: something else opens in its place
    reopen()                shows it again (that window's own on_close)
    redraw()                both, after a value was changed
    move(entry)             shows it so that a tap picks the tile's new place
    dialog()                the panel's window

@module koassistant.ui.panel_tiles
]]

local Constants = require("koassistant.core.constants")
local PanelStore = require("koassistant.ui.panel_store")
local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local PanelTiles = {}

local function BookSettings() return require("koassistant.books.book_settings") end
local function GestureTargets() return require("koassistant.ui.gesture_targets") end
local function KOReaderFunctions() return require("koassistant.ui.koreader_functions") end

-- ── What several tiles read of the panel they stand on ──────────────────────

-- The provider and the model a request would go to now
local function target(ctx)
    if not ctx._model then
        ctx._provider = ctx.plugin:getCurrentProvider()
        ctx._model = ctx.plugin:getCurrentModel() or "default"
    end
    return ctx._provider, ctx._model
end

-- The open book's own settings, or nil
local function bookOf(ctx)
    if ctx._book == nil then ctx._book = ctx.ui and ctx.plugin:_openBookDS() or false end
    return ctx._book or nil
end

local function onOff(on) return on and _("On") or _("Off") end

-- A value the open book has of its own, said so
local function forBook(label) return label .. _(" (book)") end

-- One setting for all books, written
local function save(ctx, change)
    local plugin = ctx.plugin
    local f = plugin.settings:readSetting("features") or {}
    change(f)
    plugin.settings:saveSetting("features", f)
    plugin.settings:flush()
    return f
end

-- A list of the Settings menu's in the place of the panel, or of a window over it:
-- `done` shows that again
local function showList(ctx, title, items, done)
    require("koassistant.ui.quick_panel").list(ctx.plugin, title, items, done)
end
local function openList(ctx, title, items) showList(ctx, title, items, ctx.reopen) end

-- A tile that opens a page or runs something, in the panel's place
local function opens(run)
    return function(ctx)
        ctx.close()
        run(ctx.plugin, ctx)
    end
end

-- ── The languages ───────────────────────────────────────────────────────────

local function languageName(ctx, id) return ctx.plugin:getLanguageDisplay(id) end

-- (with none set, and none known from KOReader's own, the AI is told English)
local function primaryName(ctx)
    return languageName(ctx, ctx.plugin:getEffectivePrimaryLanguage() or "English")
end

-- The open book's own choice of a language, or nil
local function bookLanguage(ctx, key)
    local ds = bookOf(ctx)
    local own = ds and ds:readSetting(key)
    if own and own ~= "" then return own end
end

-- The language answers come in. With Answer in the Book's Language on, the open
-- book in one of Your Languages is answered in its own, and that one is named
local function answersIn(ctx)
    local BS = BookSettings()
    local own, ds, features = bookLanguage(ctx, BS.KEY_RESPONSE_LANG), bookOf(ctx), ctx.features
    if not own and ds and features.answer_in_book_language == true then
        own = BS.responseLanguageFor(nil, true, function()
            return BS.bookLanguage(ds, nil, ctx.plugin.ui)
        end, features.interaction_languages or features.user_languages)
    end
    return own and forBook(languageName(ctx, own)) or primaryName(ctx)
end

-- The one for all books that Translate writes in, and whether it follows the primary one
local function translationName(ctx)
    if require("koassistant.prompts.system_prompts").translationFollowsPrimary(ctx.features) then
        return primaryName(ctx), true
    end
    return languageName(ctx, ctx.features.translation_language), false
end

-- The language Translate writes in, and the sign of the one it follows
local function translatesInto(ctx)
    local own = bookLanguage(ctx, BookSettings().KEY_TRANSLATION_LANG)
    if own then return forBook(languageName(ctx, own)), "" end
    local name, follows = translationName(ctx)
    return name, follows and " ↵" or ""
end

-- The language the AI explains a word in, and the same sign (T: it follows the
-- translation language, not the primary one)
local function explainsIn(ctx)
    local own = bookLanguage(ctx, BookSettings().KEY_DICTIONARY_LANG)
    if own then return forBook(languageName(ctx, own)), "" end
    local lang = ctx.features.dictionary_language
    if lang == "__FOLLOW_PRIMARY__" then return primaryName(ctx), " ↵" end
    if lang == nil or lang == "" or lang == "__FOLLOW_TRANSLATION__" then return (translationName(ctx)), " ↵T" end
    return languageName(ctx, lang), ""
end

-- ── What a long press lets one change: a tile's `rows` ─────────────────────
-- `win` is the window's (HoldWindow.show): redraw, close, leave

-- One row of the Settings, as a short panel shows it. `opens`: it runs its own
-- code, which opens a list
local function setting(id, opens_list)
    return function(ctx, win)
        local QuickPanel = require("koassistant.ui.quick_panel")
        local entry = QuickPanel.entry(ctx.plugin, id)
        if not entry then return nil end
        local row = QuickPanel.buttons(ctx.plugin, entry, win.redraw)
        if opens_list then row[1].text = row[1].text .. " ▾" end
        return row
    end
end

-- The switch the tile itself stands for: On and Off side by side
local function switch(id)
    return function(ctx, win)
        local QuickPanel = require("koassistant.ui.quick_panel")
        local entry = QuickPanel.entry(ctx.plugin, id)
        return entry and QuickPanel.onOff(entry, win.redraw)
    end
end

-- "Name: value ▾": a value with a picker of its own, which comes back here
-- @param pick function(ctx, done)
local function dial(name, value, pick)
    return function(ctx, win)
        return { { text = T(_("%1: %2"), name, (value(ctx))) .. " ▾", callback = function()
            win.close()
            pick(ctx, win.redraw)
        end } }
    end
end

-- The same for a value that is picked from a list of the Settings menu's
-- @param build string the plugin's method that makes the list
local function listDial(name, value, title, build)
    return dial(name, value, function(ctx, done) showList(ctx, title, ctx.plugin[build](ctx.plugin), done) end)
end

-- Something that opens in the place of the window and of the panel.
-- `shown` = function(ctx): false while there is nothing to open
local function door(text, run, shown)
    return function(ctx, win)
        if shown and not shown(ctx) then return nil end
        return { { text = text, callback = function()
            win.leave(function() run(ctx.plugin, ctx) end)
        end } }
    end
end

-- Several of them in one row
local function doors(...)
    local all = { ... }
    return function(ctx, win)
        local row = {}
        for i, one in ipairs(all) do row[i] = one(ctx, win)[1] end
        return row
    end
end

local function bookIsOpen(ctx) return ctx.ui ~= nil end
local function bookHasResults(ctx)
    return ctx.ui ~= nil
        and #require("koassistant.artifacts.action_cache").getAvailableArtifactsWithPinned(ctx.ui.document.file) > 0
end
local function bookHasGroup(ctx) return ctx.ui ~= nil and ctx.plugin:_inBookGroup(ctx.ui.document.file) end

local keysRow = door(_("API Keys & Auth…"), function(plugin, ctx) plugin:onKOAssistantSettings("api_keys", ctx.reopen) end)

local function bookLanguagesRow(ctx, win)
    if not ctx.ui then return nil end
    return { { text = _("This Book's Languages…"), callback = function()
        win.close()
        BookSettings().showLanguageConfig({ plugin = ctx.plugin, ui = ctx.ui, on_close = win.redraw })
    end } }
end

local function providerName(ctx) return ctx.plugin:getProviderDisplayName((target(ctx))) end

-- The provider's list, and the one of its models, which another provider leads to
local function showProviders(ctx, done)
    showList(ctx, _("Provider"), ctx.plugin:buildProviderMenu(true), done)
end
local function showModels(ctx, done)
    local plugin = ctx.plugin
    local items = plugin:buildModelMenu(true)
    table.insert(items, 1, {
        text = T(_("%1: %2"), _("Provider"), plugin:getProviderDisplayName(plugin:getCurrentProvider())) .. " ▾",
        opens_dialog = true,
        callback = function() showProviders(ctx, function() showModels(ctx, done) end) end,
    })
    showList(ctx, _("Model"), items, done)
end

-- The reasoning in effect for the model in use
local function reasoningNow(ctx)
    local provider, model = target(ctx)
    return require("koassistant.request.reasoning_prefs").summaryLabel(ctx.features, provider, model)
end

-- ── The two bypasses ────────────────────────────────────────────────────────

-- @param o { id, name, title, about, kind ("highlight" | "dictionary"), key, sync, settings }
local function bypass(o)
    return {
        id = o.id, name = o.name, title = o.title, about = o.about, settings = o.settings,
        path = "features." .. o.key, gesture = "koassistant_toggle_" .. o.kind .. "_bypass",
        rows = { switch(o.key), setting(o.kind .. "_bypass_action") },
        -- the bypasses' own icon: ⚡ is Quick Answer's
        emoji = Constants.SIGNS.bypass,
        value = function(ctx)
            if not ctx.features[o.key] then return _("Off") end
            -- on while KOReader's Long-press action is "Do nothing": the tile says so
            return ctx.plugin:_longPressBlocks(o.kind) and _("On (not running)") or _("On")
        end,
        tap = function(ctx)
            local f = save(ctx, function(f) f[o.key] = not f[o.key] end)
            ctx.plugin[o.sync](ctx.plugin)
            ctx.close()
            if f[o.key] then
                ctx.plugin:warnIfLongPressBlocks(o.kind, ctx.reopen)
            else
                ctx.reopen()
            end
        end,
    }
end

-- ── What a long press on text does ──────────────────────────────────────────

-- A word or a passage as a row: what a long press on it brings up now, and the list
-- that is picked from. First what KOReader does with it, then the actions: one of
-- those runs at once, by the bypass, which picking it turns on.
-- @param o { name, title = the list's, kind = the bypass ("dictionary" | "highlight"),
--   sync, on = function(features) turns the bypass on, others = function(ctx) ->
--   { { text, now = whether it is that one without the bypass, pick = function(features) }, ... } }
local function press(o)
    local bypass_key, action_key = o.kind .. "_bypass_enabled", o.kind .. "_bypass_action"
    local function value(ctx)
        local text
        if ctx.features[bypass_key] then
            local QuickPanel = require("koassistant.ui.quick_panel")
            local entry = QuickPanel.entry(ctx.plugin, action_key)
            text = select(2, QuickPanel.words(entry.item, entry.menu_item))
        else
            for _idx, other in ipairs(o.others(ctx)) do
                if other.now then text = other.text end
            end
        end
        -- (KOReader's Long-press action is "Do nothing")
        return ctx.plugin:_longPressBlocks(o.kind) and T(_("%1 (not running)"), text) or text
    end
    return dial(o.name, value, function(ctx, done)
        local plugin, items, turned_on = ctx.plugin, {}, false
        local on = ctx.features[bypass_key] == true
        local function set(change)
            local f = save(ctx, change)
            plugin:updateConfigFromSettings()
            if (f[bypass_key] == true) ~= on then plugin[o.sync](plugin) end
        end
        for i, other in ipairs(o.others(ctx)) do
            items[i] = {
                text = other.text, radio = true, checked_func = function() return not on and other.now end,
                callback = function() set(other.pick) end,
            }
        end
        items[#items + 1] = { text = _("One of these at once, with no menu:") }
        local entry = require("koassistant.ui.quick_panel").entry(plugin, action_key)
        for _idx, action in ipairs(entry.menu_item.sub_item_table_func()) do
            items[#items + 1] = {
                text = action.text, radio = true, checked_func = function() return on and action.checked_func() end,
                callback = function()
                    turned_on = true
                    set(function(f)
                        f[action_key] = action.action_id
                        o.on(f)
                    end)
                end,
            }
        end
        showList(ctx, o.title, items, function()
            if turned_on then plugin:warnIfLongPressBlocks(o.kind, done) else done() end
        end)
    end)
end

local pressOnWord = press{
    name = _("A Word"), title = _("Long Press on a Word"), kind = "dictionary", sync = "syncDictionaryBypass",
    on = function(f) require("koassistant.core.long_press").setWordPlace(f, "ai") end,
    others = function(ctx)
        local LongPress = require("koassistant.core.long_press")
        if LongPress.wordIsPassage(LongPress.read(G_reader_settings), LongPress.switches(ctx.features)) then
            return { { text = _("Like a passage, as set in KOReader"), now = true,
                pick = function(f) f.dictionary_bypass_enabled = false end } }
        end
        local others = {}
        for i, place in ipairs({ "window", "popup" }) do
            others[i] = {
                text = LongPress.WORD_PLACES[place], now = LongPress.wordPlace(ctx.features) == place,
                pick = function(f) LongPress.setWordPlace(f, place) end,
            }
        end
        return others
    end,
}

local pressOnPassage = press{
    name = _("A Passage"), title = _("Long Press on a Passage"), kind = "highlight", sync = "syncHighlightBypass",
    on = function(f) f.highlight_bypass_enabled = true end,
    others = function()
        local LongPress = require("koassistant.core.long_press")
        local action = LongPress.read(G_reader_settings).action
        return { { text = action == "ask" and _("The highlight menu") or LongPress.actionLabel(action), now = true,
            pick = function(f) f.highlight_bypass_enabled = false end } }
    end,
}

-- Select from Page on Long-Press, by what it is for: a book's own value counts in a
-- PDF or a DjVu alone
local pressOnScan = dial(_("A Scanned Page"), function(ctx)
    local value, layer = BookSettings().resolvePageHold(bookOf(ctx), ctx.features)
    local text
    for _idx, choice in ipairs(require("koassistant.ui.page_hold").CHOICES) do
        if choice.value == value then text = choice.label end
    end
    if layer == "book" then text = forBook(text) end
    return value ~= "off" and ctx.plugin:_longPressBlocks("page") and T(_("%1 (not running)"), text) or text
end, function(ctx, done)
    BookSettings().showPageHoldPicker({ plugin = ctx.plugin,
        ui = BookSettings().isPageBased(ctx.ui) and ctx.ui or nil, on_close = done })
end)

-- ── The settings ────────────────────────────────────────────────────────────

local BY_ID, BY_PATH, BY_PANEL = {}, {}, {}

local SETTINGS = {
    {
        id = "provider", name = _("Provider"), emoji = "\u{1F517}", short = true,
        about = _("The company or server whose models answer you."),
        rows = { keysRow, setting("test_connection") },
        settings = "provider_model",
        value = providerName,
        tap = opens(function(_plugin, ctx) showProviders(ctx, ctx.reopen) end),
    },
    {
        id = "model", name = _("Model"), emoji = "\u{1F916}", short = true,
        about = _("The AI model that answers you. An action with a model of its own keeps it."),
        rows = {
            dial(_("Provider"), providerName, showProviders),
            dial(_("Reasoning"), reasoningNow, function(ctx, done) ctx.plugin:showReasoningQuickPopup(done) end),
            keysRow,
        },
        settings = "provider_model",
        value = function(ctx) return select(2, target(ctx)) end,
        tap = opens(function(_plugin, ctx) showModels(ctx, ctx.reopen) end),
    },
    {
        id = "behavior", name = _("Behavior"), emoji = "\u{1F3AD}", short = true,
        about = _("The tone and the style of the AI's answers."),
        rows = { door(_("Manage Behaviors…"), function(plugin, ctx)
            plugin:showBehaviorManager({ updateItems = ctx.reopen })
        end) },
        settings = "actions_and_prompts",
        value = function(ctx)
            local id = ctx.features.selected_behavior or "standard"
            local info = require("koassistant.prompts.system_prompts")
                .getBehaviorById(id, ctx.features.custom_behaviors or {})
            return info and info.display_name or id
        end,
        tap = opens(function(plugin, ctx) openList(ctx, _("AI Behavior"), plugin:buildBehaviorMenu()) end),
    },
    {
        -- The domain in effect for the open book, and whether the book is handled as
        -- research (its sign in place of the domain's, or a word where no signs show)
        id = "domain", name = _("Domain"),
        about = _("The field the AI answers from."),
        layered = function() return BookSettings().domainSpecs() end,
        settings = "actions_and_prompts",
        sign = function(ctx)
            return BookSettings().resolveResearch(bookOf(ctx), ctx.features) and "\u{1F52C}" or "\u{1F3DB}\u{FE0F}"
        end,
        value = function(ctx)
            local ds, features = bookOf(ctx), ctx.features
            local id, layer = BookSettings().resolveDomain(ds, features)
            local label = _("None")
            if id then
                local domain = require("koassistant.prompts.domain_loader").getDomainById(id, features.custom_domains or {})
                if domain then
                    -- the bare name: where it comes from stays in the picker's list
                    label = domain.name or domain.display_name or id
                    if layer == "book" then label = forBook(label) end
                end
            elseif layer == "book" then
                label = forBook(label)
            end
            if not ctx.emoji and BookSettings().resolveResearch(ds, features) then
                label = label .. " " .. _("(research)")
            end
            return label
        end,
        tap = opens(function(plugin, ctx) plugin:showDomainPopup(ctx.reopen) end),
    },
    {
        -- What the active model does in effect (the stance, or its own choice)
        id = "extended_thinking", name = _("Reasoning"), emoji = "\u{1F9E0}",
        path = "features.reasoning_prefs.stance",
        about = _("How long the model thinks before it answers."),
        rows = {
            setting("reasoning_stance"),
            dial(_("This Model"), function(ctx)
                local Prefs = require("koassistant.request.reasoning_prefs")
                local provider, model = target(ctx)
                local now = reasoningNow(ctx)
                return Prefs.getModelPref(ctx.features, provider, model) and now or T(_("Follow global (%1)"), now)
            end, function(ctx, done) ctx.plugin:showReasoningQuickPopup(done, nil, nil, "model") end),
        },
        settings = "reasoning_submenu",
        value = reasoningNow,
        tap = opens(function(plugin, ctx) plugin:showReasoningQuickPopup(ctx.reopen) end),
    },
    {
        -- The rule of the on/off tiles: a tap turns over the value for all books,
        -- in place; the tile shows the one in effect, "(book)" where the open book
        -- has its own; a long press has both, this book's and the one for all.
        -- A model that cannot do it is named, and the value can be set all the same.
        id = "web_search", name = _("Web Search"), emoji = "\u{1F310}",
        path = "features.enable_web_search",
        about = _("The AI looks things up on the web before it answers."),
        layered = function() return BookSettings().webSearchSpec() end,
        settings = "web_search_submenu",
        value = function(ctx)
            local ds, provider, model = bookOf(ctx), target(ctx)
            local BS = BookSettings()
            local label = onOff(BS.resolveWebSearch(ds, ctx.features, ctx.plugin:getCurrentProvider()))
            if ds and ds:readSetting(BS.KEY_WEB_SEARCH) ~= nil then label = forBook(label) end
            if not require("koassistant.request.model_constraints").supportsWebSearch(provider, model) then
                label = label .. " · " .. T(_("N/A for %1"), ctx.plugin:getProviderDisplayName(provider))
            end
            return label
        end,
        tap = function(ctx)
            local plugin = ctx.plugin
            local provider, model = target(ctx)
            save(ctx, function(f) f.enable_web_search = not f.enable_web_search end)
            plugin:updateConfigFromSettings()
            local ModelConstraints = require("koassistant.request.model_constraints")
            if not ModelConstraints.supportsWebSearch(provider, model) then
                UIManager:show(require("ui/widget/infomessage"):new{
                    text = T(_("Saved as default. %1 can't use web search. Switch to: %2."),
                        plugin:getProviderDisplayName(provider), ModelConstraints.getWebSearchProvidersLabel()),
                    timeout = 4,
                })
            else
                BookSettings().sayBookKeepsOwn(bookOf(ctx), BookSettings().KEY_WEB_SEARCH)
            end
            ctx.redraw()
        end,
    },
    {
        id = "book_tools", name = _("Text Search"), emoji = "\u{1F50D}",
        path = "features.enable_book_tools",
        about = Constants.textSearchLine(),
        layered = function() return BookSettings().textSearchSpec() end,
        settings = "text_search_submenu",
        value = function(ctx)
            local ds, provider, model = bookOf(ctx), target(ctx)
            local BS = BookSettings()
            local label = onOff((BS.resolveBookTools(ds, ctx.features)))
            if ds and ds:readSetting(BS.KEY_TOOLS) ~= nil then label = forBook(label) end
            -- (both halves of BookToolRunner.shouldUse: what the model can do, and
            -- whether its provider has an adapter)
            if not (require("koassistant.request.model_constraints").supportsCapability(provider, model, "tools")
                    and require("koassistant.api.tool_wire").hasAdapter(provider)) then
                label = label .. " · " .. T(_("N/A for %1"), model)
            end
            return label
        end,
        tap = function(ctx)
            local BS = BookSettings()
            save(ctx, function(f)
                f.enable_book_tools = not BS.resolveBookTools(nil, f)
                f.tools_posture = nil
            end)
            ctx.plugin:updateConfigFromSettings()
            BS.sayBookKeepsOwn(bookOf(ctx), BS.KEY_TOOLS)
            ctx.redraw()
        end,
    },
    {
        -- One switch with the highlight menu's button: what it says and does is
        -- BookSettings'
        id = "quick_answer", name = _("Quick Answer"), emoji = "\u{26A1}",
        path = "features.quick_answer_default",
        about = _("Short, fast answers, with reasoning and searches off."),
        layered = function() return BookSettings().quickAnswerSpec() end,
        rows = { function(ctx, win)
            return { { text = _("What It Turns Off…"), callback = function()
                win.close()
                require("koassistant.ui.dialogs").showQuickPresetEditor({ plugin = ctx.plugin, on_close = win.redraw })
            end } }
        end },
        settings = "quick_answer_preset",
        value = function(ctx) return BookSettings().quickAnswerValue(bookOf(ctx), ctx.features) end,
        tap = function(ctx)
            ctx.close()
            BookSettings().toggleQuickAnswer(ctx.plugin, bookOf(ctx))
            ctx.reopen()
        end,
    },
    {
        -- Three things of a book's can stand over the value for all books (its own
        -- choice, a Type with nothing to spoil, a finished book): the tile names which
        id = "spoiler", name = _("Spoiler Protection"), emoji = "\u{1F6E1}\u{FE0F}",
        path = "features.spoiler_free_chat",
        about = _("The AI gives nothing away beyond your page."),
        layered = function() return BookSettings().spoilerSpec() end,
        settings = "chat_settings",
        value = function(ctx)
            local posture = BookSettings().resolveSpoilerPosture(bookOf(ctx), ctx.features)
            local label = onOff(posture.protected)
            if posture.reason == "book" then return forBook(label) end
            if posture.reason == "type" then
                return T(_("%1 (Type: %2)"), label, require("koassistant.books.work_type").label(posture.type))
            end
            if posture.reason == "finished" then return label .. _(" (book finished)") end
            return label
        end,
        tap = function(ctx)
            local BS = BookSettings()
            -- (on unless it was turned off: nil counts as on)
            local f = save(ctx, function(f) f.spoiler_free_chat = f.spoiler_free_chat == false end)
            ctx.plugin:updateConfigFromSettings()
            -- The value for all books is saved either way; where something of the
            -- open book stands over it, a line says where the tap went (KOReader
            -- cuts it at about sixty letters)
            local ds = bookOf(ctx)
            local posture = BS.resolveSpoilerPosture(ds, f)
            local reason = posture.reason
            local said = reason == "type" and T(_("Changed for all other books. Type here: %1."),
                    require("koassistant.books.work_type").label(posture.type))
                or reason == "finished" and _("Changed for all other books. This one is finished.")
            if reason == "book" then
                BS.sayBookKeepsOwn(ds, BS.KEY_SPOILER_FREE)
            elseif said then
                UIManager:show(require("ui/widget/notification"):new{ text = said, timeout = 3 })
            end
            ctx.redraw()
        end,
    },
    {
        -- On or off alone; which of the two views is on is its long press's
        id = "minimal_popup", name = _("Minimal Popup"), emoji = "\u{1F4AD}",
        path = "features.minimal_popup_mode",
        about = _("Answers open in a small popup beside the text."),
        panel = "minimal_popup_settings",
        value = function(ctx) return onOff(Constants.minimalPopupMode(ctx.features) ~= "off") end,
        tap = function(ctx)
            save(ctx, function(f)
                local mode = Constants.minimalPopupMode(f)
                if mode == "off" then
                    -- the view it had before it was turned off
                    f.minimal_popup_mode = f._minimal_popup_prev_mode or Constants.DEFAULT_MINIMAL_POPUP_MODE
                else
                    f._minimal_popup_prev_mode = mode
                    f.minimal_popup_mode = "off"
                end
            end)
            ctx.plugin:updateConfigFromSettings()
            ctx.redraw()
        end,
    },
    {
        id = "long_press", name = _("Long Press on Text"), emoji = "\u{1F446}",
        about = _("What a long press on a word or a passage does."),
        rows = { pressOnWord, pressOnPassage, pressOnScan, setting("short_selection_words") },
        settings = "highlight_settings",
        window = {},
    },
    -- (the two switches behind it can still have tiles of their own)
    bypass{ id = "h_bypass", name = _("H.Bypass"), title = _("Highlight Bypass"), kind = "highlight",
        about = _("Selecting a passage runs an action at once, in place of the highlight menu."),
        key = "highlight_bypass_enabled", sync = "syncHighlightBypass", settings = "highlight_settings" },
    bypass{ id = "d_bypass", name = _("D.Bypass"), title = _("Dictionary Bypass"), kind = "dictionary",
        about = _("Holding a word runs an action at once, in place of KOReader's dictionary."),
        key = "dictionary_bypass_enabled", sync = "syncDictionaryBypass", settings = "dictionary_settings" },
    {
        id = "languages", name = _("Languages"), emoji = "\u{1F30D}",
        about = _("The languages the AI writes in."),
        rows = {
            listDial(_("Answers"), answersIn, _("Primary Language"), "quickLanguageItems"),
            listDial(_("Translations"), translatesInto, _("Translation Language"), "buildTranslationLanguageMenu"),
            listDial(_("Dictionary"), explainsIn, _("Dictionary Language"), "buildDictionaryLanguageMenu"),
            bookLanguagesRow,
        },
        settings = "ai_language_settings",
        value = answersIn,
        window = { place = doors(
            door(_("Translate Settings…"), function(plugin, ctx) plugin:onKOAssistantSettings("translate_settings", ctx.reopen) end),
            door(_("Dictionary Settings…"), function(plugin, ctx) plugin:onKOAssistantSettings("dictionary_settings", ctx.reopen) end)
        ) },
    },
    -- (each of the three can still have a tile of its own)
    {
        id = "language", name = _("Language"), emoji = "\u{1F30D}",
        about = _("The language the AI answers in."),
        rows = { setting("answer_in_book_language"), bookLanguagesRow },
        settings = "ai_language_settings",
        value = answersIn,
        tap = opens(function(plugin, ctx) openList(ctx, _("Primary Language"), plugin:quickLanguageItems()) end),
    },
    {
        id = "translation_language", name = _("Translate"), emoji = Constants.SIGNS.translate,
        about = _("The language Translate writes in, and who translates."),
        panel = "translate_settings",
        value = function(ctx)
            local name, follows = translatesInto(ctx)
            return name .. follows
        end,
        tap = opens(function(plugin, ctx) openList(ctx, _("Translation Language"), plugin:buildTranslationLanguageMenu()) end),
    },
    {
        id = "dictionary_language", name = _("Dictionary"), emoji = "\u{1F4D4}",
        about = _("The language the AI explains a word in."),
        panel = "dictionary_settings",
        value = function(ctx)
            local name, follows = explainsIn(ctx)
            return name .. follows
        end,
        tap = opens(function(plugin, ctx) openList(ctx, _("Dictionary Language"), plugin:buildDictionaryLanguageMenu()) end),
    },
    {
        -- (the id is the Book Text tile's, whose place it took)
        id = "text_extraction", name = _("Privacy & Data"), emoji = "\u{1F512}",
        about = _("What the AI may be sent."),
        rows = { setting("privacy_preset", true), setting("trusted_providers", true) },
        settings = "privacy_data",
        tap = opens(function(_plugin, ctx)
            BookSettings().showPrivacyConfig({ plugin = ctx.plugin, ui = ctx.ui, on_close = ctx.reopen, all_books = not ctx.ui })
        end),
    },
}

-- ── The pages and the chats, and the two panels ─────────────────────────────

-- The lists Browse… leads to: a tile each, whose sign, name and tap these rows are
local LISTS = {}
for i, id in ipairs({ "chat_history", "browse_notebooks", "browse_artifacts", "browse_images", "book_groups" }) do
    LISTS[i] = function(ctx, win)
        local tile = BY_ID[id]
        return { { text = PanelTiles.words(tile, ctx), callback = function()
            -- (its tap takes the panel away itself)
            win.close()
            tile.tap(ctx)
        end } }
    end
end

local PAGES = {
    -- What crosses all books
    {
        id = "browse", name = _("Browse…"), title = _("Browse"), emoji = "\u{1F5C3}\u{FE0F}",
        about = _("Lists of what you have saved."),
        window = { rows = LISTS, bare = true },
    },
    {
        -- every book's chats, with a book open too (this book's: book_chats)
        id = "chat_history", name = _("Chat History"), emoji = "\u{1F4DC}",
        title = _("Chat History (All Books)"),
        about = _("Your saved chats. A tap opens the chats of all books."),
        rows = {
            door(_("This Book's Chats"), function(plugin) plugin:onKOAssistantChatHistory() end, bookIsOpen),
            door(_("General Chats"), function(plugin) plugin:showChatHistoryForFile("__GENERAL_CHATS__") end),
            door(_("Starred Chats"), function(plugin) plugin:showChatHistory({ starred = true }) end),
        },
        tap = opens(function(plugin) plugin:showChatHistory({ all_books = true }) end),
    },
    {
        id = "browse_notebooks", name = _("Notebooks"), emoji = "\u{1F4D3}",
        about = _("The notebooks of all your books."),
        rows = { door(_("This Book's Notebook"), function(plugin) plugin:onKOAssistantNotebook() end, bookIsOpen) },
        settings = "notebooks",
        tap = opens(function(plugin) plugin:onKOAssistantBrowseNotebooks() end),
    },
    {
        id = "browse_artifacts", name = _("Artifacts"), emoji = "\u{1F4E6}",
        about = _("What the AI has made for all your books."),
        rows = {
            door(_("This Book's Artifacts"), function(plugin) plugin:viewCache() end, bookHasResults),
            door(_("Generated Images"), function(plugin) plugin:showImageBrowser() end),
        },
        tap = opens(function(plugin) plugin:onKOAssistantBrowseArtifacts() end),
    },
    {
        id = "browse_images", name = _("Generated Images"), emoji = "\u{1F5BC}\u{FE0F}",
        about = _("Every picture the AI has made for you."),
        settings = "image_generation_submenu",
        tap = opens(function(plugin) plugin:showImageBrowser() end),
    },
    {
        id = "background_tasks", name = _("Background tasks"), emoji = require("koassistant.ui.background_tasks").EMOJI,
        about = _("What runs behind the page, and what has finished there."),
        settings = "background_tasks_settings",
        shown = function() return require("koassistant.ui.background_tasks").any() end,
        -- (its name with how many there are)
        text = function() return require("koassistant.ui.background_tasks").label() end,
        tap = opens(function(plugin) plugin:showBackgroundTasks() end),
    },
    {
        id = "sync_now", name = _("Sync Now"), emoji = "\u{2601}\u{FE0F}",
        title = _("Sync Between Devices"),
        about = _("Brings your chats and saved results together with your other devices, through a folder in your cloud."),
        rows = { setting("cloud_sync_auto") },
        settings = "device_sync",
        tap = opens(function(plugin) plugin:syncNow() end),
    },
    {
        id = "book_groups", name = _("Groups"), emoji = "\u{1F5C2}\u{FE0F}",
        about = _("Your series and other groups of books."),
        rows = {
            door(_("This Book's Group"), function(plugin, ctx) plugin:openGroupHubFor(ctx.ui.document.file) end, bookHasGroup),
            door(_("New Group…"), function(plugin, ctx)
                require("koassistant.books.book_groups_ui").newGroupFlow({ plugin = plugin, ui = ctx.ui })
            end),
        },
        tap = opens(function(plugin) plugin:showBookGroupsManager() end),
    },
    {
        id = "library_actions", name = _("Library Chat/Action"), emoji = "\u{1F4DA}",
        gesture = "koassistant_library_actions",
        about = _("A chat or an action about several books."),
        tap = opens(function(plugin) plugin:openLibraryDialog() end),
    },
    {
        id = "general_chat", name = _("General Chat/Action"), emoji = "\u{1F5E8}\u{FE0F}",
        gesture = "koassistant_general_chat",
        about = _("A chat or an action about anything, without a book."),
        tap = opens(function(plugin) plugin:startGeneralChat() end),
    },
    {
        id = "continue_last_chat", name = _("Continue Last Chat"), emoji = Constants.SIGNS.continue_chat,
        gesture = "koassistant_continue_last_opened",
        about = _("Opens the chat you had open last."),
        rows = { door(_("Last Saved Chat"), function(plugin) plugin:onKOAssistantContinueLast() end) },
        tap = opens(function(plugin) plugin:onKOAssistantContinueLastOpened() end),
    },
    {
        id = "manage_actions", name = _("Manage Actions"), emoji = "\u{1F527}",
        about = _("All actions: turn them on, change them, make your own."),
        tap = opens(function(plugin) plugin:showPromptsManager() end),
    },
    {
        id = "quick_actions", name = _("Quick Actions…"), emoji = Constants.SIGNS.other_panel, needs = "book",
        kind = "panel", panel_id = "quick_actions",
        title = _("Quick Actions"),
        about = _("Your actions and pages for the book you are reading."),
        tap = opens(function(plugin) plugin:onKOAssistantQuickActions() end),
    },
    {
        id = "more_settings", name = _("More Settings…"), emoji = "\u{2699}\u{FE0F}",
        title = _("More Settings"), gesture = "koassistant_settings",
        about = _("The whole Settings menu."),
        rows = { door(_("Search Settings…"), function(plugin, ctx)
            plugin:onKOAssistantSettings("search_settings", ctx.reopen)
        end) },
        tap = opens(function(plugin) plugin:onKOAssistantSettings() end),
    },

    -- What is about the open book
    {
        -- (no sign: it stands among the actions)
        id = "translate_page", name = _("Translate Page"), needs = "book",
        gesture = "koassistant_translate_page",
        about = _("Translates the page you are on."),
        rows = { setting("translate_engine"), setting("translation_language") },
        settings = "translate_settings",
        tap = opens(function(plugin) plugin:onKOAssistantTranslatePage() end),
    },
    {
        id = "select_from_page", name = _("Select from Page"), needs = "book",
        gesture = "koassistant_select_from_page",
        about = _("Pick words or a drawing from a picture of the page."),
        panel = "select_from_page_settings",
        tap = opens(function(plugin) plugin:onKOAssistantSelectFromPage() end),
    },
    {
        id = "new_book_chat", name = _("Book Chat/Action"), emoji = "\u{1F4AC}", needs = "book",
        gesture = "koassistant_book_chat",
        about = _("A chat or an action about the book you are reading."),
        tap = opens(function(plugin) plugin:onKOAssistantBookChat() end),
    },
    {
        id = "book_chats", name = _("Chat History"), emoji = "\u{1F4DC}", needs = "book",
        title = _("Chat History (This Book)"), gesture = "koassistant_chat_history",
        about = _("Your saved chats about this book."),
        tap = opens(function(plugin) plugin:onKOAssistantChatHistory() end),
    },
    {
        id = "notebook", name = _("Notebook"), emoji = "\u{1F4D3}", needs = "book",
        about = _("What you wrote and saved about this book."),
        settings = "notebooks",
        tap = opens(function(plugin) plugin:onKOAssistantNotebook() end),
    },
    {
        id = "view_caches", name = _("View Artifacts"), emoji = "\u{1F4E6}", needs = "book",
        about = _("What the AI has made for this book."),
        shown = bookHasResults,
        -- its list stands over the panel, which closes once something is picked there
        tap = function(ctx) ctx.plugin:viewCache(ctx.dialog()) end,
    },
    {
        id = "book_group", name = _("Group Hub"), emoji = "\u{1F5C2}\u{FE0F}", needs = "book",
        about = _("The books of this book's group."),
        rows = { door(_("Group Settings…"), function(plugin, ctx)
            local groups = require("koassistant.books.book_groups").groupsFor(ctx.ui.document.file)
            require("koassistant.books.book_groups_ui").chooseGroup(groups, function(group)
                require("koassistant.books.group_settings").show({
                    group_id = group.id, plugin = plugin, ui = ctx.ui, on_close = ctx.reopen,
                })
            end)
        end) },
        shown = bookHasGroup,
        tap = opens(function(plugin, ctx) plugin:openGroupHubFor(ctx.ui.document.file) end),
    },
    {
        id = "book_overview", name = _("Book Hub"), emoji = "\u{1F4D6}", needs = "book",
        gesture = "koassistant_book_overview",
        about = _("This book on one page: results, chats, settings."),
        tap = opens(function(plugin) plugin:onKOAssistantBookOverview() end),
    },
    {
        id = "book_settings", name = _("Book Settings"), emoji = "\u{1F4D5}", needs = "book",
        about = _("What is different for this book."),
        layered = function() return BookSettings().bookSpecs() end,
        page = function(plugin) plugin:onKOAssistantBookSettings() end,
        tap = opens(function(plugin) plugin:onKOAssistantBookSettings() end),
    },
    {
        id = "ai_quick_settings", name = _("Quick Settings…"), emoji = Constants.SIGNS.other_panel,
        kind = "panel", panel_id = "quick_settings",
        title = _("Quick Settings"),
        about = _("The settings you change while reading."),
        tap = opens(function(plugin) plugin:onKOAssistantAISettings() end),
    },
}

for kind, tiles in pairs({ setting = SETTINGS, page = PAGES }) do
    for _idx, tile in ipairs(tiles) do
        tile.kind = tile.kind or kind
        BY_ID[tile.id] = tile
        if tile.path then BY_PATH[tile.path] = tile end
        if tile.panel_id then BY_PANEL[tile.panel_id] = tile end
    end
end

-- ── An action as a tile ─────────────────────────────────────────────────────

-- The marks beside the actions' names say what a tap runs with for the open
-- book: read once for a panel
local function marks(ctx)
    if ctx._marks == nil then
        ctx._marks = require("koassistant.prompts.action_service").tapIndicatorOpts(ctx.plugin, ctx.features) or false
        -- (a tile runs on the book, not on a passage of it: nothing goes along)
        if ctx._marks then ctx._marks.text_along = nil end
    end
    return ctx._marks or nil
end

local function isPlace(action_id)
    return require("koassistant.prompts.action_service").isFilePlace(action_id)
end

-- The action a kept tile is about, or nil when there is none (any more), or
-- it is turned off. One that custom_actions.lua gives no id of its own is known
-- by the name kept beside its place there: another action can have that place now
local function actionOf(plugin, entry)
    local action_id, general = PanelStore.actionOf(PanelStore.idOf(entry))
    local context, service = general and "general" or "book", plugin.action_service
    local action = service:getAction(context, action_id)
    if type(entry) == "table" and entry.name and isPlace(action_id) and not (action and action.text == entry.name) then
        action = nil
        for _idx, other in ipairs(service:getAllActions(context)) do
            if isPlace(other.id) and other.text == entry.name then action = other end
        end
    end
    if not action or action.enabled == false then return nil end
    return action, general
end

local function actionTile(plugin, entry)
    local action, general = actionOf(plugin, entry)
    if not action then return nil end
    -- (an action for a book and for no book alike: about the open one where there is one)
    local anywhere = general or Constants.contextIncludes(action.context, "general")
    local function run(variant, label, popup)
        if general or not (plugin.ui and plugin.ui.document) then
            plugin:executeGeneralAction(action.id, variant)
        else
            plugin:executeBookLevelAction(action.id, variant, label, popup)
        end
    end
    local tile_id = PanelStore.idOf(entry)
    return {
        id = tile_id, kind = "action", action = action, name = action.text or action.id,
        about = require("koassistant.ui.action_hold").about(action), help = action.description,
        needs = not anywhere and "book" or nil,
        -- (its id as a list of actions has it)
        action_tile = PanelStore.actionId(action.id, general),
        text = function(ctx)
            return require("koassistant.prompts.action_service").getActionDisplayText(action, ctx.features, marks(ctx))
        end,
        tap = opens(function() run() end),
        hold = function(ctx)
            require("koassistant.ui.action_hold").show(plugin, action, {
                surface = "panel", ctx = { panel = ctx.panel, name = PanelStore.name(ctx.features, ctx.panel), tile = tile_id },
                on_change = ctx.redraw,
                move = function()
                    ctx.close()
                    ctx.move(entry)
                end,
                -- Run once with…
                run = function(variant, label, popup)
                    ctx.close()
                    run(variant, label, popup)
                end,
            })
        end,
    }
end

-- ── A panel of the reader's own as a tile ───────────────────────────────────

local function panelTile(plugin, panel_id)
    local name = PanelStore.name(plugin.settings:readSetting("features") or {}, panel_id)
    if not name then return nil end
    return {
        id = PanelStore.panelId(panel_id), kind = "panel", panel_id = panel_id,
        name = name .. "…", title = name, emoji = Constants.SIGNS.other_panel,
        about = _("A panel of your own."),
        tap = opens(function() plugin:onKOAssistantPanel(panel_id) end),
    }
end

-- ── One of KOReader's own functions as a tile ───────────────────────────────

-- KOReader's list of them, read once for each drawing of the panel
local function functionOf(ctx, function_id)
    ctx._functions = ctx._functions or KOReaderFunctions().list()
    return ctx._functions.by_id[function_id]
end

-- The same function with another value, in the place of this tile
local function anotherValue(entry)
    local function_id, now = next(entry.run)
    return function(ctx, win)
        local one = functionOf(ctx, function_id)
        if not (one and (one.values or one.askNumber)) then return nil end
        local function set(value)
            PanelStore.change(ctx.plugin.settings, function(f)
                PanelStore.swap(f, ctx.panel, entry.id, PanelStore.functionEntry(function_id, value))
            end)
        end
        return { { text = _("Another Value…"), callback = function()
            if one.askNumber then
                -- (KOReader's box stands over this window, which is still there at its Cancel)
                return one.askNumber(now, function(value)
                    set(value)
                    win.leave(ctx.reopen)
                end)
            end
            win.leave(function()
                local items = {}
                for i, choice in ipairs(one.values()) do
                    items[i] = {
                        text = choice.name, radio = true,
                        checked_func = function()
                            return PanelStore.functionEntry(function_id, choice.value).id == entry.id
                        end,
                        callback = function() set(choice.value) end,
                    }
                end
                openList(ctx, one.name, items)
            end)
        end } }
    end
end

local function koreaderTile(entry)
    local run = type(entry) == "table" and entry.run
    local name = run and KOReaderFunctions().nameOf(run)
    if not name then return nil end
    local function_id = next(run)
    return {
        id = entry.id, kind = "koreader", run = run, name = name,
        about = _("One of KOReader's functions, or another plugin's."),
        shown = function(ctx)
            local one = functionOf(ctx, function_id)
            return one ~= nil and KOReaderFunctions().fits(one, ctx.ui)
        end,
        rows = { anotherValue(entry) },
        tap = opens(function(plugin)
            if KOReaderFunctions().run(run, plugin.ui) then return end
            UIManager:show(require("ui/widget/infomessage"):new{
                text = _("KOReader's own functions work over a book or the file browser. Close this page first."),
            })
        end),
    }
end

-- ── A row of the Settings menu as a tile ────────────────────────────────────

-- The rows that are a value: a switch, a list to pick from, a number
local VALUES = { toggle = true, radio = true, dropdown = true, spinner = true }

local function schema() return require("koassistant.ui.settings_schema") end

-- A page's or a row's name in the Settings menu, without the value it shows there
-- ("Chapter Quiz: Off", "Text Extraction (book text: Ask)")
local function nameOf(plugin, item)
    if item.text then return item.text end
    local text = item.text_func and item.text_func(plugin) or ""
    return ((text:match("^(.-): ") or text):gsub(" %([^)]*$", ""))
end

-- Of every such row: the page it is on, the heading it stands under there, and for
-- each setting the first row that is it (some stand on two pages); which settings
-- have one name. Read once: the menu's rows are the same as long as KOReader runs
local rows_read
local function settingsRows(plugin)
    if rows_read then return rows_read end
    local read = { page = {}, heading = {}, first = {}, named = {} }
    local function walk(page)
        local heading
        for _idx, item in ipairs(page.items) do
            if item.type == "header" then
                heading = item.text
            elseif VALUES[item.type] then
                local path, name = item.path or item.id, item.quick_text or nameOf(plugin, item)
                read.page[item.id], read.heading[item.id] = page, heading
                if not read.first[path] then
                    read.first[path] = item.id
                    read.named[name] = read.named[name] or {}
                    table.insert(read.named[name], item.id)
                end
            elseif item.items then
                walk(item)
            end
        end
    end
    walk(schema())
    rows_read = read
    return read
end

-- What tells a setting from another one of its name: the page it is on (several
-- have a "Note Content"; a page with a long name has a shorter one for this, its
-- `quick_text`), or the heading it stands under where one page has both ("(KOA)
-- Mark"). Nil where the name is its own
local function placeOf(plugin, item)
    local read = settingsRows(plugin)
    local page, others = read.page[item.id], read.named[item.quick_text or nameOf(plugin, item)] or {}
    if #others < 2 then return nil end
    for _idx, id in ipairs(others) do
        if id ~= item.id and read.page[id] == page then return read.heading[item.id] end
    end
    return page.quick_text or nameOf(plugin, page)
end

-- The switch that has to be turned over first, in words, or nil
local function neededFirst(plugin, item)
    local needs = item.depends_on
    for _idx, need in ipairs(type(needs) == "table" and (needs[1] and needs or { needs }) or {}) do
        local other = schema():getItemById(need.id)
        if other then
            local now = require("koassistant.ui.settings_manager"):getSettingValue(plugin, other.path or other.id)
            if now == nil then now = other.default end
            if now ~= need.value then
                return T(need.value == false and _("Turn off %1 first.") or _("Turn on %1 first."), nameOf(plugin, other))
            end
        end
    end
end

local function settingTile(plugin, item_id)
    local item = schema():getItemById(item_id)
    if not (item and VALUES[item.type]) then return nil end
    local QuickPanel = require("koassistant.ui.quick_panel")
    -- (nil while the menu does not show the row)
    local entry = QuickPanel.entry(plugin, item_id)
    local page = settingsRows(plugin).page[item_id]
    local name, value = item.quick_text or nameOf(plugin, item), nil
    if entry then name, value = QuickPanel.words(item, entry.menu_item) end
    local place = placeOf(plugin, item)
    -- (some names say it already: "Enable Streaming", under Streaming)
    if place and not name:find(place, 1, true) then name = T(_("%1 (%2)"), name, place) end
    local help = entry and entry.menu_item.help_text or item.help_text or item.info_text
    local about = type(help) == "string" and require("koassistant.xray.xray_card").firstSentence(help) or nil
    local usable = not entry or entry.menu_item.enabled_func() ~= false
    local first = not usable and neededFirst(plugin, item)
    local is_switch = item.type == "toggle"
    local is_list = entry and entry.menu_item.sub_item_table ~= nil
    return {
        id = PanelStore.settingId(item_id), kind = "setting", name = name,
        help = type(help) == "string" and help or nil,
        about = first and (about and about .. "\n" .. first or first) or about
            or T(_("On the Settings page \"%1\"."), nameOf(plugin, page)),
        shown = item.visible_func and function() return entry ~= nil end or nil,
        usable = function() return usable end,
        value = function() return value end,
        rows = { is_switch and switch(item_id) or setting(item_id) },
        -- (a row of the menu's first page: "top", which is no page's id, opens that one)
        settings = page.id or "top",
        tap = function(ctx)
            -- a list opens in the panel's place, a number over it
            if is_list then ctx.close() end
            QuickPanel.run(plugin, entry, is_list and ctx.reopen or ctx.redraw)
        end,
    }
end

--- The id of the tile a row of the Settings menu has: one of ours that stands
--- for the same setting, else its own.
-- @param item the schema's row
-- @return string|nil nil for a row that is no value (a page, something to open)
function PanelTiles.idOfSetting(plugin, item)
    if not VALUES[item.type] then return nil end
    local path = item.path or item.id
    return BY_PATH[path] and BY_PATH[path].id or PanelStore.settingId(settingsRows(plugin).first[path])
end

-- ── What a panel asks ───────────────────────────────────────────────────────

--- What every tile reads: the plugin, its settings as they are now, the open
--- book. The panel that is drawn adds its own (panels.lua).
-- @param panel_id string|nil the panel
function PanelTiles.context(plugin, panel_id)
    local features = plugin.settings:readSetting("features") or {}
    return {
        plugin = plugin, features = features, panel = panel_id,
        ui = plugin.ui and plugin.ui.document and plugin.ui or nil,
        emoji = features.enable_emoji_panel_icons == true,
    }
end

--- The tile a panel's list keeps, or nil when there is none (any more).
-- @param entry a tile's id, or the table that is kept for it
function PanelTiles.get(plugin, entry)
    local id = PanelStore.idOf(entry)
    if PanelStore.isLine(id) then return { id = id, kind = "line", name = "──────" } end
    if PanelStore.actionOf(id) then return actionTile(plugin, entry) end
    local item_id = PanelStore.settingOf(id)
    if item_id then return settingTile(plugin, item_id) end
    local panel_id = PanelStore.panelOf(id)
    if panel_id then return panelTile(plugin, panel_id) end
    if PanelStore.isFunction(id) then return koreaderTile(entry) end
    return BY_ID[id]
end

--- What a panel's list keeps for a tile: its id, beside the place of an action
--- in custom_actions.lua its name, and beside a function of KOReader's what it is
--- run with.
function PanelTiles.kept(tile)
    if tile.run then return { id = tile.id, run = tile.run } end
    local action_id = PanelStore.actionOf(tile.id)
    return action_id and isPlace(action_id) and { id = tile.id, name = tile.name } or tile.id
end

--- The tiles of a panel by what a list of tiles calls them: { [that] = the id
--- the panel keeps }. The two differ for an action of custom_actions.lua that
--- stands at another place there by now.
function PanelTiles.on(plugin, panel_id)
    local on = {}
    for _idx, entry in ipairs(PanelStore.tiles(plugin.settings:readSetting("features") or {}, panel_id)) do
        local tile = type(entry) == "table" and PanelTiles.get(plugin, entry)
        on[tile and tile.action_tile or PanelStore.idOf(entry)] = PanelStore.idOf(entry)
    end
    return on
end

--- Puts a tile on a panel, last, or takes it off where it is there.
-- @param tile one of `groups` or `settingsPage`, or its { id, name } alone
function PanelTiles.toggle(plugin, panel_id, tile)
    local on = PanelTiles.on(plugin, panel_id)[tile.action_tile or tile.id]
    PanelStore.change(plugin.settings, function(features)
        if on then PanelStore.take(features, panel_id, on)
        else PanelStore.put(features, panel_id, PanelTiles.kept(tile)) end
    end)
end

--- Whether a panel shows the tile now.
function PanelTiles.isShown(tile, ctx)
    if tile.needs == "book" and not ctx.ui then return false end
    return tile.shown == nil or tile.shown(ctx) == true
end

--- Whether a tap on it can change something now.
function PanelTiles.isUsable(tile, ctx) return tile.usable == nil or tile.usable(ctx) == true end

--- The words on a tile, its sign before them where the panels show signs.
function PanelTiles.words(tile, ctx)
    local text
    if tile.text then
        text = tile.text(ctx)
    elseif tile.value then
        local value = tile.value(ctx)
        text = tile.short and ctx.emoji and value or T(_("%1: %2"), tile.name, value)
    else
        text = tile.name
    end
    local sign = tile.sign and tile.sign(ctx) or tile.emoji
    return sign and Constants.getEmojiText(sign, text, ctx.emoji) or text
end

--- What a tap on a tile does, with no panel on the screen: its gesture. A value
--- it changes is said in a short notice, where the panel would show it.
-- @param tile_id its id, or the table that is kept for it
-- @return true
function PanelTiles.run(plugin, tile_id)
    plugin:ensureInitialized()
    local tile, ctx = PanelTiles.get(plugin, tile_id), PanelTiles.context(plugin)
    local function say(text)
        UIManager:show(require("ui/widget/infomessage"):new{ text = text })
        return true
    end
    if not tile then return say(_("What this gesture opened no longer exists.")) end
    if tile.needs == "book" and not ctx.ui then return say(_("Please open a book first")) end
    if tile.kind == "setting" and not (PanelTiles.isShown(tile, ctx) and PanelTiles.isUsable(tile, ctx)) then
        return say(T(_("%1 cannot be changed now."), tile.name) .. "\n\n" .. tile.about)
    end
    -- (the notice has no signs, so it names what it is about)
    local function words(of)
        local now = PanelTiles.context(plugin)
        now.emoji = false
        return PanelTiles.words(of, now)
    end
    local before = words(tile)
    local function changed()
        local now = PanelTiles.get(plugin, tile_id)
        local text = now and words(now)
        if text and text ~= before then
            before = text
            UIManager:show(require("ui/widget/notification"):new{ text = text })
        end
    end
    ctx.close, ctx.dialog = function() end, function() end
    ctx.reopen, ctx.redraw = changed, changed
    tile.tap(ctx)
    return true
end

-- A tile's window, over the panel, which is drawn again once something was changed:
-- the one of its long press, or the one a tap opens
-- @param o { rows, place = function(win)|nil, and what else the long press has: about,
--   layered, gesture; name = another than the tile's, on_close = in place of drawing
--   the panel again }
local function showWindow(tile, ctx, o)
    local plugin = ctx.plugin
    require("koassistant.ui.hold_window").show{
        plugin = plugin,
        name = o.name or tile.title or tile.name,
        about = o.about, layered = o.layered, gesture = o.gesture,
        rows = function(win)
            -- (what the panel has read by now may be what was changed)
            ctx.features = plugin.settings:readSetting("features") or {}
            ctx._provider, ctx._model, ctx._book = nil, nil, nil
            local rows = tile.panel and require("koassistant.ui.quick_panel").rows(plugin, tile.panel, win,
                plugin:featurePanelRows(tile.panel)) or {}
            for _idx, row in ipairs(o.rows or {}) do rows[#rows + 1] = row(ctx, win) end
            return rows
        end,
        place = o.place,
        settings = tile.panel or tile.settings,
        page = tile.page and function() tile.page(plugin) end or nil,
        leave = ctx.close, back = ctx.reopen,
        on_close = o.on_close or function(changed) if changed then ctx.redraw() end end,
    }
end

for _idx, tile in pairs(BY_ID) do
    local window = tile.window
    if window then
        tile.tap = function(ctx)
            showWindow(tile, ctx, {
                about = not window.bare and tile.about or nil, rows = window.rows or tile.rows,
                place = window.place and function(win) return window.place(ctx, win) end or nil,
            })
        end
    end
end

--- A long press on a tile: an action's own window, or the one every other tile
--- has.
function PanelTiles.hold(tile, ctx)
    if tile.hold then return tile.hold(ctx) end
    local plugin = ctx.plugin
    showWindow(tile, ctx, {
        about = tile.about,
        layered = tile.layered and { spec = tile.layered(ctx), opts = { plugin = plugin, ui = ctx.ui } },
        rows = tile.rows,
        place = function(win)
            return {
                { text = _("Move"), callback = function()
                    win.leave(function() ctx.move(tile.id) end)
                end },
                { text = _("Remove from Panel"), callback = function()
                    win.leave(function()
                        PanelStore.change(plugin.settings, function(f) PanelStore.take(f, ctx.panel, tile.id) end)
                        ctx.reopen()
                        UIManager:show(require("ui/widget/notification"):new{
                            text = T(_("Removed from %1"), PanelStore.name(ctx.features, ctx.panel)),
                        })
                    end)
                end },
            }
        end,
        gesture = GestureTargets().offered() and GestureTargets().forTile(plugin, tile) or nil,
    })
end

--- The window of a tile for a button that is no tile and stands for the same setting:
--- the tile's words, values and page, with what the button's own place gives.
-- @param tile string the tile's id, or a table with what the window needs of one (name,
--   about, layered, rows, settings), for a button no tile stands for
-- @param o table
--   name, about  in the place of the tile's
--   line     string|nil under the sentence: what a tap on the button does, or why it
--            shows what it shows
--   values   table|nil the opts of what a book can have its own value of (plugin, ui,
--            document_path, on_pick: BookSettings.layeredRows); nil = the open book's
--   place    function(win)|nil the row about the button itself
--   on_close function(changed) runs once, when the reader closes it
--   back     function() runs once the settings behind All Settings… are closed
function PanelTiles.window(plugin, tile, o)
    if type(tile) == "string" then tile = BY_ID[tile] end
    local ctx = PanelTiles.context(plugin)
    local function nothing() end
    ctx.close, ctx.dialog, ctx.redraw = nothing, nothing, nothing
    ctx.reopen = o.back or nothing
    local about = o.about or tile.about
    showWindow(tile, ctx, {
        name = o.name, about = o.line and about .. "\n" .. o.line or about,
        layered = tile.layered and { spec = tile.layered(ctx), opts = o.values or { plugin = plugin, ui = ctx.ui } },
        rows = tile.rows, place = o.place, on_close = o.on_close,
    })
end

--- The sentence of the tile whose long press is a Settings page's short panel,
--- for that panel's other doors (AskGPT:showFeaturePanel).
function PanelTiles.aboutScreen(screen_id)
    for _idx, tiles in ipairs({ SETTINGS, PAGES }) do
        for _j, tile in ipairs(tiles) do
            if tile.panel == screen_id then return tile.about end
        end
    end
end

-- ── What can be put on a panel ──────────────────────────────────────────────

--- A tile's name in a list: whole, where the one on the tile is cut short.
function PanelTiles.nameOf(tile) return tile.title or tile.name end

--- What kind of tile it is, in a word.
function PanelTiles.kindOf(tile)
    if tile.kind == "koreader" then return "KOReader" end
    -- (some are there only while there is something to open)
    if tile.shown then return _("comes and goes") end
    if tile.kind == "setting" then return _("setting") end
    if tile.kind == "action" then return _("action") end
    if tile.kind == "page" then return _("page") end
    if tile.kind == "panel" then return _("panel") end
    return _("line")
end

--- The tiles there are, by what they are, for the lists one is picked from.
-- @param kind "setting" (those with a tile of our own) | "page" | "panel" | "action"
-- @param panel_id the panel they are picked for: it is no tile of its own
-- @return table { { heading = string|nil, tiles }, ... }
function PanelTiles.groups(plugin, kind, panel_id)
    if kind == "action" then
        -- What a tap on a tile can start: an action about the open book, or about
        -- nothing. (A highlight action needs a passage, a library action the books
        -- that are picked first, in Library Chat/Action)
        local groups = {}
        for _idx, group in ipairs({ { "book", _("About the open book") }, { "general", _("General") } }) do
            local context, tiles = group[1], {}
            for _j, action in ipairs(plugin.action_service:getAllActions(context)) do
                -- (one for both stands under the book's)
                if context == "book" or not Constants.contextIncludes(action.context, "book") then
                    tiles[#tiles + 1] = actionTile(plugin, PanelStore.actionId(action.id, context == "general"))
                end
            end
            if #tiles > 0 then groups[#groups + 1] = { heading = group[2], tiles = tiles } end
        end
        return groups
    end
    local tiles = {}
    if kind == "panel" then
        for _idx, panel in ipairs(PanelStore.all(plugin.settings:readSetting("features") or {})) do
            if panel.id ~= panel_id then tiles[#tiles + 1] = BY_PANEL[panel.id] or panelTile(plugin, panel.id) end
        end
    else
        for _idx, tile in ipairs(kind == "setting" and SETTINGS or PAGES) do
            if tile.kind == kind then tiles[#tiles + 1] = tile end
        end
    end
    return { { tiles = tiles } }
end

--- One page of the Settings menu, for the list of all settings: its values and
--- the pages inside it that have some, in the menu's order and under its headings.
-- @param page the schema's row of that page; nil: the menu's first page
-- @return table { name, rows = { { tile } | { name, holds = the names of what is there, page }
--   | { heading }, ... } }
function PanelTiles.settingsPage(plugin, page)
    local rows = {}
    local heading
    -- (a heading comes with the first row under it)
    local function add(row)
        if heading then rows[#rows + 1] = { heading = heading } end
        heading, rows[#rows + 1] = nil, row
    end
    local function names(of, into)
        for _idx, item in ipairs(of.items) do
            if VALUES[item.type] then into[#into + 1] = nameOf(plugin, item)
            elseif item.items then names(item, into) end
        end
        return into
    end
    for _idx, item in ipairs((page or schema()).items) do
        if item.type == "header" then
            heading = item.text
        elseif VALUES[item.type] then
            local tile = PanelTiles.get(plugin, PanelTiles.idOfSetting(plugin, item))
            -- (a row the menu does not show now is not offered)
            if tile and not (tile.shown and not tile.shown()) then add({ tile = tile }) end
        elseif item.items and not (item.visible_func and not item.visible_func(plugin)) then
            local holds = names(item, {})
            if #holds > 0 then
                add({ name = nameOf(plugin, item), holds = table.concat(holds, ", "), page = item })
            end
        end
    end
    return { name = page and nameOf(plugin, page), rows = rows }
end

return PanelTiles
