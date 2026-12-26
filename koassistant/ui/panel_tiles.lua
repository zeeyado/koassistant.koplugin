--[[--
Every tile a panel can hold (Quick Settings, Quick Actions), each written
once: its name, its sign, the words on it, what a tap does, and what a long
press says and lets one change. Which tiles a panel shows and in which order is
the panel's own (koassistant/ui/panels.lua).

A tile:

    id      what a panel's list keeps for it
    name    its name
    emoji   the sign before its words (Emoji Panel Icons)
    sign    function(ctx): that sign, where it depends on a value
    value   function(ctx): what it is set to; the tile then reads "Name: value"
    short   with its sign on, the tile reads the value alone
    text    function(ctx): its words, where they are neither of the two above
    needs   "book": there only while a book is open
    shown   function(ctx): false while it has nothing to show
    tap     function(ctx)

Its long press opens one window over the panel (PanelTiles.hold,
koassistant/ui/hold_window.lua):

    about   one sentence: what it is or does. EVERY tile has one
    title   its name there, where the one on the tile is cut short
    layered function(ctx) -> spec: a setting a book can have its own value of
            (BookSettings' spec of it), as the window's first rows
    panel   the id of the Settings page whose short panel is its rows
            (koassistant/ui/quick_panel.lua, AskGPT:featurePanelRows)
    rows    { function(ctx, win) -> a row of buttons, or nil, ... }: what else
            can be changed or opened there
    settings  the id of its page in Settings (All Settings…; never a path)
    page    function(ctx) -> { text, open }: that button, for a page elsewhere
    hold    function(ctx): in place of all that, an action's own window

`ctx` is the panel that is being drawn:

    plugin, features        the plugin's instance, its settings as they are now
    ui                      KOReader's reader while a book is open, else nil
    emoji                   whether the panels show signs
    close()                 closes the panel: something else opens in its place
    reopen()                shows it again (that window's own on_close)
    redraw()                both, after a value was changed
    dialog()                the panel's window

An action is a tile too: its id in a list is "action:<the action's id>".

@module koassistant.ui.panel_tiles
]]

local Constants = require("koassistant.core.constants")
local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local PanelTiles = {}

local function BookSettings() return require("koassistant.books.book_settings") end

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

-- Closes the panel and opens a list of the Settings menu's in its place
local function openList(ctx, title, items)
    ctx.plugin:showQuickSettingsPopup(title, items, true, ctx.reopen)
end

-- A tile that opens a page or runs something, in the panel's place
local function opens(run)
    return function(ctx)
        ctx.close()
        run(ctx.plugin, ctx)
    end
end

-- ── The languages ───────────────────────────────────────────────────────────

local function languageName(ctx, id) return ctx.plugin:getLanguageDisplay(id) end

local function primaryName(ctx)
    local id = ctx.plugin:getEffectivePrimaryLanguage()
    return id and languageName(ctx, id) or _("Default")
end

-- The open book's own choice of a language, or nil
local function bookLanguage(ctx, key)
    local ds = bookOf(ctx)
    local own = ds and ds:readSetting(key)
    if own and own ~= "" then return own end
end

-- The translation language's name, and whether it follows the primary one
local function translationName(ctx)
    local lang = ctx.features.translation_language
    if lang == nil or lang == "" or lang == "__PRIMARY__" then return primaryName(ctx), true end
    return languageName(ctx, lang), false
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
        return { { text = T(_("%1: %2"), name, value(ctx)) .. " ▾", callback = function()
            win.close()
            pick(ctx, win.redraw)
        end } }
    end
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

local function bookIsOpen(ctx) return ctx.ui ~= nil end
local function bookHasResults(ctx)
    return ctx.ui ~= nil
        and #require("koassistant.artifacts.action_cache").getAvailableArtifactsWithPinned(ctx.ui.document.file) > 0
end
local function bookHasGroup(ctx) return ctx.ui ~= nil and ctx.plugin:_inBookGroup(ctx.ui.document.file) end

local keysRow = door(_("API Keys & Auth…"), function(plugin, ctx) plugin:onKOAssistantSettings("api_keys", ctx.reopen) end)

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
        rows = { switch(o.key), setting(o.kind .. "_bypass_action") },
        -- the bypasses' own icon: ⚡ is Quick Answer's
        emoji = Constants.SIGNS.bypass,
        value = function(ctx)
            if not ctx.features[o.key] then return _("OFF") end
            -- on while KOReader's Long-press action is "Do nothing": the tile says so
            return ctx.plugin:_longPressBlocks(o.kind) and _("ON (not running)") or _("ON")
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

-- ── The tiles ───────────────────────────────────────────────────────────────

local TILES = {
    -- Settings
    {
        id = "provider", name = _("Provider"), emoji = "\u{1F517}", short = true,
        about = _("The company or server whose models answer you."),
        rows = { keysRow, setting("test_connection") },
        settings = "provider_model",
        value = function(ctx) return ctx.plugin:getProviderDisplayName((target(ctx))) end,
        tap = opens(function(plugin, ctx) openList(ctx, _("Provider"), plugin:buildProviderMenu(true)) end),
    },
    {
        id = "model", name = _("Model"), emoji = "\u{1F916}", short = true,
        about = _("The AI model that answers you. An action with a model of its own keeps it."),
        rows = {
            dial(_("Provider"), function(ctx) return ctx.plugin:getProviderDisplayName((target(ctx))) end,
                function(ctx, done)
                    ctx.plugin:showQuickSettingsPopup(_("Provider"), ctx.plugin:buildProviderMenu(true), true, done)
                end),
            dial(_("Reasoning"), reasoningNow, function(ctx, done) ctx.plugin:showReasoningQuickPopup(done) end),
            keysRow,
        },
        settings = "provider_model",
        value = function(ctx) return select(2, target(ctx)) end,
        tap = opens(function(plugin, ctx) openList(ctx, _("Model"), plugin:buildModelMenu(true)) end),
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
        about = Constants.textSearchLine(),
        layered = function() return BookSettings().textSearchSpec() end,
        settings = "text_search_submenu",
        value = function(ctx)
            local ds, provider, model = bookOf(ctx), target(ctx)
            local BS = BookSettings()
            local label = onOff(BS.resolveBookTools(ds, ctx.features))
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
        about = _("Short, fast answers, with reasoning and searches off."),
        layered = function() return BookSettings().quickAnswerSpec() end,
        rows = { function(ctx, win)
            return { { text = _("What It Turns Off…"), callback = function()
                win.close()
                require("koassistant.ui.dialogs").showQuickPresetEditor({ plugin = ctx.plugin, on_close = win.redraw })
            end } }
        end },
        settings = "quick_answer_preset",
        text = function(ctx) return BookSettings().quickAnswerLabel(bookOf(ctx), ctx.features) end,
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
    bypass{ id = "h_bypass", name = _("H.Bypass"), title = _("Highlight Bypass"), kind = "highlight",
        about = _("Selecting a passage runs an action at once, in place of the highlight menu."),
        key = "highlight_bypass_enabled", sync = "syncHighlightBypass", settings = "highlight_settings" },
    bypass{ id = "d_bypass", name = _("D.Bypass"), title = _("Dictionary Bypass"), kind = "dictionary",
        about = _("Holding a word runs an action at once, in place of KOReader's dictionary."),
        key = "dictionary_bypass_enabled", sync = "syncDictionaryBypass", settings = "dictionary_settings" },
    {
        id = "language", name = _("Language"), emoji = "\u{1F30D}",
        about = _("The language the AI answers in."),
        rows = {
            setting("answer_in_book_language"),
            function(ctx, win)
                if not ctx.ui then return nil end
                return { { text = _("This Book's Languages…"), callback = function()
                    win.close()
                    BookSettings().showLanguageConfig({ plugin = ctx.plugin, ui = ctx.ui, on_close = win.redraw })
                end } }
            end,
        },
        settings = "ai_language_settings",
        value = function(ctx)
            local BS = BookSettings()
            local own, ds, features = bookLanguage(ctx, BS.KEY_RESPONSE_LANG), bookOf(ctx), ctx.features
            -- With Answer in the Book's Language on, the open book in one of Your
            -- Languages is answered in its own, and the tile names that one
            if not own and ds and features.answer_in_book_language == true then
                own = BS.responseLanguageFor(nil, true, function()
                    return BS.bookLanguage(ds, nil, ctx.plugin.ui)
                end, features.interaction_languages or features.user_languages)
            end
            return own and forBook(languageName(ctx, own)) or primaryName(ctx)
        end,
        tap = opens(function(plugin, ctx) openList(ctx, _("Primary Language"), plugin:quickLanguageItems()) end),
    },
    {
        id = "translation_language", name = _("Translate"), emoji = Constants.SIGNS.translate,
        about = _("The language Translate writes in, and who translates."),
        panel = "translate_settings",
        value = function(ctx)
            local own = bookLanguage(ctx, BookSettings().KEY_TRANSLATION_LANG)
            if own then return forBook(languageName(ctx, own)) end
            local name, follows = translationName(ctx)
            return follows and name .. " ↵" or name
        end,
        tap = opens(function(plugin, ctx) openList(ctx, _("Translation Language"), plugin:buildTranslationLanguageMenu()) end),
    },
    {
        id = "dictionary_language", name = _("Dictionary"), emoji = "\u{1F4D4}",
        about = _("The language the AI explains a word in."),
        panel = "dictionary_settings",
        value = function(ctx)
            local own = bookLanguage(ctx, BookSettings().KEY_DICTIONARY_LANG)
            if own then return forBook(languageName(ctx, own)) end
            local lang = ctx.features.dictionary_language
            if lang == "__FOLLOW_PRIMARY__" then return primaryName(ctx) .. " ↵" end
            -- (T: it follows the translation language, not the primary one)
            if lang == nil or lang == "" or lang == "__FOLLOW_TRANSLATION__" then return (translationName(ctx)) .. " ↵T" end
            return languageName(ctx, lang)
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

    -- What crosses all books
    {
        -- every book's chats, with a book open too (this book's: book_chats)
        id = "chat_history", name = _("Chat History"), emoji = "\u{1F4DC}",
        about = _("Your saved chats. A tap opens the chats of all books."),
        rows = {
            door(_("This Book's Chats"), function(plugin) plugin:onKOAssistantChatHistory() end, bookIsOpen),
            door(_("General Chats"), function(plugin) plugin:showChatHistoryForFile("__GENERAL_CHATS__") end),
            door(_("Starred Chats"), function(plugin) plugin:showChatHistory({ starred = true }) end),
        },
        tap = opens(function(plugin) plugin:showChatHistory({ all_books = true }) end),
    },
    {
        id = "browse_notebooks", name = _("Browse Notebooks"), emoji = "\u{1F4D3}",
        about = _("The notebooks of all your books."),
        rows = { door(_("This Book's Notebook"), function(plugin) plugin:onKOAssistantNotebook() end, bookIsOpen) },
        settings = "notebooks",
        tap = opens(function(plugin) plugin:onKOAssistantBrowseNotebooks() end),
    },
    {
        id = "browse_artifacts", name = _("Browse Artifacts"), emoji = "\u{1F4E6}",
        about = _("What the AI has made for all your books."),
        rows = {
            door(_("This Book's Artifacts"), function(plugin) plugin:viewCache() end, bookHasResults),
            door(_("Generated Images"), function(plugin) plugin:showImageBrowser() end),
        },
        tap = opens(function(plugin) plugin:onKOAssistantBrowseArtifacts() end),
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
        about = _("A chat or an action about several books."),
        tap = opens(function(plugin) plugin:openLibraryDialog() end),
    },
    {
        id = "general_chat", name = _("General Chat/Action"), emoji = "\u{1F5E8}\u{FE0F}",
        about = _("A chat or an action about anything, without a book."),
        tap = opens(function(plugin) plugin:startGeneralChat() end),
    },
    {
        id = "continue_last_chat", name = _("Continue Last Chat"), emoji = Constants.SIGNS.continue_chat,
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
        id = "quick_actions", name = _("Quick Actions..."), emoji = Constants.SIGNS.other_panel, needs = "book",
        title = _("Quick Actions"),
        about = _("Your actions and pages for the book you are reading."),
        tap = opens(function(plugin) plugin:onKOAssistantQuickActions() end),
    },
    {
        id = "more_settings", name = _("More Settings..."), emoji = "\u{2699}\u{FE0F}",
        title = _("More Settings"),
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
        about = _("Translates the page you are on."),
        rows = { setting("translate_engine"), setting("translation_language") },
        settings = "translate_settings",
        tap = opens(function(plugin) plugin:onKOAssistantTranslatePage() end),
    },
    {
        id = "select_from_page", name = _("Select from Page"), needs = "book",
        about = _("Pick words or a drawing from a picture of the page."),
        panel = "select_from_page_settings",
        tap = opens(function(plugin) plugin:onKOAssistantSelectFromPage() end),
    },
    {
        id = "new_book_chat", name = _("Book Chat/Action"), emoji = "\u{1F4AC}", needs = "book",
        about = _("A chat or an action about the book you are reading."),
        tap = opens(function(plugin) plugin:onKOAssistantBookChat() end),
    },
    {
        id = "book_chats", name = _("Chat History"), emoji = "\u{1F4DC}", needs = "book",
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
        about = _("This book on one page: results, chats, settings."),
        tap = opens(function(plugin) plugin:onKOAssistantBookOverview() end),
    },
    {
        id = "book_settings", name = _("Book Settings"), emoji = "\u{1F4D5}", needs = "book",
        about = _("What is different for this book."),
        layered = function() return BookSettings().bookSpecs() end,
        page = function(ctx)
            return { text = _("All Book Settings…"), open = function() ctx.plugin:onKOAssistantBookSettings() end }
        end,
        tap = opens(function(plugin) plugin:onKOAssistantBookSettings() end),
    },
    {
        id = "ai_quick_settings", name = _("Quick Settings"), emoji = Constants.SIGNS.other_panel,
        about = _("The settings you change while reading."),
        tap = opens(function(plugin) plugin:onKOAssistantAISettings() end),
    },
}

local BY_ID = {}
for _idx, tile in ipairs(TILES) do BY_ID[tile.id] = tile end

-- ── An action as a tile ─────────────────────────────────────────────────────

local ACTION = "action:"

--- The id of an action's tile
function PanelTiles.actionId(action_id) return ACTION .. action_id end

-- The marks beside the actions' names say what a tap runs with for the open
-- book: read once for a panel
local function marks(ctx)
    if ctx._marks == nil then
        ctx._marks = require("koassistant.prompts.action_service").tapIndicatorOpts(ctx.plugin, ctx.features) or false
    end
    return ctx._marks or nil
end

local function actionTile(plugin, action_id)
    local action = plugin.action_service:getAction("book", action_id)
    if not action or action.enabled == false then return nil end
    return {
        id = PanelTiles.actionId(action_id), name = action.text or action_id, needs = "book",
        text = function(ctx)
            return require("koassistant.prompts.action_service").getActionDisplayText(action, ctx.features, marks(ctx))
        end,
        tap = opens(function() plugin:executeBookLevelAction(action_id) end),
        hold = function(ctx)
            require("koassistant.ui.action_hold").show(plugin, action, {
                surface = "quick_actions",
                on_change = ctx.redraw,
                -- Run once with…
                run = function(variant, label, popup)
                    ctx.close()
                    plugin:executeBookLevelAction(action_id, variant, label, popup)
                end,
            })
        end,
    }
end

-- ── What a panel asks ───────────────────────────────────────────────────────

--- The tile a panel's list names, or nil when there is none (any more).
function PanelTiles.get(plugin, id)
    local action_id = id:match("^" .. ACTION .. "(.+)$")
    if action_id then return actionTile(plugin, action_id) end
    return BY_ID[id]
end

--- Whether a panel shows the tile now.
function PanelTiles.isShown(tile, ctx)
    if tile.needs == "book" and not ctx.ui then return false end
    return tile.shown == nil or tile.shown(ctx) == true
end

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

--- A long press on a tile: an action's own window, or the one every other tile
--- has. It stands over the panel, which is drawn again once something was changed.
function PanelTiles.hold(tile, ctx)
    if tile.hold then return tile.hold(ctx) end
    local plugin = ctx.plugin
    require("koassistant.ui.hold_window").show{
        plugin = plugin,
        name = tile.title or tile.name,
        about = tile.about,
        layered = tile.layered and { spec = tile.layered(ctx), opts = { plugin = plugin, ui = ctx.ui } },
        rows = function(win)
            -- (what the panel has read by now may be what was changed)
            ctx.features = plugin.settings:readSetting("features") or {}
            ctx._provider, ctx._model, ctx._book = nil, nil, nil
            local rows = tile.panel and require("koassistant.ui.quick_panel").rows(plugin, tile.panel, win,
                plugin:featurePanelRows(tile.panel)) or {}
            for _idx, row in ipairs(tile.rows or {}) do rows[#rows + 1] = row(ctx, win) end
            return rows
        end,
        settings = tile.panel or tile.settings,
        page = tile.page and tile.page(ctx),
        leave = ctx.close, back = ctx.reopen,
        on_close = function(changed) if changed then ctx.redraw() end end,
    }
end

--- The sentence of the tile whose long press is a Settings page's short panel,
--- for that panel's other doors (AskGPT:showFeaturePanel).
function PanelTiles.aboutScreen(screen_id)
    for _idx, tile in ipairs(TILES) do
        if tile.panel == screen_id then return tile.about end
    end
end

return PanelTiles
