local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local ModelConstraints = require("koassistant.request.model_constraints")
local Constants = require("koassistant.core.constants")

-- Settings Schema Definition
-- This file defines the structure and metadata for all KOAssistant plugin settings
-- Used by SettingsManager to generate menus - SINGLE SOURCE OF TRUTH

local ModelLists = require("koassistant.request.model_lists")

-- Helper: radio options for an image-generation model picker
-- ("default" = first entry of the provider's image model list)
-- The three values of a kind of data (B395): the seven switches keep their
-- keys (true = Allow, false or unset = Ask, "never" = Never); the eighth kind
-- and the trusted column are string-valued, default Allow.
local PRIVACY_VALUE_OPTIONS = {
    { value = false, label = _("Ask") },
    { value = true, label = _("Allow") },
    { value = "never", label = _("Never") },
}
local TRUSTED_VALUE_OPTIONS = {
    { value = "allow", label = _("Allow") },
    { value = "ask", label = _("Ask") },
    { value = "never", label = _("Never") },
}
local TRUSTED_VALUE_HELP = _("For requests that go to a provider you trust: sent, asked about first, or never sent.")

local function imageModelOptions(provider)
    local opts = {
        { value = "default", text = T(_("Default (%1)"), ModelLists.getDefaultImageModel(provider) or "?") },
    }
    for _idx, m in ipairs(ModelLists.getImageModels(provider) or {}) do
        table.insert(opts, { value = m, text = m })
    end
    return opts
end

-- The provider image generation uses (the Provider row, else the main chat
-- provider): its rows can be changed, the other providers' are grayed (B458).
local function imageRowsProvider(plugin)
    local f = plugin.settings:readSetting("features") or {}
    local pick = f.image_gen_provider
    if type(pick) == "string" and pick ~= "" and pick ~= "auto" then return pick end
    return require("koassistant.core.config_helper").mainProvider(f)
end

-- The open provider picked as the image provider (a custom provider, B845, or
-- another provider of the reader's, B851: asked in OpenAI's images format at
-- the reader's word, only as an explicit pick), nil for every other Provider
-- value
local function imageOpenProvider(plugin)
    local f = plugin.settings:readSetting("features") or {}
    local pick = f.image_gen_provider
    if type(pick) == "string"
            and require("koassistant.images.image_generator").openEndpoint(pick, f) then
        return pick, f
    end
end

-- Whether the row of an open provider's model shows: the reader has a custom
-- provider that could draw, or picked another provider of theirs
local function imageOpenModelRowShown(plugin)
    local ImageGenerator = require("koassistant.images.image_generator")
    local f = plugin.settings:readSetting("features") or {}
    return #ImageGenerator.providerOptions(f) > 1 + #ImageGenerator.PROVIDERS
        or imageOpenProvider(plugin) ~= nil
end

-- A model row's value: "Default (<model>)", or the model a pick sends (a
-- retired pick shows its replacement); a listed Replicate model by its name
local function imageModelLabel(provider, stored)
    local name = require("koassistant.images.image_generator").modelName
    if type(stored) ~= "string" or stored == "" or stored == "default" then
        return T(_("Default (%1)"), name(provider, ModelLists.getDefaultImageModel(provider)) or "?")
    end
    return name(provider, ModelLists.resolveImageModel(provider, stored))
end

-- A radio row's value in words: the option's own text (B458)
local function optionText(options, value)
    for _idx, o in ipairs(options) do
        if o.value == (value or "default") then return o.text end
    end
    return tostring(value)
end

-- Whether the Detail row means anything for the model making the images: a
-- model with one quality and size (xAI's grok-imagine-image, Gemini's Flash
-- Lite) grays it
local function imageDetailApplies(plugin)
    local provider = imageRowsProvider(plugin)
    if not ModelLists.getImageModels(provider) then return true end
    local f = plugin.settings:readSetting("features") or {}
    local model = ModelLists.resolveImageModel(provider, f["image_gen_model_" .. provider])
    return require("koassistant.images.image_generator").pictureFacts(provider, model, f).detail
end

-- Shape and Detail: one pair for every image provider (image round S2)
local IMAGE_SHAPE_OPTIONS = {
    { value = "fit", text = _("Fit my screen") },
    { value = "portrait", text = _("Portrait") },
    { value = "landscape", text = _("Landscape") },
    { value = "square", text = _("Square") },
    { value = "auto", text = _("Let the model choose") },
}

-- Layout's choices (B882): PromptWriter.LAYOUTS is their one list
local IMAGE_LAYOUT_OPTIONS = {}
for _idx, layout in ipairs(require("koassistant.images.prompt_writer").LAYOUTS) do
    IMAGE_LAYOUT_OPTIONS[#IMAGE_LAYOUT_OPTIONS + 1] = { value = layout.value, text = layout.text }
end

local IMAGE_DETAIL_OPTIONS = {
    { value = "draft", text = _("Draft") },
    { value = "standard", text = _("Standard") },
    { value = "best", text = _("Best") },
}

-- The Content Filter setting (B879): one value with two doors, its row under
-- Provider Settings and one under Image Generation; the Gemini model menu
-- shows it too (main.lua). Constants.leastStrictFilter is its one reader. The
-- stored values keep their first names ("relaxed", "google").
local CONTENT_FILTER_OPTIONS = {
    { value = "relaxed", text = _("Least strict (default)") },
    { value = "google", text = _("Provider default") },
}
local CONTENT_FILTER_HELP = _("Some providers let a request loosen their content filter, which can block an answer about a violent or sexual passage in a book, or refuse a picture of one.\n\nLeast strict asks for the loosest filter each of them offers: Gemini's adjustable filters off (answers and pictures), OpenAI's low moderation (pictures), and on Replicate a model's highest tolerance, or its safety checker off. Provider default sends none of this. The other providers have no such setting.\n\nWhat a provider always blocks stays blocked. This setting shows under Provider Settings and under Image Generation: it is one setting.")
local function contentFilterLabel(plugin)
    local f = plugin.settings:readSetting("features") or {}
    return T(_("Content Filter: %1"),
        require("koassistant.core.constants").leastStrictFilter(f) and _("Least strict") or _("Provider default"))
end

-- Prompt writer's choices as the reference lists them; the row's own list
-- names each one's model (ImageOptions.writerModelItems)
local IMAGE_WRITER_MODEL_OPTIONS = {
    { value = "chat", text = _("Chat model") },
    { value = "fast", text = _("Fast model") },
    { value = "pick", text = _("Another model…") },
}

-- The same for Select from Page's Model (ModelSwitch.pictureItems)
local PICTURE_MODEL_OPTIONS = {
    { value = false, text = _("Chat model") },
    { value = "pick", text = _("Another model…") },
}

-- Helper: Build model list string from capabilities
local function getModelList(provider, capability)
    local caps = ModelConstraints.capabilities[provider]
    if not caps or not caps[capability] then return "" end

    local models = {}
    for _idx, model in ipairs(caps[capability]) do
        -- Shorten model names for display (remove date suffixes)
        local short = model:gsub("%-20%d%d%d%d%d%d$", "-*")
        table.insert(models, "- " .. short)
    end
    return table.concat(models, "\n")
end

-- Short Selections as a Word has two doors (Highlight Settings, Dictionary
-- Settings): one list of choices and one question for both
local SHORT_SELECTION_OPTIONS = {
    { value = 1, label = _("Off") },
    { value = 2, label = _("Up to 2 words") },
    { value = 3, label = _("Up to 3 words") },
    { value = 4, label = _("Up to 4 words") },
    { value = 5, label = _("Up to 5 words") },
}
local function shortSelectionsChanged(new_value, plugin)
    if (tonumber(new_value) or 1) > 1 and plugin.warnIfLongPressBlocks then
        plugin:warnIfLongPressBlocks("short")
    end
end

-- The buttons under an entry of KOReader's dictionary in the Minimal Popup
-- (B1009): one list with two doors, Dictionary Settings and Menus & Buttons
local function dictPopupButtonsText(plugin)
    local f = plugin.settings:readSetting("features") or {}
    return T(_("Minimal Popup Buttons: %1"), #require("koassistant.ui.window_buttons").picked("dictionary", f))
end

-- The (KOA) mark is a choice of three in each of its three menus (B875): one
-- list for the three rows. true and false are the values of the switch it
-- was, kept as "every button" and "never", so a stored choice reads right
-- (Constants.koaMode)
local KOA_MARK_OPTIONS = {
    { value = true, label = _("Every KOAssistant button") },
    { value = Constants.KOA_SAME_NAME, label = _("Only names KOReader has too") },
    { value = false, label = _("Never") },
}

local SettingsSchema = {
    -- Menu items in display order (flat structure matching main menu)
    items = {
        -- The two panels the gestures open, for readers without a gesture
        -- (B350); both rows close the menu, so the panel shows over the book
        {
            id = "quick_settings_panel",
            type = "action",
            text = _("Quick Settings"),
            emoji = "\u{1F39B}\u{FE0F}",
            callback = "openQuickSettingsFromMenu",
        },
        {
            id = "quick_actions_panel",
            type = "action",
            text = _("Quick Actions"),
            emoji = "\u{1F680}",
            callback = "onKOAssistantQuickActions",
            visible_func = function(plugin)
                return plugin.ui and plugin.ui.document ~= nil
            end,
        },
        -- Quick actions
        {
            id = "chat_about_book",
            type = "action",
            text = _("Book Chat/Action"),
            emoji = "💬",
            callback = "onKOAssistantBookChat",
            visible_func = function(plugin)
                return plugin.ui and plugin.ui.document ~= nil
            end,
        },
        {
            -- A4: the open book's home page — peer destinations below all
            -- have a main-menu row, this was the audit's discoverability find
            id = "book_hub",
            type = "action",
            text = _("Book Hub"),
            emoji = "📖",
            callback = "onKOAssistantBookOverview",
            visible_func = function(plugin)
                return plugin.ui and plugin.ui.document ~= nil
            end,
        },
        {
            id = "new_general_chat",
            type = "action",
            text = _("General Chat/Action"),
            emoji = "🗨️",
            callback = "startGeneralChat",
        },
        {
            id = "library_actions",
            type = "action",
            text = _("Library Chat/Action"),
            emoji = "\u{1F4DA}",
            callback = "openLibraryDialog",
        },
        {
            id = "chat_history",
            type = "action",
            text = _("Chat History"),
            emoji = "📜",
            callback = "showChatHistory",
        },
        {
            id = "browse_notebooks",
            type = "action",
            text = _("Browse Notebooks"),
            emoji = "📓",
            callback = "showNotebookBrowser",
        },
        {
            id = "browse_artifacts",
            type = "action",
            text = _("Browse Artifacts"),
            emoji = "\u{1F4E6}",
            callback = "showArtifactBrowser",
        },
        {
            id = "book_groups",
            type = "action",
            text = _("Groups"),
            -- 🗂️ (round 29): ONE icon for groups everywhere — the newer entry
            -- points had drifted to 📚, which is already Library Chat/Action.
            -- Dividers, not a folder: a group is a curated ordered list that
            -- survives file moves and does NOT follow a directory, so 📁 would
            -- read as filesystem-backed — exactly the wrong idea next to the
            -- "add all books in a folder" import.
            emoji = "\u{1F5C2}\u{FE0F}",
            callback = "showBookGroupsManager",
            separator = true,
        },

        -- Finding a setting by a word of its name (B793): KOReader's own menu
        -- search, run on the menu this row is shown in. In the plugin's own
        -- Settings window that is the plugin's rows alone; under KOReader's
        -- Tools menu it is KOReader's whole menu, as its own Menu search is.
        {
            id = "search_settings",
            type = "action",
            text = _("Search Settings"),
            emoji = "\u{1F50D}",
            callback = "searchSettings",
            keep_menu_open = true,
            help_text = _("Find a setting by a word of its name. The results say where each one is and can take you there. Opened from KOReader's Tools menu, the search covers KOReader's own menus too."),
        },

        -- Provider & Model hub (top-level; merged from the old two rows,
        -- maintainer 2026-08-14 — one entry, providers unfold their model
        -- panels, model pick switches provider+model in one tap)
        {
            id = "provider_model",
            type = "submenu",
            emoji = "🤖",
            text_func = function(plugin)
                return T(_("Model: %1 (%2)"), plugin:getCurrentModel(),
                    plugin:getProviderDisplayName(plugin:getCurrentProvider()))
            end,
            callback = "buildProviderModelHub",
        },
        {
            id = "api_keys",
            type = "submenu",
            -- "& Auth" (maintainer 2026-08-14): the menu also hosts non-key access
            -- methods — OpenAI Subscription's OAuth connect today, the planned
            -- item-25a subscription providers later.
            text = _("API Keys & Auth"),
            emoji = "🔑",
            callback = "buildApiKeysMenu",
            separator = true,
        },
        -- Display Settings submenu
        {
            id = "display_settings",
            type = "submenu",
            text = _("Display Settings"),
            emoji = "🎨",
            items = {
                {
                    id = "rendering_settings",
                    type = "submenu",
                    text = _("Rendering"),
                    items = {
                        {
                            id = "render_markdown",
                            type = "dropdown",
                            text = _("View Mode"),
                            path = "features.render_markdown",
                            default = true,
                            options = {
                                { value = true, label = _("Markdown") },
                                { value = false, label = _("Plain Text") },
                            },
                            help_text = _("Markdown renders formatting, lays every paragraph out in its own direction and draws each script in its own face: Arabic and Persian in the right-to-left font, Hebrew and Devanagari in KOReader's interface faces, emoji with the bundled emoji font. Plain Text uses KOReader's interface fonts and keeps headers, bold and lists readable."),
                        },
                        {
                            id = "render_math",
                            type = "toggle",
                            text = _("Render Math Formulas"),
                            path = "features.render_math",
                            default = true,
                            enabled_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return f.render_markdown ~= false
                            end,
                            help_text = _("Show LaTeX math from responses as readable formulas: Greek letters, operators, superscripts, vectors, fractions as a/b. Markdown view only. Saved chats, copies and exports keep the original notation, which Obsidian and similar apps render fully."),
                        },
                        {
                            id = "rtl_font",
                            type = "submenu",
                            text = _("Right-to-left text font"),
                            callback = "rtlFontMenuItems",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Right-to-left text font: %1"), require("koassistant.ui.script_fonts").label(f))
                            end,
                            enabled_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return f.render_markdown ~= false
                            end,
                            help_text = _("The font of Arabic, Persian and Urdu letters in the Markdown view, wherever they appear: a whole paragraph or a word inside an English sentence. Noto Naskh Arabic, the default, is the face KOReader gives Arabic books; Noto Sans Arabic UI is the face of its plain-text windows; any font KOReader knows can be picked (a font copied into KOReader's fonts folder appears after a restart). None shows those letters in the window's own fallback font. Hebrew and Devanagari have their own fixed faces, the ones KOReader's interface uses."),
                        },
                        {
                            id = "chat_exchange_page_breaks",
                            type = "toggle",
                            text = _("Latest Reply on New Page"),
                            path = "features.chat_exchange_page_breaks",
                            default = true,
                            help_text = _("Open the newest reply on a fresh page: your question and the KOAssistant label stay on the page before, and the reply's first line opens the page. Markdown chats get a real page break (older exchanges stay compact; the break moves forward with each reply and never touches saves or exports); Plain Text chats align the view so the reply's first line starts the screen. Chat window only."),
                        },
                        {
                            id = "scroll_to_last_message",
                            type = "toggle",
                            text = _("Open Chats at Latest Exchange"),
                            path = "features.scroll_to_last_message",
                            default = true,
                            help_text = _("When opening a saved chat, jump to the newest reply instead of the top. Replies always land on the newest reply regardless of this setting. Independent of Latest Reply on New Page (that one changes the page layout; this one changes where an opened chat starts)."),
                        },
                        {
                            id = "plain_text_options",
                            type = "submenu",
                            text = _("Plain Text Options"),
                            separator = true,
                            items = {
                                {
                                    id = "strip_markdown_in_text_mode",
                                    type = "toggle",
                                    text = _("Apply Markdown Stripping"),
                                    path = "features.strip_markdown_in_text_mode",
                                    default = true,
                                    help_text = _("Convert markdown syntax to readable plain text (headers, lists, etc). Disable to show raw markdown."),
                                },
                            },
                        },
                    },
                },
                {
                    id = "emoji_settings",
                    type = "submenu",
                    text = _("Emoji"),
                    items = {
                        -- The bundled Noto Emoji font, installed from here (B397):
                        -- the wizard's installer, one copy (setup_wizard.lua)
                        {
                            id = "emoji_font",
                            type = "action",
                            text_func = function(plugin)
                                local SetupWizard = require("koassistant.ui.setup_wizard")
                                return SetupWizard.fontRowLabel(SetupWizard.readFontState())
                            end,
                            help_text = _("KOReader ships no emoji font, so the icons below show as empty boxes without one. This row installs the bundled Noto Emoji font into KOReader's fonts folder and enables it as a UI fallback font (KOReader restarts afterwards). Once it is there, the row shows the icons and asks whether you see them: a yes turns them on."),
                            callback = "showEmojiFontSetup",
                            keep_menu_open = true,
                            separator = true,
                        },
                        {
                            id = "enable_emoji_icons",
                            type = "toggle",
                            text = _("Emoji Menu Icons"),
                            path = "features.enable_emoji_icons",
                            default = false,
                            help_text = _("Show emoji icons (🔍, 📖) in UI buttons and status indicators. Needs the emoji font (the Emoji Font row above installs it). If icons still appear as boxes or question marks after a restart, turn this off."),
                        },
                        {
                            id = "enable_emoji_panel_icons",
                            type = "toggle",
                            text = _("Emoji Panel Icons"),
                            path = "features.enable_emoji_panel_icons",
                            default = false,
                            help_text = _("Show emoji icons on the tiles of your panels, Quick Settings and Quick Actions among them (🤖 Model, 🎭 Behavior, 🌍 Languages, etc.). Needs the emoji font (the Emoji Font row above installs it)."),
                        },
                        {
                            id = "enable_data_access_indicators",
                            type = "toggle",
                            -- (the key keeps its first name: the marks began as the
                            -- six kinds of data an action reads)
                            text = _("Emoji Action Indicators"),
                            path = "features.enable_data_access_indicators",
                            default = false,
                            help_text = _("Show marks after each action's name for what a tap on it will use, with your settings as they are: 📄 the book's text, 🔍 a search of the text (both marks: you pick one of the two when it starts), 🔖 your highlights, 📝 your notes, 📓 your notebook, 📚 your library list, 📊 your reading habits, 🌐 web search, ⚡ the Quick preset. What has no mark is not used.\n\nA crossed-out mark means that the action needs this and cannot have it now: data you set to Never, or web search when your model has none.\n\nNeeds the emoji font (the Emoji Font row above installs it)."),
                        },
                    },
                },
                {
                    id = "highlight_display_settings",
                    type = "submenu",
                    text = _("Highlights"),
                    items = {
                        {
                            id = "hide_highlighted_text",
                            type = "toggle",
                            text = _("Hide Highlighted Text"),
                            path = "features.hide_highlighted_text",
                            default = false,
                            help_text = _("The passage a chat is about is left out above the answer. Show Quote in the chat's gear menu brings it back there."),
                        },
                        {
                            id = "hide_long_highlights",
                            type = "toggle",
                            text = _("Hide Long Highlights"),
                            path = "features.hide_long_highlights",
                            default = true,
                            help_text = _("A long passage is left out above the answer, a short one is shown."),
                            depends_on = { id = "hide_highlighted_text", value = false },
                        },
                        {
                            id = "long_highlight_threshold",
                            type = "spinner",
                            text = _("Long Highlight Threshold"),
                            path = "features.long_highlight_threshold",
                            default = 280,
                            help_text = _("How many characters a passage has before it counts as long."),
                            min = 50,
                            max = 1000,
                            step = 10,
                            precision = "%d",
                            depends_on = { id = "hide_long_highlights", value = true },
                        },
                    },
                },
                {
                    id = "chat_window_size",
                    type = "dropdown",
                    text = _("Window Size"),
                    path = "features.chat_window_size",
                    default = "standard",
                    options = {
                        { value = "standard", label = _("Standard") },
                        { value = "expanded", label = _("Expanded") },
                    },
                    help_text = _("How much of the screen chat, artifact, translate, dictionary and quiz windows take. Expanded leaves only a hairline around them (and keeps KOReader's status bar visible while a book is open), which fits more text but leaves less room to tap outside. Also on each window's gear menu. Compact dictionary popups are not affected."),
                    -- Dropdown on_change is (value, plugin, old_value). Push
                    -- straight into the constants so windows opened before the
                    -- next updateConfigFromSettings already follow it.
                    on_change = function(value, plugin)
                        require("koassistant.ui.constants").setExpandedWindows(value == "expanded")
                        if plugin and plugin.updateConfigFromSettings then
                            plugin:updateConfigFromSettings()
                        end
                    end,
                    separator = true,
                },
                {
                    id = "plugin_ui_language",
                    type = "dropdown",
                    text = _("Plugin UI Language"),
                    path = "features.ui_language",
                    default = "auto",
                    help_text = _("Language for plugin menus and dialogs. Does not affect AI responses. Requires restart."),
                    options = {
                        { value = "auto", label = _("Match KOReader") },
                        { value = "en", label = "English" },
                        { value = "ar", label = "العربية (Arabic)" },
                        { value = "bn", label = "বাংলা (Bengali)" },
                        { value = "cs", label = "Čeština (Czech)" },
                        { value = "de", label = "Deutsch (German)" },
                        { value = "es", label = "Español (Spanish)" },
                        { value = "fa", label = "فارسی (Persian)" },
                        { value = "fi", label = "Suomi (Finnish)" },
                        { value = "fr", label = "Français (French)" },
                        { value = "hi", label = "हिन्दी (Hindi)" },
                        { value = "id", label = "Bahasa Indonesia" },
                        { value = "it", label = "Italiano (Italian)" },
                        { value = "ja", label = "日本語 (Japanese)" },
                        { value = "ko_KR", label = "한국어 (Korean)" },
                        { value = "nb_NO", label = "Norsk bokmål (Norwegian)" },
                        { value = "nl_NL", label = "Nederlands (Dutch)" },
                        { value = "pl", label = "Polski (Polish)" },
                        { value = "pt", label = "Português (Portuguese)" },
                        { value = "pt_BR", label = "Português do Brasil" },
                        { value = "ru", label = "Русский (Russian)" },
                        { value = "sv", label = "Svenska (Swedish)" },
                        { value = "th", label = "ไทย (Thai)" },
                        { value = "tr", label = "Türkçe (Turkish)" },
                        { value = "uk", label = "Українська (Ukrainian)" },
                        { value = "ur", label = "اردو (Urdu)" },
                        { value = "vi", label = "Tiếng Việt (Vietnamese)" },
                        { value = "zh", label = "中文 (Chinese)" },
                    },
                    on_change = function()
                        -- Invalidate the cached language resolution (gettext caches it to
                        -- avoid a settings-file disk read on every _() call). Menus built
                        -- from now on pick up the new language; already-built UI needs the
                        -- restart below.
                        require("koassistant.core.gettext").reload()
                        local InfoMessage = require("ui/widget/infomessage")
                        local UIManager = require("ui/uimanager")
                        UIManager:show(InfoMessage:new{
                            text = _("Please restart KOReader for the language change to take effect."),
                        })
                    end,
                },
            },
        },

        -- Chat & Export submenu
        {
            id = "chat_settings",
            type = "submenu",
            text = _("Chat & Export Settings"),
            quick_text = _("Chats"),
            emoji = "💬",
            items = {
                {
                    id = "auto_save_all_chats",
                    type = "toggle",
                    text = _("Auto-save All Chats"),
                    path = "features.auto_save_all_chats",
                    default = true,
                    help_text = _("Every new chat is saved to Chat History by itself, and its replies with it."),
                },
                {
                    id = "auto_save_chats",
                    type = "toggle",
                    text = _("Auto-save Continued Chats"),
                    path = "features.auto_save_chats",
                    default = true,
                    help_text = _("The new replies of a chat that is already saved are saved by themselves."),
                    depends_on = { id = "auto_save_all_chats", value = false },
                    separator = true,
                },
                -- Streaming sub-menu
                {
                    id = "streaming_settings",
                    type = "submenu",
                    text = _("Streaming"),
                    items = {
                        {
                            id = "enable_streaming",
                            type = "toggle",
                            text = _("Enable Streaming"),
                            path = "features.enable_streaming",
                            default = true,
                            help_text = _("The answer appears while the AI writes it. Off: it arrives in one piece."),
                        },
                        {
                            id = "stream_auto_scroll",
                            type = "toggle",
                            text = _("Auto-scroll Streaming"),
                            path = "features.stream_auto_scroll",
                            default = false,
                            depends_on = { id = "enable_streaming", value = true },
                            help_text = _("Off: a response fills the first page and stays there while the rest arrives. You turn the pages as you read, and the finished chat opens on the page you are on. On: the window follows the arriving text, and a step up stops it for that response. Either way, the button \"Auto ↓\" in the streaming window switches it for one response. A result that is data (an X-Ray being built) is always followed."),
                        },
                        {
                            id = "stream_keep_read_position",
                            type = "toggle",
                            text = _("Keep Reading Position"),
                            path = "features.stream_keep_read_position",
                            default = true,
                            depends_on = { id = "enable_streaming", value = true },
                            help_text = _("If auto-scroll is off or paused and you are reading while the response streams, the finished chat opens where you were reading instead of at the newest reply. In Markdown it opens on the page containing your spot; in Plain Text your spot starts the view."),
                        },
                        {
                            id = "stream_page_scroll",
                            type = "toggle",
                            text = _("Page-based Scroll (e-ink)"),
                            path = "features.stream_page_scroll",
                            default = true,
                            depends_on = { id = "enable_streaming", value = true },
                            help_text = _("While the window follows a response in the plain text view: stream text into empty page space instead of scrolling from the bottom. Reduces full-screen refreshes on e-ink. Disable for continuous bottom-scrolling."),
                        },
                        {
                            id = "stream_markdown",
                            type = "toggle",
                            text = _("Markdown While Streaming"),
                            path = "features.stream_markdown",
                            default = true,
                            depends_on = { id = "enable_streaming", value = true },
                            enabled_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return f.render_markdown ~= false
                            end,
                            help_text = _("Show the answer rendered while it streams (bold, headings, lists, the fonts of every script) instead of plain text swapped for the rendered view at the end. It is drawn again several times a second where the device keeps up, and less often on a slow device or as the answer grows, since each time the whole answer is laid out again. Grayed out while Plain Text is your default."),
                        },
                        {
                            id = "large_stream_dialog",
                            type = "toggle",
                            text = _("Large Stream Dialog"),
                            path = "features.large_stream_dialog",
                            default = true,
                            help_text = _("While an answer arrives, its window is as large as a chat window. Off: a smaller window that you can move."),
                            depends_on = { id = "enable_streaming", value = true },
                        },
                        {
                            id = "stream_poll_interval",
                            type = "spinner",
                            text = _("Stream Poll Interval (ms)"),
                            path = "features.stream_poll_interval",
                            default = 125,
                            min = 25,
                            max = 1000,
                            step = 25,
                            precision = "%d",
                            info_text = _("How often to check for new stream data.\nLower = snappier but uses more battery."),
                            depends_on = { id = "enable_streaming", value = true },
                        },
                        {
                            id = "stream_display_interval",
                            type = "spinner",
                            text = _("Display Refresh Interval (ms)"),
                            path = "features.stream_display_interval",
                            default = 250,
                            min = 100,
                            max = 500,
                            step = 50,
                            precision = "%d",
                            info_text = _("How often to refresh the display during streaming.\nHigher = better performance on slower devices."),
                            depends_on = { id = "enable_streaming", value = true },
                        },
                    },
                },
                -- Background tasks: how the reader is told that a run they sent
                -- to the background is ready, one row for each kind of result
                -- (koassistant/ui/background_tasks.lua holds the two ways; the
                -- question's "Only notify from now on", the Background button's
                -- long-press and the list's own row change the same value)
                {
                    id = "background_tasks_settings",
                    type = "submenu",
                    text = _("Background Tasks"),
                    items = {
                        {
                            id = "background_ready_picture",
                            type = "dropdown",
                            text = _("Pictures"),
                            path = "features.background_ready_picture",
                            default = "ask",
                            options = require("koassistant.ui.background_tasks").WAYS,
                            help_text = _("While a picture is being made, its window has a Background button beside Stop: tap it to go on reading. The popup you start a picture from also has Generate in background (Illustrate in background for an X-Ray entry), which starts the picture without a window. This row says how you are told when such a picture is ready.\n\nAsk: a question with View and Later. Later keeps the picture under Background tasks, a row the Quick Actions and Quick Settings panels show while something runs or waits there.\n\nNotify: one line at the top of the page, and the picture waits under Background tasks.\n\nThe same choice is behind a long-press on the Background button and on Generate in background."),
                        },
                        {
                            id = "background_ready_xray",
                            type = "dropdown",
                            text = _("X-Ray"),
                            path = "features.background_ready_xray",
                            default = "notify",
                            options = require("koassistant.ui.background_tasks").WAYS,
                            help_text = _("An X-Ray you start behind the page (a build in checkpoints, one request in the background, Update in background) is a row under Background tasks while it runs. The windows an X-Ray is made in have a Background button that sends the window away: Building the X-Ray, and the window in which an X-Ray's answer arrives. This row says how you are told when the X-Ray is ready.\n\nNotify: one line at the top of the page, and the X-Ray waits under Background tasks until you open it.\n\nAsk: a question with View and Later.\n\nAn X-Ray sent away from the window its answer arrives in stops when you close its book.\n\nAutomatic X-Ray updates are not told this way: they follow Notify on Background Activity in the X-Ray settings.\n\nThe same choice is behind a long-press on the Background button."),
                        },
                        {
                            id = "background_ready_artifact",
                            type = "dropdown",
                            text = _("Artifacts"),
                            path = "features.background_ready_artifact",
                            default = "ask",
                            options = require("koassistant.ui.background_tasks").WAYS,
                            help_text = _("While an action writes an answer that is saved with the book (a recap, an analysis, a quiz, a section's X-Ray, an action of your own that saves its result: what View Artifacts lists), its window has a Background button beside Stop: tap it to go on reading. The popup where you pick an action's scope and source also has Run in background, which starts the action without a window. This row says how you are told when the answer is ready.\n\nAsk: a question with View and Later. Later keeps it under Background tasks.\n\nNotify: one line at the top of the page, and it waits under Background tasks until you open it.\n\nSuch a run goes on when you close its book, and is saved with that book.\n\nA book's own X-Ray has its row above.\n\nThe same choice is behind a long-press on the Background button and on Run in background."),
                        },
                        {
                            id = "background_ready_chat",
                            type = "dropdown",
                            text = _("Chats"),
                            path = "features.background_ready_chat",
                            default = "ask",
                            options = require("koassistant.ui.background_tasks").WAYS,
                            help_text = _("While a chat's answer is being written (a question you type, a reply, an action that answers in a chat), its window has a Background button beside Stop: tap it to go on reading. The popup where you pick an action's scope and source also has Run in background, which starts the action without a window. This row says how you are told when the answer is ready.\n\nAsk: a question with View and Later. Later keeps the chat under Background tasks.\n\nNotify: one line at the top of the page, and the chat waits under Background tasks until you open it.\n\nThe answer is saved the way your Auto-save settings say. With Auto-save All Chats off it waits unsaved: open it before you close KOReader, or it is gone.\n\nAnswers that come in the Minimal Popup or in a dictionary window have no such button.\n\nThe same choice is behind a long-press on the Background button and on Run in background."),
                        },
                    },
                },
                -- Quick Answer preset (controls_parity_plan.md §2): what the ⚡ chip's
                -- tap applies for that chat. Also editable from the chip's long press
                -- ("What It Turns Off…"). Check patterns: posture toggles are opt-out
                -- (~= false), model mode is opt-in (default "none").
                {
                    id = "quick_answer_preset",
                    type = "submenu",
                    text = _("Quick Answer Preset"),
                    items = {
                        {
                            id = "quick_answer_default",
                            type = "toggle",
                            text = _("Quick Answer On by Default"),
                            path = "features.quick_answer_default",
                            default = false,
                            help_text = _("Start new chats with the Quick Answer (⚡) button already on. You can still turn it off per chat: and override the default per book from Book Settings or the ⚡ button's menu."),
                        },
                        {
                            -- One 3-way control over the two stored keys
                            -- (quick_preset_nudge default true, _strict default
                            -- false — read patterns unchanged): the two nudge
                            -- texts are mutually exclusive, so two toggles were
                            -- misleading (maintainer 2026-08-11).
                            id = "quick_preset_nudge_mode",
                            type = "action",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Brevity nudge: %1"),
                                    require("koassistant.ui.dialogs").quickPresetNudgeLabel(f))
                            end,
                            help_text = _("How strongly Quick Answer asks for brevity: Standard requests a short, direct reply (a few sentences, no preamble); Ultra-brief enforces a hard ceiling (at most 3 short sentences, one plain paragraph, never restate the question); Off sends no brevity instruction."),
                            callback = "showQuickPresetNudge",
                            keep_menu_open = true,
                        },
                        {
                            id = "quick_preset_reasoning_off",
                            type = "toggle",
                            text = _("Turn Reasoning Off"),
                            path = "features.quick_preset_reasoning_off",
                            default = true,
                            help_text = _("Disable model reasoning/thinking for Quick Answer chats (models that can't disable it drop to their lowest level)."),
                        },
                        {
                            id = "quick_preset_web_off",
                            type = "toggle",
                            text = _("Turn Web Search Off"),
                            path = "features.quick_preset_web_off",
                            default = true,
                            help_text = _("Quick Answer turns the web search off."),
                        },
                        {
                            id = "quick_preset_tools_off",
                            type = "toggle",
                            text = _("Turn Text Search Off"),
                            path = "features.quick_preset_tools_off",
                            default = true,
                            help_text = _("Quick Answer turns Text Search off."),
                        },
                        {
                            id = "quick_preset_skip_domain",
                            type = "toggle",
                            text = _("Skip Domain Lens"),
                            path = "features.quick_preset_skip_domain",
                            default = false,
                            help_text = _("Leave the selected domain lens out of Quick Answer chats. Off by default: the domain shapes identity rather than length, and costs almost nothing in speed."),
                        },
                        {
                            id = "quick_preset_skip_background",
                            type = "toggle",
                            text = _("Skip Book Background"),
                            path = "features.quick_preset_skip_background",
                            default = false,
                            help_text = _("Leave the per-book Background note out of Quick Answer chats. Off by default: the Background frames how you read this book, and costs almost nothing in speed."),
                        },
                        {
                            id = "quick_preset_behavior",
                            type = "action",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Behavior: %1"),
                                    require("koassistant.ui.dialogs").quickPresetBehaviorLabel(f))
                            end,
                            help_text = _("Optionally change the AI behavior while Quick Answer is on: keep the current one (default), swap to its Mini variant (same style family when one exists), pin a specific behavior (the built-in Terse suits Quick Answer), or send none at all. Actions that pin a behavior are unaffected."),
                            callback = "showQuickPresetBehavior",
                            keep_menu_open = true,
                            separator = true,
                        },
                        {
                            id = "quick_preset_model_mode",
                            type = "action",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local mode = f.quick_preset_model_mode or "none"
                                local label
                                if mode == "fastest" then
                                    label = _("Fastest for provider")
                                elseif mode == "tier" then
                                    local ModelLists = require("koassistant.request.model_lists")
                                    label = T(_("%1 tier"), ModelLists.normalizeTier(f.quick_preset_tier or "fast"))
                                elseif mode == "model" then
                                    label = f.quick_preset_model or "?"
                                else
                                    label = _("Keep current")
                                end
                                return T(_("Model override: %1"), label)
                            end,
                            help_text = _("Optionally switch models while Quick Answer is on (that chat only: your default model is untouched): the active provider's fastest listed model, a tier of the active provider, or a pinned specific model. Custom providers keep the current model unless custom_models.lua gives them tier placements. A model picked for one run (a long press on Send) overrides it."),
                            callback = "showQuickPresetModelMode",
                            keep_menu_open = true,
                        },
                    },
                },
                {
                    id = "spoiler_free_chat",
                    type = "toggle",
                    text = _("Spoiler Protection"),
                    path = "features.spoiler_free_chat",
                    -- §4.3 flip (2026-08-11): protection ON by default. Read
                    -- sites check ~= false; the resolver's "default" branch is
                    -- the single flip point for requests AND X-Ray promotion.
                    default = true,
                    help_text = _("On by default: the AI is told not to reveal events beyond your current reading position in book and highlight chats, and X-Ray checkpoint updates follow your position instead of installing the newest version. It is off by itself for a book marked Finished and for a text whose Type has nothing to spoil (academic book, textbook, paper, article, manual). Override per book in Book Settings; per chat via the Spoiler chip (chat input's gear menu → Toolbar Buttons). Custom actions can use the {spoiler_free_nudge} placeholder."),
                    separator = true,
                },
                -- Content Format submenu
                {
                    id = "content_format",
                    type = "submenu",
                    text = _("Content Format"),
                    quick_text = _("Chats"),
                    items = {
                        {
                            id = "export_style",
                            type = "dropdown",
                            text = _("Export Style"),
                            path = "features.export_style",
                            default = "markdown",
                            options = {
                                { value = "markdown", label = _("Markdown") },
                                { value = "text", label = _("Plain Text") },
                            },
                            help_text = _("Markdown uses # headers and **bold**. Plain text uses simple formatting."),
                        },
                        {
                            id = "copy_content",
                            type = "dropdown",
                            text = _("Copy Content"),
                            path = "features.copy_content",
                            default = "full",
                            options = {
                                { value = "ask", label = _("Ask every time") },
                                { value = "full", label = Constants.contentLabel("full") },
                                { value = "qa", label = Constants.contentLabel("qa") },
                                { value = "response", label = _("Last response only") },
                                { value = "everything", label = _("Everything (debug)") },
                            },
                            help_text = _("What to include when copying chat to clipboard."),
                        },
                        {
                            id = "note_content",
                            type = "dropdown",
                            text = _("Note Content"),
                            path = "features.note_content",
                            default = "qa",
                            options = {
                                { value = "ask", label = _("Ask every time") },
                                { value = "full", label = Constants.contentLabel("full") },
                                { value = "qa", label = Constants.contentLabel("qa") },
                                { value = "response", label = _("Last response only") },
                                { value = "everything", label = _("Everything (debug)") },
                            },
                            help_text = _("What to include when saving to note."),
                        },
                        {
                            id = "export_content",
                            type = "dropdown",
                            text = _("Export Content"),
                            path = "features.export_content",
                            default = "global",
                            options = {
                                { value = "global", label = _("Follow Copy Content") },
                                { value = "ask", label = _("Ask every time") },
                                { value = "full", label = Constants.contentLabel("full") },
                                { value = "qa", label = Constants.contentLabel("qa") },
                                { value = "response", label = _("Last response only") },
                                { value = "everything", label = _("Everything (debug)") },
                            },
                            help_text = _("What a chat window's Export writes to the file. 'Follow Copy Content' uses your Copy Content setting."),
                        },
                        {
                            id = "history_copy_content",
                            type = "dropdown",
                            text = _("Chat History Export"),
                            path = "features.history_copy_content",
                            default = "ask",
                            options = {
                                { value = "global", label = _("Follow Copy Content") },
                                { value = "ask", label = _("Ask every time") },
                                { value = "full", label = Constants.contentLabel("full") },
                                { value = "qa", label = Constants.contentLabel("qa") },
                                { value = "response", label = _("Last response only") },
                                { value = "everything", label = _("Everything (debug)") },
                            },
                            help_text = _("What to include when exporting from Chat History."),
                        },
                    },
                },
                -- Save Location
                {
                    id = "export_save_directory",
                    type = "dropdown",
                    text = _("Save Location"),
                    path = "features.export_save_directory",
                    default = "exports_folder",
                    options = {
                        { value = "exports_folder", label = _("KOAssistant exports folder") },
                        { value = "custom", label = _("Custom folder") },
                        { value = "ask", label = _("Ask every time") },
                    },
                    help_text = function(plugin)
                        local DataStorage = require("datastorage")
                        local default_path = DataStorage:getDataDir() .. "/koassistant_exports"
                        local f = plugin.settings:readSetting("features") or {}
                        local custom = f.export_custom_path
                        if custom and custom ~= "" then
                            return T(_("Where to save exported chat files. Creates subfolders for book/general/multi-book chats.\n\nDefault folder:\n%1\n\nCustom folder:\n%2"), default_path, custom)
                        end
                        return T(_("Where to save exported chat files. Creates subfolders for book/general/multi-book chats.\n\nDefault folder:\n%1"), default_path)
                    end,
                    on_change = function(new_value, plugin, old_value)
                        if new_value == "custom" then
                            -- Re-selecting custom when already on custom: just reopen picker (no revert needed)
                            if old_value == "custom" then
                                plugin:showExportPathPicker()
                            else
                                plugin:showExportPathPicker(true)  -- revert_on_cancel
                            end
                        end
                    end,
                },
                {
                    id = "export_book_to_book_folder",
                    type = "toggle",
                    text = _("Save book chats alongside books"),
                    path = "features.export_book_to_book_folder",
                    default = false,
                    help_text = _("When enabled, book chats are saved to a 'chats' subfolder next to the book file instead of the central location."),
                },
            },
        },

        -- Reading & Library settings
        -- Chapter Quiz and X-Ray are nested submenus (2026-08-12 split — the flat
        -- section ran 27 rows / 3 pages); recap reminder, end-of-book and library
        -- scanning stay flat under their headers
        {
            id = "reading_and_library",
            type = "submenu",
            text = _("Reading & Library"),
            emoji = "📖",
            items = {
                -- Chapter Quiz (own submenu since the 2026-08-12 section split)
                {
                    id = "chapter_quiz_menu",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Chapter Quiz: %1"),
                            f.enable_chapter_quiz == true and _("On") or _("Off"))
                    end,
                    items = {
                        {
                            id = "enable_chapter_quiz",
                            type = "toggle",
                            text = _("Quiz on Chapter End"),
                            path = "features.enable_chapter_quiz",
                            default = false,
                            help_text = _("Offer a comprehension quiz when you finish reading a chapter. Requires a book with a table of contents."),
                        },
                        {
                            id = "quiz_chapter_depth",
                            type = "dropdown",
                            text = _("Quiz Chapter Level"),
                            path = "features.quiz_chapter_depth",
                            default = 2,
                            options = {
                                { value = "auto", label = _("Auto-detect") },
                                { value = 1, label = _("Top level (Level 1)") },
                                { value = 2, label = _("Level 2") },
                                { value = 3, label = _("Level 3") },
                                { value = "toc_filter", label = _("All TOC headings") },
                            },
                            help_text = _("Which TOC level counts as a 'chapter' for end-of-chapter quizzes. A fixed level falls back to the deepest level the book actually has. 'Auto-detect' picks the deepest level whose chapters are at least the minimum length below. 'All TOC headings' follows KOReader's TOC tick settings. Short or skimmed chapters are skipped by the length setting below."),
                            depends_on = { id = "enable_chapter_quiz", value = true },
                        },
                        {
                            id = "quiz_min_chapter_pages",
                            type = "spinner",
                            text = _("Minimum Chapter Length (pages)"),
                            path = "features.quiz_min_chapter_pages",
                            default = 5,
                            min = 0,
                            max = 30,
                            step = 1,
                            precision = "%d",
                            help_text = _("Skip the chapter-end quiz for chapters shorter than this many pages (0 = no minimum). Also sets the threshold 'Auto-detect' uses to pick the chapter level. Can be overridden per book in Book Settings."),
                            depends_on = { id = "enable_chapter_quiz", value = true },
                        },
                        {
                            id = "quiz_min_chapter_time",
                            type = "spinner",
                            text = _("Minimum Reading Time (minutes)"),
                            path = "features.quiz_min_chapter_time",
                            default = 3,
                            min = 0,
                            max = 60,
                            step = 1,
                            precision = "%d",
                            help_text = _("Skip the chapter-end quiz unless you spent at least this many minutes reading the chapter (0 = no minimum). Catches flipping quickly through a long chapter. Uses KOReader's reading statistics; if those are unavailable the quiz is still offered. Can be overridden per book in Book Settings."),
                            depends_on = { id = "enable_chapter_quiz", value = true },
                        },
                        {
                            id = "quiz_question_count",
                            type = "spinner",
                            text = _("Question Count"),
                            path = "features.quiz_question_count",
                            default = 8,
                            min = 3,
                            max = 15,
                            step = 1,
                            precision = "%d",
                            help_text = _("Total number of questions to generate per quiz."),
                        },
                        {
                            id = "quiz_difficulty",
                            type = "dropdown",
                            text = _("Difficulty"),
                            path = "features.quiz_difficulty",
                            default = "medium",
                            options = {
                                { value = "easy", label = _("Easy") },
                                { value = "medium", label = _("Medium") },
                                { value = "hard", label = _("Hard") },
                            },
                            help_text = _("Easy: straightforward recall. Medium: comprehension and application. Hard: analysis and synthesis."),
                        },
                        {
                            id = "quiz_mc_enabled",
                            type = "toggle",
                            text = _("Include Multiple Choice"),
                            path = "features.quiz_mc_enabled",
                            default = true,
                            help_text = _("A quiz has questions with answers to pick from, and grades them for you."),
                        },
                        {
                            id = "quiz_short_answer_enabled",
                            type = "toggle",
                            text = _("Include Short Answer"),
                            path = "features.quiz_short_answer_enabled",
                            default = true,
                            help_text = _("A quiz has questions with a short answer: you see the model answer and grade yourself."),
                        },
                        {
                            id = "quiz_essay_enabled",
                            type = "toggle",
                            text = _("Include Discussion"),
                            path = "features.quiz_essay_enabled",
                            default = true,
                            help_text = _("A quiz has open questions: you see what a good answer covers and grade yourself."),
                        },
                    },
                },
                -- X-Ray settings home (2026-08-12 split): automation, checkpoints,
                -- versions, and the spoiler mirror that steers checkpoint promotion
                {
                    id = "xray_settings_menu",
                    type = "submenu",
                    text = _("X-Ray"),
                    items = {
                        {
                            id = "xray_auto_update",
                            type = "toggle",
                            text = _("Automatic X-Ray (all books)"),
                            path = "features.xray_auto_update",
                            default = false,
                            help_text = _("Keep the X-Rays you started up to date as you read: checkpoints at chapter-sized steps, always keeping the next checkpoint ready ahead of you; reaching it installs it instantly and the one after starts building. Books with no X-Ray are left alone: start one from the X-Ray popup with \"In checkpoints, as I read (automatic)\", or switch a book to Automatic individually (X-Ray popup or Book Settings → X-Ray → Automatic X-Ray), which works even with this off; a per-book Off always wins.\n\nSpend guards: a cooldown before retrying a step that was declined, failed or cancelled, WiFi only, and the book's text allowed for the book, or a trusted provider (a book on Ask is asked once); background runs extract book text and use API tokens without a per-request tap. Leave off if every request should be explicit."),
                            on_change = function(new_value, plugin)
                                -- Round 22 (R4 / known gap (a)): flipping the master with a
                                -- book open must reach that book immediately — refresh the
                                -- per-page state and, when turning ON, run the same engine
                                -- entry a book-open would (books with no X-Ray are left
                                -- alone; established books just restore the one-ahead
                                -- invariant).
                                if not plugin or not plugin._refreshXrayAutoState then return end
                                plugin:_refreshXrayAutoState()
                                if new_value == true and plugin._fireXrayAutoCheckpoints
                                        and plugin.ui and plugin.ui.document then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:scheduleIn(1, function()
                                        plugin:_fireXrayAutoCheckpoints()
                                    end)
                                end
                            end,
                        },
                        -- (Round 21, unified engine: the min/max progress-gap dials are
                        -- retired — checkpoint spacing IS the increment. Stored values
                        -- are still read by dialsFromFeatures for the promotion
                        -- jump cap.)
                        {
                            id = "xray_auto_cooldown",
                            type = "spinner",
                            text = _("Cooldown (minutes)"),
                            path = "features.xray_auto_cooldown",
                            default = 15,
                            min = 0,
                            max = 120,
                            step = 1,
                            precision = "%d",
                            help_text = _("Minimum wait before retrying an automatic checkpoint after one was declined, failed or cancelled (0 = no cooldown). A completed build does not wait."),
                            depends_on = { id = "xray_auto_update", value = true },
                        },
                        {
                            id = "xray_auto_notify",
                            type = "toggle",
                            text = _("Notify on Background Activity"),
                            path = "features.xray_auto_notify",
                            default = false,
                            help_text = _("Show a brief notification when a background X-Ray update or create starts and completes, and when a checkpoint is silently swapped in. Off = silent, except for one line when the X-Ray follows you to another place in the book after a jump (the X-Ray popup always shows the current coverage)."),
                            separator = true,
                        },
                        {
                            id = "xray_ladder_chapter_snap",
                            type = "toggle",
                            text = _("Checkpoints at Chapter Ends"),
                            path = "features.xray_ladder_chapter_snap",
                            default = true,
                            help_text = _("When building X-Ray checkpoints, place each checkpoint at the nearest chapter end (within a few percent) instead of an exact percentage; checkpoints then read as \"up to the end of a chapter\", and the versions list shows the chapter names. Needs a table of contents. Checkpoint spacing itself adapts to book length: about every 10% of a normal-length book, larger steps for short ones."),
                        },
                        {
                            id = "xray_default_preset_picker",
                            type = "action",
                            text = _("Preset for New X-Rays"),
                            callback = "showXrayDefaultPresetPicker",
                            keep_menu_open = true,
                            help_text = _("One tap for the three settings below it: the categories a new X-Ray tracks, whether it keeps Current State (the section that says where things stand), and how much each entry carries. Who's who is the shortest and cheapest (the cast, one line each, no Current State); Characters only gives the cast a few sentences each; Reference is the default (people, places, ideas and terms); Everything adds the story arc; Light companion and Deep study change the depth as well. Each setting can still be changed on its own; the preset then reads Custom. A book can pick its own preset in Book Settings and a group in its Group Settings. Applies when an X-Ray is created or rebuilt."),
                        },
                        {
                            id = "xray_default_categories_picker",
                            type = "action",
                            text = _("Categories for New X-Rays"),
                            callback = "showXrayDefaultCategoriesPicker",
                            keep_menu_open = true,
                            help_text = _("Which categories a new X-Ray tracks by default: people, places, ideas and terms unless changed here. The timeline (the story arc, or the key developments of a nonfiction book) can be added, and people alone is the lightest. The last checkbox, Current State, is the section that says where things stand (Current Position in nonfiction, the Conclusion of a whole-book X-Ray): every update rewrites it, so an X-Ray without it has shorter updates. Applies when an X-Ray is created or rebuilt; individual books can pick their own categories in Book Settings."),
                        },
                        {
                            id = "xray_default_depth_picker",
                            type = "action",
                            text = _("Depth of New X-Rays"),
                            callback = "showXrayDefaultDepthPicker",
                            keep_menu_open = true,
                            help_text = _("How much each X-Ray entry carries by default. Light: one line per entry, only recurring figures and turning points, about half the cost. Standard: a few sentences per entry, everything the reader meets. Deep: longer entries, every figure and development, richer connections. Applies when an X-Ray is created or rebuilt; checkpoints and updates keep the depth the X-Ray was started with. Individual books can pick their own depth in Book Settings."),
                        },
                        {
                            id = "xray_carried_entries_picker",
                            type = "action",
                            text = _("Carried Entries"),
                            callback = "showXrayDefaultCarriedPicker",
                            keep_menu_open = true,
                            help_text = _("In a series or project group, entries from the group's other books that have not appeared in the open book yet are carried along (in a series: from the earlier books only). They always have their own list, \"Carried from earlier books\". This sets whether they are also listed inside the X-Ray's own categories, after the book's own entries, with the book each one comes from beside it (the default), or on that list only. A group can set this for all its books in its Group Settings, and a book in Book Settings. It changes the lists only: nothing is sent and no X-Ray is rebuilt."),
                        },
                        {
                            id = "xray_selection_intercept",
                            type = "toggle",
                            text = _("X-Ray Entry for Matching Selections"),
                            path = "features.xray_selection_intercept",
                            default = true,
                            help_text = _("When a tapped word or selected text exactly matches an X-Ray entity's name or alias, open that X-Ray entry directly, skipping ahead of the dictionary and the highlight menu (including any bypass actions you have set there). Anything that doesn't match falls through to your normal dictionary/highlight behavior. Only does anything for books that have an X-Ray. A very long press at the end of a selection always shows the normal highlight menu."),
                            on_change = function(new_value, plugin)
                                -- The dictionary wrapper is installed/removed at sync
                                -- time (the highlight side reads per call)
                                if plugin.syncDictionaryBypass then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncDictionaryBypass()
                                    end)
                                end
                            end,
                        },
                        {
                            id = "xray_marking",
                            type = "toggle",
                            text = _("Passive Marking"),
                            path = "features.xray_marking",
                            default = true,
                            help_text = _("Discreetly underline words on the page that match an X-Ray entity's name or alias, as you read (dotted gray, drawn shortly after the page settles; entirely on-device). Tap a marked word to open its entry. Only for books that have an X-Ray: EPUBs, and PDFs and DjVu files that have text, in page view and in the continuous view."),
                            on_change = function(new_value, plugin)
                                if plugin.syncXrayMarks then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncXrayMarks()
                                    end)
                                end
                            end,
                        },
                        {
                            id = "xray_marking_tap",
                            type = "toggle",
                            text = _("Tap Marked Words to Open"),
                            path = "features.xray_marking_tap",
                            default = true,
                            help_text = _("With passive marking on, a plain tap on a marked word opens its X-Ray entry, like a link (real links in the text still win). Off = marks are visual only; a long press still opens matching entries via \"X-Ray Entry for Matching Selections\"."),
                            on_change = function(new_value, plugin)
                                if plugin.syncXrayMarks then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncXrayMarks()
                                    end)
                                end
                            end,
                        },
                        {
                            id = "xray_show_ahead_entities",
                            type = "toggle",
                            text = _("Upcoming Entities"),
                            path = "features.xray_show_ahead_entities",
                            default = true,
                            help_text = _("Let marking, matching selections and entity cards recognize entities that first appear past your installed X-Ray coverage, using only the next checkpoint built past your reading position (never a later one). Identification only: such names get short-dash marks and a card that, by default, shows just the tapped name until you ask for the entry. Off = the plugin only knows entities up to your installed coverage."),
                            on_change = function(new_value, plugin)
                                if plugin.syncXrayMarks then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncXrayMarks()
                                    end)
                                end
                            end,
                        },
                        {
                            id = "xray_ahead_card",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Upcoming Entity Cards: %1"),
                                    require("koassistant.books.book_settings").xrayAheadCardLabel(f.xray_ahead_card))
                            end,
                            path = "features.xray_ahead_card",
                            default = "name",
                            options = {
                                { value = "name", text = _("Name only, tap to show a one-line description") },
                                { value = "entry", text = _("First sentence right away") },
                            },
                            help_text = _("What the card shows first for an upcoming entity, known only from the next checkpoint built past your reading position. Name only shows the tapped name as written and its category; a tap on the card adds the entry's first sentence, and another tap opens the full entry after a confirmation, whatever the spoiler setting. First sentence right away skips the first step. When that checkpoint reaches more than about a third of the book past your page (one made of the whole book, while you are still near its start), its sentences were written knowing how things go on: the card then keeps to the name and category in both, and a tap asks before it opens the full entry. The confirmation box also offers Matching…, to stop a wrong underline without reading the entry. Can be overridden per book."),
                            enabled_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return f.xray_show_ahead_entities ~= false
                            end,
                        },
                        {
                            id = "xray_card_length",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Card Shows: %1"),
                                    require("koassistant.books.book_settings").xrayCardLengthLabel(f.xray_card_length))
                            end,
                            path = "features.xray_card_length",
                            default = "sentence",
                            options = {
                                { value = "sentence", text = _("First sentence only") },
                                { value = "full", text = _("Full entry") },
                            },
                            help_text = _("How much of an entry the card shows for entities already in your installed X-Ray. First sentence keeps the card to a one-line identification, with the full entry a tap away. Full entry shows the entry's own text: its description and what its page has under it, such as its Significance (swipe to scroll it). Can be overridden per book."),
                        },
                        {
                            id = "xray_card_connections",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Connections on the Card: %1"),
                                    require("koassistant.books.book_settings").xrayCardLineLabel(f.xray_card_connections or "always"))
                            end,
                            path = "features.xray_card_connections",
                            default = "always",
                            options = {
                                { value = "always", text = _("Always") },
                                { value = "full", text = _("With the full entry") },
                                { value = "never", text = _("Never") },
                            },
                            help_text = _("The small line under the card's text that names who the entry is connected with; a tap on a name there shows that entry's card. With the full entry: only on a card that shows the whole entry (see Card Shows). A card that is too tall for its place leaves the line out by itself."),
                        },
                        {
                            id = "xray_card_names",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Other Names on the Card: %1"),
                                    require("koassistant.books.book_settings").xrayCardLineLabel(f.xray_card_names or "full"))
                            end,
                            path = "features.xray_card_names",
                            default = "full",
                            options = {
                                { value = "always", text = _("Always") },
                                { value = "full", text = _("With the full entry") },
                                { value = "never", text = _("Never") },
                            },
                            help_text = _("The small line \"Also known as: ...\" under the name on the card. With the full entry: only on a card that shows the whole entry (see Card Shows). The entry's own page always has it."),
                        },
                        {
                            id = "xray_card_landing",
                            type = "toggle",
                            text = _("Entity Card First"),
                            path = "features.xray_card_landing",
                            default = true,
                            help_text = _("Exact entity hits (tapping a marked word or a name on an entry's page, or selecting text that matches an entity) open a compact card first: the name, category and role, and a one-line identification, with the full entry a tap on the card away. An entity known only from the next checkpoint built past your reading position goes through stages instead (see Upcoming Entity Cards): its name, one line, then the full entry after a confirmation, whatever the spoiler setting. Off = open the full entry directly; an upcoming entity still goes through its stages."),
                            on_change = function(new_value, plugin)
                                if plugin.syncXrayMarks then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncXrayMarks()
                                    end)
                                end
                            end,
                        },
                        {
                            id = "xray_card_style",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local mode = f.xray_card_style or "footnote"
                                local labels = {
                                    footnote = _("Footnote Panel"),
                                    popup = _("Floating Popup"),
                                }
                                return T(_("Card Style: %1"), labels[mode] or mode)
                            end,
                            path = "features.xray_card_style",
                            default = "footnote",
                            options = {
                                { value = "footnote", text = _("Footnote panel (bottom of the screen)") },
                                { value = "popup", text = _("Floating popup (near the tapped word)") },
                            },
                            help_text = _("How the entity card is presented. The footnote panel slides in at the bottom of the screen, like KOReader's footnote popups, and follows the book's margins and font size. The floating popup is a small window anchored next to the tapped word. In both, a tap on an underlined name in the card shows that entry's card, a tap on the rest of it opens the full entry (an upcoming entity's card moves to its next stage), and a tap outside closes it."),
                        },
                        {
                            id = "xray_marking_density",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local mode = f.xray_marking_density or "10"
                                local labels = {
                                    all = _("All Occurrences"),
                                    first = _("Once per Page"),
                                    ["10"] = _("After 10 Unseen Pages"),
                                    ["25"] = _("After 25 Unseen Pages"),
                                    once = _("First Appearance Only"),
                                }
                                return T(_("Marking Density: %1"), labels[mode] or mode)
                            end,
                            path = "features.xray_marking_density",
                            default = "10",
                            options = {
                                { value = "first", text = _("Once per page") },
                                { value = "10", text = _("Only after 10 unseen pages") },
                                { value = "25", text = _("Only after 25 unseen pages") },
                                { value = "once", text = _("First appearance only") },
                                { value = "all", text = _("All occurrences") },
                            },
                            help_text = _("How often an entity gets marked. Once per page marks its first occurrence on every page it appears. The unseen-pages options re-mark it only after it has been absent that long, so newly returning names stand out while constant companions stay quiet. First appearance marks it once in the whole book; all occurrences marks every one."),
                            on_change = function(new_value, plugin)
                                if plugin.syncXrayMarks then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncXrayMarks()
                                    end)
                                end
                            end,
                        },
                        {
                            id = "xray_marking_families",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local mode = f.xray_marking_families or "all"
                                local labels = {
                                    all = _("All Entities"),
                                    people = _("People Only"),
                                    people_places = _("People & Places"),
                                }
                                return T(_("Mark: %1"), labels[mode] or mode)
                            end,
                            path = "features.xray_marking_families",
                            default = "all",
                            options = {
                                { value = "all", text = _("All entities") },
                                { value = "people", text = _("People only") },
                                { value = "people_places", text = _("People and places") },
                            },
                            help_text = _("Which kinds of X-Ray entities get marked on the page. People covers characters and key figures; places adds locations."),
                            on_change = function(new_value, plugin)
                                if plugin.syncXrayMarks then
                                    local UIManager = require("ui/uimanager")
                                    UIManager:nextTick(function()
                                        plugin:syncXrayMarks()
                                    end)
                                end
                            end,
                        },
                        {
                            -- What a tap on X-Ray does (AskGPT:_xrayTapOpens)
                            id = "xray_button_opens",
                            type = "radio",
                            quick = 1,
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("X-Ray Button Opens: %1"),
                                    f.xray_button_opens == "popup" and _("The Popup") or _("The X-Ray"))
                            end,
                            path = "features.xray_button_opens",
                            default = "xray",
                            options = {
                                { value = "xray", text = _("The X-Ray itself, once the book has one") },
                                { value = "popup", text = _("The popup (View, updates, versions, sections)") },
                            },
                            help_text = _("What a tap on X-Ray opens, in Quick Actions, in the chat window's actions and from a gesture, once the book has an X-Ray. The X-Ray itself opens at once: updating, versions and Section X-Rays are in its menu (☰), and a long press on the button still offers the popup. The popup has View first, then those rows. A book with no X-Ray always gets the popup, where you create one."),
                        },
                        {
                            id = "xray_entry_lists",
                            type = "radio",
                            quick = 1,
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local picked = f.xray_entry_lists
                                return T(_("Entry Lists: %1"),
                                    picked == "names" and _("Names Only")
                                    or picked == "compact" and _("Compact")
                                    or picked == "two_lines" and _("Two Lines")
                                    or _("Roomy"))
                            end,
                            path = "features.xray_entry_lists",
                            default = "roomy",
                            options = {
                                { value = "roomy", text = _("Roomy (a larger name, a line of description)") },
                                { value = "two_lines", text = _("Two lines of description") },
                                { value = "compact", text = _("Compact (more entries on a page)") },
                                { value = "names", text = _("Names only") },
                            },
                            help_text = _("How the X-Ray's lists show their entries: a category's page (Cast, World, Ideas and the others), search results and the lists Look up in X-Ray opens. Roomy writes each name larger and in bold, with the start of its description underneath (for an entry found by a word of its description, the sentence with that word) and space around each entry. Two lines shows more of each description and fewer entries on a page. Compact keeps the name at the list's size and fits the most described entries on a page. Names only shows one line per entry, with its role or its category at the end of the row."),
                        },
                        {
                            id = "xray_appearances_rows",
                            type = "radio",
                            quick = 1,
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local mode = f.xray_appearances_rows or "compact"
                                return T(_("Chapter Appearances Rows: %1"),
                                    mode == "follow_toc" and _("KOReader ToC Settings") or _("Compact"))
                            end,
                            path = "features.xray_appearances_rows",
                            default = "compact",
                            options = {
                                { value = "compact", text = _("Compact (20 rows per page)") },
                                { value = "follow_toc", text = _("Follow KOReader's ToC settings") },
                            },
                            help_text = _("Row density for the Chapter Appearances tree in the X-Ray browser. Compact fits 20 rows per page; the other option follows KOReader's own Table of Contents items-per-page and font-size settings."),
                            separator = true,
                        },
                        {
                            id = "xray_versions_kept",
                            type = "spinner",
                            text = _("X-Ray Versions to Keep"),
                            path = "features.xray_versions_kept",
                            default = 5,
                            min = 0,
                            max = 20,
                            step = 1,
                            precision = "%d",
                            help_text = _("Whenever an update or redo overwrites the X-Ray, the outgoing version is archived: browse, view, or restore them via \"All versions\" in the X-Ray popup and browser menu. This sets how many are kept per book. The one that was just replaced always stays; of the others, the versions covering the least of the book are dropped first, oldest first among equally covering ones. 0 stops archiving new versions; already-archived ones stay until you delete them or the X-Ray itself. A version you replace by installing another one is always kept. Checkpoints are stored separately and are never trimmed by this."),
                            separator = true,
                        },
                        {
                            -- The page's buttons as one list (B943): ticked
                            -- and ordered by the reader (Constants.xrayEntryButtons)
                            id = "xray_entry_buttons",
                            type = "action",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Entry Page Buttons: %1"),
                                    #require("koassistant.core.constants").xrayEntryButtons(f))
                            end,
                            callback = "showXrayEntryButtons",
                            keep_menu_open = true,
                            help_text = _("The buttons on an X-Ray entry's page: tick the ones you want on the page and move them into your order. As shipped: Connections, Appearances, History and Chat about this. What is not ticked stays under More… on the page. A button with nothing for an entry is greyed out there. One setup for all books. Also in the gear menu of an entry's page."),
                        },
                        {
                            id = "xray_entry_connections",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Entry Page Connections: %1"),
                                    f.xray_entry_connections == "names" and _("Name Buttons") or _("One Button"))
                            end,
                            path = "features.xray_entry_connections",
                            default = "button",
                            options = {
                                { value = "button", text = _("One button that opens their list") },
                                { value = "names", text = _("Also a button for each, by name") },
                            },
                            help_text = _("How an X-Ray entry's page offers the entries it is connected to. One button: Connections opens their list in a popup, each with what ties the two. Name buttons: the page also draws a button for each connected entry, as many as Connection Buttons per Entry allows. Also in the gear menu of an entry's page."),
                        },
                        {
                            id = "xray_connection_buttons",
                            type = "spinner",
                            text = _("Connection Buttons per Entry"),
                            path = "features.xray_connection_buttons",
                            default = 9,
                            min = 0,
                            max = 30,
                            step = 1,
                            precision = "%d",
                            help_text = _("With Entry Page Connections set to name buttons, an entry's page turns each of its connections into a tappable button. A richly connected character can carry dozens, which crowd the description off the screen. This caps how many BOXES the block of buttons may use: past it the last box opens the full list. Repeated links to the same entry are always collapsed, whatever this is set to. 0 draws that one box alone."),
                            separator = true,
                        },
                        {
                            id = "spoiler_free_chat_xray",
                            type = "toggle",
                            text = _("Spoiler Protection"),
                            path = "features.spoiler_free_chat",
                            default = true,
                            help_text = _("Mirrors the Spoiler Protection setting in Chat & Export Settings. It also lives here because it steers X-Ray updates: when on, checkpoint installs follow your reading position; when off, the newest built checkpoint installs right away. Override per book in Book Settings (the Spoiler Protection and X-Ray updates rows)."),
                        },
                    },
                },
                -- Recap Reminder
                {
                    id = "recap_reminder_header",
                    type = "header",
                    text = _("Recap Reminder"),
                },
                {
                    id = "enable_recap_reminder",
                    type = "toggle",
                    text = _("Remind to Recap on Book Open"),
                    path = "features.enable_recap_reminder",
                    default = false,
                    help_text = _("Show a reminder to run Recap when you open a book you haven't read in a while."),
                },
                {
                    id = "recap_reminder_days",
                    type = "spinner",
                    text = _("Days Before Reminder"),
                    path = "features.recap_reminder_days",
                    default = 7,
                    min = 1,
                    max = 90,
                    step = 1,
                    precision = "%d",
                    help_text = _("Number of days since last reading before the reminder appears."),
                    depends_on = { id = "enable_recap_reminder", value = true },
                    separator = true,
                },
                -- End of Book
                {
                    id = "end_of_book_header",
                    type = "header",
                    text = _("End of Book"),
                },
                {
                    id = "enable_end_of_book_suggestion",
                    type = "toggle",
                    text = _("Suggest Next Read on Finish"),
                    path = "features.enable_end_of_book_suggestion",
                    default = true,
                    help_text = _("When you reach the end of a book, offer to suggest what to read next from your library. Needs Library Scan allowed (Ask asks first) and a folder to suggest from: a default scan folder, or one you picked before."),
                    separator = true,
                },
                -- Library
                {
                    id = "library_header",
                    type = "header",
                    text = _("Library"),
                },
                {
                    id = "enable_library_scanning_reading",
                    type = "dropdown",
                    text = _("Library Scan"),
                    path = "features.enable_library_scanning",
                    default = false,
                    options = PRIVACY_VALUE_OPTIONS,
                    help_text = _("The same value as in Privacy & Data: whether the titles, authors and reading status of the books in your scan folders may go to the AI for the library actions. Ask (the default) asks at each run, showing the folders to tick; Allow sends without a question; Never refuses those actions. A library action lets you pick its folders for that run: the default scan folders below start ticked, and you can add others."),
                },
                {
                    id = "library_scan_folders_reading",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local folders = f.library_scan_folders or {}
                        if #folders == 0 then
                            return _("Default Scan Folders: None")
                        else
                            return T(_("Default Scan Folders: %1"), #folders)
                        end
                    end,
                    enabled_func = function(plugin)
                        -- usable unless the book list is Never (the question comes at the run)
                        return require("koassistant.request.privacy_gates").summary({ features = plugin.settings:readSetting("features") or {} }).book_list.state ~= "never"
                    end,
                    help_text = _("The folders a library action starts with: ticked by default, and you can untick them or add others for that run. None has to be set here."),
                    callback = "getLibraryFoldersMenuItems",
                },
                {
                    -- B108: also behind a folder's long press in the file browser
                    -- and the Folder button of Book Settings
                    id = "folder_settings",
                    type = "action",
                    text_func = function()
                        local n = #require("koassistant.books.folder_settings").list()
                        return T(_("Folder Settings: %1"), n == 0 and _("None") or n)
                    end,
                    callback = "showFolderSettings",
                    keep_menu_open = true,
                    help_text = _("Settings for every book in a folder and its subfolders: domain, language, spoiler protection, what may be sent to the AI and more. The books you add later follow them too. A book's own setting and its group's count first.\n\nThe number is how many folders have settings. Long-pressing a folder in the file browser and the Folder button in Book Settings open them as well."),
                },
            },
        },

        -- AI Language Settings submenu
        {
            id = "ai_language_settings",
            type = "submenu",
            text = _("AI Language Settings"),
            -- 🌍 as on the panels' Languages tile; 🌐 is the web-search glyph
            -- (action indicators, Web chip) and must not double as language
            emoji = "🌍",
            items = {
                {
                    id = "interaction_languages",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local langs = f.interaction_languages or {}
                        if #langs == 0 then
                            -- Fall back to old format for display
                            local old = f.user_languages or ""
                            if old == "" then
                                -- Show auto-detected language if available
                                local Languages = require("koassistant.core.languages")
                                local detected = Languages.detectFromKOReader()
                                if detected then
                                    return T(_("Your Languages: %1 (auto)"), Languages.getDisplay(detected))
                                end
                                return _("Your Languages: (not set)")
                            end
                            return T(_("Your Languages: %1"), old)
                        end
                        -- Convert to native script display
                        local display_langs = {}
                        for _i, lang in ipairs(langs) do
                            table.insert(display_langs, plugin:getLanguageDisplay(lang))
                        end
                        return T(_("Your Languages: %1"), table.concat(display_langs, ", "))
                    end,
                    callback = "buildInteractionLanguagesSubmenu",
                },
                {
                    id = "primary_language",
                    type = "submenu",
                    text_func = function(plugin)
                        local primary = plugin:getEffectivePrimaryLanguage()
                        if not primary or primary == "" then
                            return _("Primary Language: (not set)")
                        end
                        return T(_("Primary Language: %1"), plugin:getLanguageDisplay(primary))
                    end,
                    callback = "buildPrimaryLanguageMenu",
                },
                {
                    id = "additional_languages",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local langs = f.additional_languages or {}
                        if #langs == 0 then
                            return _("Additional Languages: (none)")
                        end
                        -- Convert to native script display
                        local display_langs = {}
                        for _i, lang in ipairs(langs) do
                            table.insert(display_langs, plugin:getLanguageDisplay(lang))
                        end
                        return T(_("Additional Languages: %1"), table.concat(display_langs, ", "))
                    end,
                    callback = "buildAdditionalLanguagesSubmenu",
                },
                {
                    id = "answer_in_book_language",
                    type = "toggle",
                    text = _("Answer in the Book's Language"),
                    path = "features.answer_in_book_language",
                    default = false,
                    help_text = _("Off by default. When on, a request about a book whose text is in one of Your Languages is answered in that language, as if it were the book's AI response language in Book Settings ▸ Languages: writing in another of your languages, or asking for one, still switches. The book's language is the Book text language picked there, else the one the book records. A book's own AI response language wins; translation and dictionary languages do not change."),
                },
                {
                    id = "book_text_language",
                    type = "dropdown",
                    text = _("Tell the AI the Book's Language"),
                    path = "features.book_text_language",
                    default = "off",
                    options = {
                        { value = "off", label = _("Off") },
                        { value = "metadata", label = _("From the book's metadata") },
                    },
                    help_text = _("Off by default: most readers read and chat in one language. When on, Text Search tells the AI what language the book's text is in (from the book's metadata, when recorded), so it searches in that language even if you ask in another. Override per book or group in Book Settings ▸ Languages, where you can also pick or type a language."),
                },
            },
        },

        -- Dictionary Settings
        {
            id = "dictionary_settings",
            type = "submenu",
            text = _("Dictionary Settings"),
            quick_text = _("Dictionary"),
            emoji = "📔",
            items = {
                -- Grouped under headers (B785): the language row leads without
                -- one (it names itself; with a "Language" header a later header
                -- fell alone at the foot of the first page, ten rows a page).
                -- (Popup visibility toggle + popup-actions manager live in
                -- Menus & Buttons; behavior settings stay here)
                {
                    id = "dictionary_language",
                    type = "submenu",
                    quick = 1,
                    text_func = function(plugin)
                        -- One name on every screen: "Dictionary Language" (it read
                        -- "Response Language" here alone, which Book Settings uses
                        -- for the language the AI answers in)
                        local f = plugin.settings:readSetting("features") or {}
                        local lang = f.dictionary_language
                        local primary = plugin:getEffectivePrimaryLanguage() or "English"
                        if lang == "__FOLLOW_PRIMARY__" then
                            return T(_("Dictionary Language: %1"), T(_("Follow Primary (%1)"), plugin:getLanguageDisplay(primary)))
                        elseif lang == nil or lang == "" or lang == "__FOLLOW_TRANSLATION__" then
                            local SystemPrompts = require("koassistant.prompts.system_prompts")
                            local translation = SystemPrompts.translationFollowsPrimary(f) and primary or f.translation_language
                            return T(_("Dictionary Language: %1"), T(_("Follow Translation (%1)"), plugin:getLanguageDisplay(translation)))
                        end
                        return T(_("Dictionary Language: %1"), plugin:getLanguageDisplay(lang))
                    end,
                    callback = "buildDictionaryLanguageMenu",
                    help_text = _("The language dictionary answers are written in. It follows the Translation Language unless you pick another one here."),
                    separator = true,
                },
                {
                    id = "dictionary_start_header",
                    type = "header",
                    text = _("Starting a lookup"),
                },
                {
                    id = "dictionary_bypass_enabled",
                    type = "toggle",
                    quick = 2,
                    text = _("Bypass KOReader Dictionary"),
                    path = "features.dictionary_bypass_enabled",
                    default = false,
                    help_text = _("A long-press on a word runs the Bypass Action in place of KOReader's dictionary, whatever KOReader's own Long-press on text settings say. Turn it off and KOReader does its own thing again. KOReader's Dictionary button in the highlight menu still opens its dictionary. Can also be toggled with a gesture."),
                    on_change = function(new_value, plugin)
                        -- Re-sync the bypass when setting changes
                        if plugin.syncDictionaryBypass then
                            local UIManager = require("ui/uimanager")
                            UIManager:nextTick(function()
                                plugin:syncDictionaryBypass()
                            end)
                        end
                        -- turned on while KOReader's Long-press action is "Do
                        -- nothing": say so, offer the one tap (B792, B799)
                        if new_value and plugin.warnIfLongPressBlocks then
                            plugin:warnIfLongPressBlocks("dictionary")
                        end
                    end,
                },
                {
                    id = "dictionary_bypass_action",
                    type = "submenu",
                    quick = 2,
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local action_id = f.dictionary_bypass_action or "quick_define"
                        -- the reader's own actions by name too (B610)
                        local name = require("koassistant.prompts.action_service").bypassActionName(plugin, "highlight", action_id)
                        return T(_("Bypass Action: %1"), name or T(_("%1 (no longer exists)"), action_id))
                    end,
                    callback = "buildDictionaryBypassActionMenu",
                    help_text = _("The action a long-pressed word runs while the dictionary bypass is on. With Look up in X-Ray, a word that has an X-Ray entry opens it directly; any other word goes to KOReader's dictionary. The AI button under KOReader's dictionary in the Minimal Popup runs this action too (Buttons in the Popup, below), whether the bypass is on or off."),
                },
                {
                    -- A second door (B796) to Highlight Settings' row: the same
                    -- key, list and question, so the two cannot differ
                    id = "dictionary_short_selection_words",
                    type = "dropdown",
                    quick = 2,
                    text = _("Short Selections as a Word"),
                    path = "features.short_selection_words",
                    default = 1,
                    options = SHORT_SELECTION_OPTIONS,
                    on_change = shortSelectionsChanged,
                    help_text = _("A selection of up to this many words is looked up like a single long-pressed word: in KOReader's dictionary, or by the dictionary bypass's action when that is on. Off by default. The same setting as Highlight Settings, Short Selections as a Word."),
                    separator = true,
                },
                {
                    id = "dictionary_sent_header",
                    type = "header",
                    text = _("What is sent"),
                },
                {
                    id = "dictionary_context_mode",
                    type = "submenu",
                    quick = 3,
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        -- Must match BookSettings.resolveDictionaryContext (D1: "sentence")
                        local mode = f.dictionary_context_mode or "sentence"
                        local labels = {
                            sentence = _("Sentence"),
                            paragraph = _("Paragraph"),
                            characters = _("Characters"),
                            none = _("None"),
                        }
                        return T(_("Context Mode: %1"), labels[mode] or mode)
                    end,
                    callback = "buildDictionaryContextModeMenu",
                    help_text = _("How much text around the word goes along with a dictionary action: Quick Define, Dictionary, Deep Analysis, and any of yours that has the tick Dictionary action on its page. The Ctx button in the dictionary window turns it on or off for one lookup; Book Settings can hold a book's own."),
                },
                {
                    id = "dictionary_context_chars",
                    type = "spinner",
                    text = _("Context Characters"),
                    path = "features.dictionary_context_chars",
                    default = 100,
                    min = 20,
                    max = 500,
                    step = 10,
                    help_text = _("Number of characters to include before/after the word when Context Mode is 'Characters'"),
                    enabled_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return f.dictionary_context_mode == "characters"
                    end,
                    separator = true,
                },
                {
                    id = "dictionary_answer_header",
                    type = "header",
                    text = _("The answer"),
                },
                {
                    id = "dictionary_show_excerpt",
                    type = "toggle",
                    text = _("Show Excerpt"),
                    path = "features.dictionary_show_excerpt",
                    default = false,
                    help_text = _("Show a short excerpt of the text around the looked-up word above the answer, with the word in bold. Only for lookups that send context (Context Mode is not None). Nothing extra is sent. Also on the gear menu of dictionary windows."),
                },
                {
                    id = "dictionary_enable_streaming",
                    type = "toggle",
                    text = _("Enable Streaming"),
                    path = "features.dictionary_enable_streaming",
                    default = true,
                    help_text = _("Show a dictionary answer while it arrives. Turn off to wait for the whole answer. An action that is one of the Minimal Popup's gives its answer whole while the popup is on, whatever this says."),
                },
                {
                    id = "dictionary_text_mode",
                    type = "toggle",
                    text = _("Text Mode for Dictionary"),
                    path = "features.dictionary_text_mode",
                    default = false,
                    help_text = _("Use Plain Text in dictionary windows whatever the View Mode."),
                },
                {
                    -- KOReader's dictionaries in the Minimal Popup (B832;
                    -- koassistant/ui/dict_popup.lua reads it per lookup). A
                    -- second door: the Minimal Popup screen's row (the same key).
                    -- On the tile's long-press panel under a shorter name (B921)
                    id = "dictionary_in_popup",
                    type = "toggle",
                    quick = 2,
                    quick_text = _("KOReader's Dictionary in the Popup"),
                    text = _("Show KOReader's Dictionary in the Minimal Popup"),
                    path = "features.dictionary_in_popup",
                    default = false,
                    help_text = _("A long-press on a word shows the definitions of KOReader's own dictionaries in the Minimal Popup, beside the word, in place of KOReader's dictionary window. No AI is asked and nothing is sent. With several dictionaries, tap the arrows at the bottom of the popup (hold one for the first or the last), swipe left or right, or tap the dictionary's name for the list. Tap a link to another entry to look it up. Tap anywhere else in the popup to open KOReader's dictionary window for the same word; tap outside to close it. The + keeps the definition as the word's note. Wikipedia, a word with no definition and a word looked up inside KOReader's dictionary window open KOReader's window as before. While Bypass KOReader Dictionary is on, a long-press runs its action instead. Off by default. The same switch as Minimal Popup → Show KOReader's Dictionary in the Minimal Popup."),
                },
                {
                    -- B895: the popup's own choice; the note's is Headword in the Note
                    id = "dict_popup_headword",
                    type = "dropdown",
                    text = _("Headword in the Popup"),
                    path = "features.dict_popup_headword",
                    default = "always",
                    options = {
                        { value = "always", label = _("Always") },
                        { value = "differs", label = _("When it differs") },
                        { value = "never", label = _("Never") },
                    },
                    depends_on = { id = "dictionary_in_popup", value = true },
                    help_text = _("A dictionary lists a word under its headword: \"sow\" for \"sowed\". When KOReader's dictionary shows in the Minimal Popup, the headword stands in bold above the definition, as at the top of KOReader's dictionary window: always, only when it is not the word in the book, or never. It is not shown twice (a definition that starts with its headword). What is saved in a note follows Headword in the Note."),
                },
                {
                    -- B921: which dictionary an entry is from, at the popup's foot
                    id = "dict_popup_name",
                    type = "dropdown",
                    text = _("Dictionary Name in the Popup"),
                    path = "features.dict_popup_name",
                    default = "several",
                    options = {
                        { value = "several", label = _("With several entries") },
                        { value = "always", label = _("Always") },
                        { value = "never", label = _("Never") },
                    },
                    depends_on = { id = "dictionary_in_popup", value = true },
                    help_text = _("When KOReader's dictionary shows in the Minimal Popup, the name of the dictionary an entry is from stands in small grey text at the bottom of the popup, beside the arrows: only when a word has entries to turn through, always, or never. With several entries, tap it for the list of them. A long name is cut short. It never makes the popup wider."),
                },
                {
                    -- B1009: a row of buttons under the entry (dict_popup.lua,
                    -- rowButtons); which ones is the list below
                    id = "dict_popup_row",
                    type = "toggle",
                    text = _("Buttons in the Popup"),
                    path = "features.dict_popup_row",
                    default = false,
                    depends_on = { id = "dictionary_in_popup", value = true },
                    help_text = _("When KOReader's dictionary shows in the Minimal Popup, a row of buttons stands under the definition: Wikipedia, Search in the book, Translate, your AI action for a word (hold it for your other actions), and More… for the rest. The popup is then one row taller and always equally wide. Off by default. Which buttons, and in which order: Minimal Popup Buttons, the next row. Also in the menu of the popup's + (hold it)."),
                },
                {
                    -- A second door to Menus & Buttons' row: the same list
                    id = "dictionary_popup_buttons",
                    type = "action",
                    text_func = dictPopupButtonsText,
                    callback = "showDictPopupButtons",
                    keep_menu_open = true,
                    depends_on = { { id = "dictionary_in_popup", value = true }, { id = "dict_popup_row", value = true } },
                    help_text = _("The buttons under KOReader's dictionary in the Minimal Popup: tick the ones you want on the row and move them into your order. The same list as Menus & Buttons, Window buttons, Minimal Popup Buttons."),
                    separator = true,
                },
                {
                    id = "dictionary_keep_header",
                    type = "header",
                    text = _("Keeping"),
                },
                {
                    -- One list, two doors: the same list as under Saved Answers & Anki
                    id = "dictionary_auto_note",
                    type = "submenu",
                    quick = 3,
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local n = 0
                        for _k in pairs(Constants.resolveAutoNoteActions(f.auto_note_actions)) do n = n + 1 end
                        if n == 0 then return _("Auto-save Answers as Notes: Off") end
                        return T(_("Auto-save Answers as Notes: %1"), n)
                    end,
                    callback = "buildAutoNoteActionsMenu",
                    help_text = _("Tick Quick Define or Dictionary here and every such answer for a word you long-press is saved automatically as a note on that word, with no tap. The same list as under Saved Answers & Anki, Auto-save Answers as Notes."),
                },
                {
                    -- A second door (B796) to Menus & Buttons' row: the same key
                    id = "dictionary_show_note",
                    type = "toggle",
                    text = _("Show +Note"),
                    path = "features.show_note_in_dictionary",
                    default = true,
                    depends_on = { id = "enable_dictionary_hook", value = true },
                    help_text = _("A +Note button in KOReader's dictionary popup, for a word you looked up in a book: it saves the definition on screen as a note on that word. No AI is used. The same switch as Menus & Buttons, Dictionary popup, Show +Note."),
                },
                {
                    id = "dict_selection_saves_note",
                    type = "toggle",
                    text = _("Selecting Part of a Definition Saves It"),
                    path = "features.dict_selection_saves_note",
                    default = false,
                    help_text = _("In KOReader's dictionary popup, for a word you looked up in a book: selecting part of the definition saves that part at once as the note on the word and closes the popup. It takes the place of KOReader's lookup of the selected text there. Off by default."),
                },
                {
                    -- The dictionary's entry word above a definition kept from
                    -- KOReader's dictionary, and in the Anki file's Headword
                    -- column (B794; DictButtons.headwordLine, AnkiExport.row)
                    id = "dict_note_headword",
                    type = "dropdown",
                    text = _("Headword in the Note"),
                    path = "features.dict_note_headword",
                    default = "differs",
                    options = {
                        { value = "differs", label = _("When it differs") },
                        { value = "always", label = _("Always") },
                        { value = "never", label = _("Never") },
                    },
                    help_text = _("A dictionary lists a word under its headword: \"sow\" for \"sowed\". When you save a definition from KOReader's dictionary popup, the headword can stand above it in the note, on a line of its own: only when it is not the word in the book, always, or never. It is not written twice (a definition that starts with its headword, a second part of the same entry).\n\nIn the file for Anki the headword is never part of the Back. It has a column of its own, Headword (Saved Answers & Anki, Anki Columns, unticked at first), filled by the same choice."),
                },
                {
                    id = "dictionary_note_content",
                    type = "dropdown",
                    text = _("Note Content"),
                    path = "features.dictionary_note_content",
                    default = "response",
                    options = {
                        { value = "global", label = _("Follow global setting") },
                        { value = "ask", label = _("Ask every time") },
                        { value = "full", label = Constants.contentLabel("full") },
                        { value = "qa", label = Constants.contentLabel("qa") },
                        { value = "response", label = _("Definition only (Recommended)") },
                        { value = "everything", label = _("Everything (debug)") },
                    },
                    help_text = _("What a note takes when you save a dictionary action's answer."),
                },
                {
                    id = "dictionary_copy_content",
                    type = "dropdown",
                    text = _("Copy Content"),
                    path = "features.dictionary_copy_content",
                    default = "response",
                    options = {
                        { value = "global", label = _("Follow global setting") },
                        { value = "ask", label = _("Ask every time") },
                        { value = "full", label = Constants.contentLabel("full") },
                        { value = "qa", label = Constants.contentLabel("qa") },
                        { value = "response", label = _("Definition only (Recommended)") },
                        { value = "everything", label = _("Everything (debug)") },
                    },
                    help_text = _("What Copy takes of a dictionary action's answer."),
                },
                {
                    id = "dictionary_disable_auto_save",
                    type = "toggle",
                    text = _("Disable Auto-save for Dictionary"),
                    path = "features.dictionary_disable_auto_save",
                    default = true,
                    help_text = _("On: the answers of dictionary actions (the tick on an action's page) are not saved as chats by themselves. Save one from the chat window, or write a reply, and it is a chat like any other. Off: they follow your general chat saving settings."),
                },
                {
                    -- Under Keeping (B796): whether a looked-up word is kept
                    -- in KOReader's Vocabulary Builder
                    id = "dictionary_bypass_vocab_add",
                    type = "toggle",
                    text = _("Bypass: Follow Vocab Builder Auto-add"),
                    path = "features.dictionary_bypass_vocab_add",
                    default = true,
                    help_text = _("When enabled, dictionary bypass follows KOReader's Vocabulary Builder auto-add setting. Disable if you use bypass for analysis of words you already know and don't want them added."),
                },
            },
        },

        -- Translate Settings
        {
            id = "translate_settings",
            type = "submenu",
            text = _("Translate Settings"),
            quick_text = _("Translate"),
            emoji = Constants.SIGNS.translate,
            items = {
                -- Who translates (B785): the AI model, or KOReader's translator
                -- with no AI. One value for all books; a book's own is in Book
                -- Settings ▸ Languages and one run's in the hold menu
                -- (BookSettings.resolveTranslateEngine reads all three).
                {
                    id = "translate_engine_header",
                    type = "header",
                    text = _("Translator and language"),
                },
                {
                    id = "translate_engine",
                    type = "dropdown",
                    quick = 1,
                    quick_choices = true,
                    text = _("Translate With"),
                    path = "features.translate_engine",
                    default = "ai",
                    options = {
                        { value = "ai", label = _("AI model") },
                        { value = "machine", label = _("Google Translate (no AI)"), short = _("Google Translate") },
                    },
                    help_text = _("Who translates when you use Translate (KOA), Translate Page or a bypass set to Translate.\n\nAI model: your AI provider.\n\nGoogle Translate: no AI and no key. The text you translate is sent to Google, through the service KOReader's own Translate uses. Nothing else is sent. It is fast and gives the same result every time; an AI model reads context and idiom better.\n\nA book can have its own choice (Book Settings, Languages), and a long-press on Translate offers the other one for a single translation."),
                },
                -- The translation language: ONE control, the list (its first row
                -- follows the primary language). It was a switch plus the list
                -- the switch revealed, and unticking the switch alone changed
                -- nothing. `translation_use_primary` stays a key the list
                -- writes (SystemPrompts.translationFollowsPrimary reads it).
                {
                    id = "translation_language",
                    type = "submenu",
                    quick = 1,
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        if require("koassistant.prompts.system_prompts").translationFollowsPrimary(f) then
                            local primary = plugin:getEffectivePrimaryLanguage() or "English"
                            return T(_("Translation Language: %1"), T(_("Follow Primary (%1)"), plugin:getLanguageDisplay(primary)))
                        end
                        return T(_("Translation Language: %1"), plugin:getLanguageDisplay(f.translation_language))
                    end,
                    callback = "buildTranslationLanguageMenu",
                    help_text = _("The language Translate translates into. It follows your primary language unless you pick another one here."),
                },
                -- KOReader's own Translate in the plugin's popup and window
                -- (B785): read at each call by main.lua's wrappers of
                -- ReaderHighlight's translate and onTranslateCurrentPage
                -- (AskGPT:syncTranslateTakeover). On the Translate tile's panel
                -- too, first of its switches (the maintainer, 2026-12-02).
                {
                    id = "translate_takeover_koreader",
                    type = "toggle",
                    quick = 2,
                    text = _("Take Over KOReader's Translate"),
                    path = "features.translate_takeover_koreader",
                    default = false,
                    help_text = _("KOReader has a Translate of its own: a button in the highlight menu, a long-press action and Translate current page. With this on, each of them shows its translation in KOAssistant's popup or window instead of KOReader's, where you can keep it as a note with one tap.\n\nIt still translates with Google Translate, whatever Translate With says, and into the Translation Language above. So Translate can be Google's and Translate (KOA) your AI model's, side by side.\n\nOff: KOReader's own translation window. The Translate button in KOReader's dictionary window always stays KOReader's."),
                    separator = true,
                },
                {
                    id = "translate_sent_header",
                    type = "header",
                    text = _("What is sent"),
                },
                {
                    id = "translate_use_context",
                    type = "toggle",
                    quick = 2,
                    text = _("Include Surrounding Context"),
                    path = "features.translate_use_context",
                    default = false,
                    help_text = _("Send the text around the highlight along with translations, so the AI can resolve pronouns, tone, and ambiguous words. Uses the Surrounding Context mode from Highlight Settings (sentence when that is off). For words you select inside a window (a footnote, a looked-up entry, an answer) it sends that window's text, as much as Menus & Buttons → Text Sent Along from a Window says. Never applies to full-page translation, and Google Translate is never given it."),
                    separator = true,
                },
                {
                    id = "translate_answer_header",
                    type = "header",
                    text = _("The answer"),
                },
                {
                    id = "translate_enable_streaming",
                    type = "toggle",
                    text = _("Enable Streaming"),
                    path = "features.translate_enable_streaming",
                    default = true,
                    help_text = _("Show a translation while it arrives. While Translate is one of the Minimal Popup's actions and the popup is on, a translation of selected text arrives whole, whatever this says."),
                },
                -- Original text visibility
                {
                    id = "translate_hide_highlight_mode",
                    type = "radio",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        -- Default matches schema default (hide_long)
                        local mode = f.translate_hide_highlight_mode or "hide_long"
                        local labels = {
                            follow_global = _("Follow Global"),
                            always_hide = _("Always Hide"),
                            hide_long = _("Hide Long"),
                            never_hide = _("Never Hide"),
                        }
                        return T(_("Original Text: %1"), labels[mode] or mode)
                    end,
                    path = "features.translate_hide_highlight_mode",
                    default = "hide_long",
                    help_text = _("Whether the text you translated is shown above the translation."),
                    options = {
                        { value = "follow_global", text = _("Follow Global (Display Settings)") },
                        { value = "always_hide", text = _("Always Hide") },
                        { value = "hide_long", text = _("Hide Long (by character count)") },
                        { value = "never_hide", text = _("Never Hide") },
                    },
                },
                {
                    id = "translate_long_highlight_threshold",
                    type = "spinner",
                    text = _("Long Text Threshold"),
                    path = "features.translate_long_highlight_threshold",
                    default = 280,
                    min = 50,
                    max = 1000,
                    step = 10,
                    help_text = _("Character count above which text is considered 'long'. Used when Original Text is set to 'Hide Long'."),
                    enabled_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return (f.translate_hide_highlight_mode or "hide_long") == "hide_long"
                    end,
                },
                {
                    id = "translate_hide_full_page",
                    type = "toggle",
                    text = _("Hide for Full Page Translate"),
                    path = "features.translate_hide_full_page",
                    default = true,
                    help_text = _("Always hide original text for full page translations. Overrides all other visibility settings when enabled. Disable to use your normal Original Text setting above."),
                    separator = true,
                },
                {
                    id = "translate_keep_header",
                    type = "header",
                    text = _("Keeping"),
                },
                {
                    -- One value, two doors: Translate's place on the list under
                    -- Saved Answers & Anki (Auto-save Answers as Notes)
                    id = "translate_auto_note",
                    type = "action",
                    quick = 2,
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        if Constants.resolveAutoNoteActions(f.auto_note_actions).translate then
                            return _("Auto-save Translations as Notes: On")
                        end
                        return _("Auto-save Translations as Notes: Off")
                    end,
                    callback = "toggleAutoNoteTranslate",
                    keep_menu_open = true,
                    help_text = _("Every translation of text you select is saved automatically as a note on that text, with no tap. The same switch as Translate under Saved Answers & Anki, Auto-save Answers as Notes."),
                },
                {
                    id = "translate_note_content",
                    type = "dropdown",
                    text = _("Note Content"),
                    path = "features.translate_note_content",
                    default = "response",
                    options = {
                        { value = "global", label = _("Follow global setting") },
                        { value = "ask", label = _("Ask every time") },
                        { value = "full", label = Constants.contentLabel("full") },
                        { value = "qa", label = Constants.contentLabel("qa") },
                        { value = "response", label = _("Translation only") },
                        { value = "everything", label = _("Everything (debug)") },
                    },
                    help_text = _("What to include when saving to note in translate view."),
                },
                {
                    id = "translate_copy_content",
                    type = "dropdown",
                    text = _("Copy Content"),
                    path = "features.translate_copy_content",
                    default = "response",
                    options = {
                        { value = "global", label = _("Follow global setting") },
                        { value = "ask", label = _("Ask every time") },
                        { value = "full", label = Constants.contentLabel("full") },
                        { value = "qa", label = Constants.contentLabel("qa") },
                        { value = "response", label = _("Translation only") },
                        { value = "everything", label = _("Everything (debug)") },
                    },
                    help_text = _("What to include when copying in translate view."),
                },
                -- Translate view settings
                {
                    id = "translate_disable_auto_save",
                    type = "toggle",
                    text = _("Disable Auto-Save for Translate"),
                    path = "features.translate_disable_auto_save",
                    default = true,
                    help_text = _("Translations are not auto-saved. Save manually via → Chat button."),
                },
            },
        },

        -- Minimal Popup (chrome-less anchored response popup — registered actions only)
        {
            id = "minimal_popup_settings",
            type = "submenu",
            text = _("Minimal Popup"),
            emoji = "💭",
            items = {
                {
                    id = "minimal_popup_mode",
                    type = "dropdown",
                    text = _("Minimal Popup View"),
                    path = "features.minimal_popup_mode",
                    -- Internal value "short" predates the fit-based rename; it
                    -- means "when it fits". The default is Always since v0.26
                    -- (B809: a long answer scrolls beside its selection); it is
                    -- written once, in Constants, and Constants.minimalPopupMode
                    -- is the one read.
                    default = Constants.DEFAULT_MINIMAL_POPUP_MODE,
                    quick = 1,
                    quick_choices = true,
                    options = {
                        { value = "off", label = _("Off") },
                        { value = "short", label = _("When it fits") },
                        { value = "always", label = _("Always") },
                    },
                    help_text = _("Show responses from the actions below in a small popup: just the response, with a small mark to save it as a note. Tap the popup to open the full window; tap outside to dismiss. 'Always' shows the popup for any response; one that is too long scrolls inside it (swipe up or down, or use the page-turn keys), in a box that stays beside the text you selected instead of covering it. 'When it fits' shows the popup only when the whole response fits inside it; longer responses open the full window directly. The selected text stays marked while the popup is open. Streaming is skipped for these requests. Never applies to full-page translation."),
                },
                {
                    id = "minimal_popup_style",
                    type = "dropdown",
                    text = _("Popup Style"),
                    path = "features.minimal_popup_style",
                    default = "box",
                    quick = 1,
                    quick_choices = true,
                    options = {
                        { value = "box", label = _("Floating box (near the selection)"), short = _("Floating box") },
                        { value = "panel", label = _("Footnote panel (bottom of the screen)"), short = _("Footnote panel") },
                    },
                    help_text = _("Where the popup appears. The floating box sits next to the selected text, as wide as KOReader's own dictionary window, or only as wide as a short answer. The footnote panel sits at the bottom of the screen from edge to edge, like KOReader's footnote popups. Either one is as tall as the response needs, up to about half the screen."),
                },
                {
                    -- The popup's own text size (B803). Unset = the chat
                    -- window's; the popup's own menus set any size from 12
                    -- to 32
                    id = "minimal_popup_font_size",
                    type = "dropdown",
                    text = _("Popup Font Size"),
                    path = "features.minimal_popup_font_size",
                    default = "window",
                    quick = 1,
                    options = {
                        { value = "window", label = _("As the chat window") },
                        { value = 14, label = "14" },
                        { value = 16, label = "16" },
                        { value = 18, label = "18" },
                        { value = 20, label = "20" },
                        { value = 22, label = "22" },
                        { value = 24, label = "24" },
                        { value = 26, label = "26" },
                        { value = 28, label = "28" },
                        { value = 30, label = "30" },
                        { value = 32, label = "32" },
                    },
                    help_text = _("The text size in the Minimal Popup alone. 'As the chat window' uses the chat window's Font Size. The popup's own menus (a long-press on its + or tick, the menu of a saved answer) set it too, in steps of one."),
                },
                {
                    -- A second door to the saved answers' switch (the row
                    -- kept_answer_popup of Saved Answers & Anki: the same
                    -- key): it is about this popup, and it holds whatever the
                    -- view above says, which is why it stands beside it. Not
                    -- in the window a long press on the popup's tile opens (no
                    -- `quick`): it is set once
                    id = "minimal_popup_kept_answers",
                    type = "toggle",
                    text = _("Show Saved Answers in the Minimal Popup"),
                    path = "features.kept_answer_popup",
                    default = true,
                    help_text = _("A tap on a highlighted passage whose note holds an answer KOAssistant saved shows the note in the minimal popup, beside the passage. It applies to every saved answer, also while the view above is Off: that one is about new answers. Off: KOReader's note window opens at once. The same switch as Saved Answers & Anki → Show Saved Answers in the Minimal Popup."),
                },
                {
                    -- A second door to Dictionary Settings' row (B832: the
                    -- same key). It holds whatever the view above says: that
                    -- one is about the answers of actions
                    id = "minimal_popup_dictionary",
                    type = "toggle",
                    text = _("Show KOReader's Dictionary in the Minimal Popup"),
                    path = "features.dictionary_in_popup",
                    default = false,
                    help_text = _("A long-press on a word shows the definitions of KOReader's own dictionaries in the Minimal Popup, beside the word, in place of KOReader's dictionary window. No AI is asked and nothing is sent. With several dictionaries, tap the arrows at the bottom of the popup (hold one for the first or the last), swipe left or right, or tap the dictionary's name for the list. Tap a link to another entry to look it up. Tap anywhere else in the popup to open KOReader's dictionary window for the same word; tap outside to close it. The + keeps the definition as the word's note. Wikipedia, a word with no definition and a word looked up inside KOReader's dictionary window open KOReader's window as before. While Bypass KOReader Dictionary is on, a long-press runs its action instead. Off by default. The same switch as Dictionary Settings → Show KOReader's Dictionary in the Minimal Popup."),
                },
                {
                    id = "minimal_popup_actions",
                    type = "submenu",
                    quick = 1,
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local n = 0
                        for _k in pairs(Constants.resolveMinimalPopupActions(f.minimal_popup_actions)) do n = n + 1 end
                        for _k in pairs(Constants.resolvePicturePopupActions(f.picture_popup_actions)) do n = n + 1 end
                        return T(_("Actions Using Minimal Popup: %1"), n)
                    end,
                    callback = "buildMinimalPopupActionsMenu",
                    help_text = _("Which highlight actions open in the minimal popup. Translate, Quick Define, Quick Explain and Simplify by default, and Read as Text for a part of the page picked with Select from Page."),
                },
            },
        },

        -- Highlight Settings
        {
            id = "highlight_settings",
            type = "submenu",
            text = _("Highlight Settings"),
            quick_text = _("Highlight"),
            emoji = "✏️",
            items = {
                -- Under two headings (B796): what goes along with a selection,
                -- and what selecting text does. What is kept of an answer and
                -- the file for Anki have their own section, Saved Answers & Anki.
                {
                    id = "highlight_sent_header",
                    type = "header",
                    text = _("What is sent"),
                },
                {
                    id = "highlight_context_mode",
                    type = "dropdown",
                    text = _("Surrounding Context"),
                    path = "features.highlight_context_mode",
                    -- Sentence as shipped since B876 (it was "none"): the one
                    -- constant the resolver reads too
                    default = Constants.DEFAULT_HIGHLIGHT_CONTEXT_MODE,
                    options = {
                        { value = "none", label = _("None (off)") },
                        { value = "sentence", label = _("Sentence") },
                        { value = "paragraph", label = _("Paragraph(s)") },
                        { value = "characters", label = _("Characters") },
                    },
                    help_text = _("The text around a selection in the book that goes along with a question or an action about it (Explain, ELI5, Quick Explain and the like), so the AI reads your words in their place.\n\nSentence (the default): the sentence the selection stands in and the one before it. Paragraph(s) and Characters send more, or a set amount. None: the selection alone.\n\nNever more than 2000 characters, and only where your privacy settings let the text around what you tap be sent. Dictionary lookups have their own Context Mode in Dictionary Settings, Translate has its own switch in Translate Settings, and an action with a scope selection of its own is not affected. A book can have its own choice in Book Settings. For words you select inside a window (a footnote, a looked-up entry, an answer), Menus & Buttons → Text Sent Along from a Window takes this setting's place."),
                },
                {
                    id = "highlight_context_direction",
                    type = "dropdown",
                    text = _("Context Direction"),
                    path = "features.highlight_context_direction",
                    default = "both",
                    options = {
                        { value = "both", label = _("Both sides") },
                        { value = "before", label = _("Before the selection only") },
                    },
                    help_text = _("Which side of the selection surrounding context is taken from. Also applies to dictionary context. While spoiler protection is on for a book, the after side is additionally limited by the next setting."),
                },
                {
                    id = "spoiler_context_limit",
                    type = "dropdown",
                    text = _("Context Under Spoiler Protection"),
                    path = "features.spoiler_context_limit",
                    default = "paragraph",
                    options = {
                        { value = "selection", label = _("Nothing after the selection") },
                        { value = "sentence", label = _("To the end of its sentence") },
                        { value = "paragraph", label = _("To the end of its paragraph") },
                        { value = "off", label = _("No limit") },
                    },
                    help_text = _("How far past the selection context may reach while spoiler protection is on. The context window can otherwise include up to 1000 characters after the selection, which may be text you have not read yet; the sentence or paragraph you are selecting from is on the page in front of you. Applies to highlight and dictionary context."),
                },
                {
                    id = "highlight_context_paragraphs",
                    type = "spinner",
                    text = _("Context Paragraphs"),
                    path = "features.highlight_context_paragraphs",
                    default = 1,
                    min = 1,
                    max = 5,
                    step = 1,
                    help_text = _("Number of paragraphs to include on each side of the highlight when Surrounding Context is 'Paragraph(s)'. 1 = the paragraph containing the highlight."),
                    enabled_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return f.highlight_context_mode == "paragraph"
                    end,
                },
                {
                    id = "highlight_context_chars",
                    type = "spinner",
                    text = _("Context Characters"),
                    path = "features.highlight_context_chars",
                    default = 100,
                    min = 20,
                    max = 1000,
                    step = 10,
                    help_text = _("Number of characters to include before/after the highlight when Surrounding Context is 'Characters'."),
                    enabled_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return f.highlight_context_mode == "characters"
                    end,
                    separator = true,
                },
                {
                    id = "highlight_selecting_header",
                    type = "header",
                    text = _("Selecting text"),
                },
                {
                    id = "highlight_bypass_enabled",
                    type = "toggle",
                    text = _("Enable Highlight Bypass"),
                    path = "features.highlight_bypass_enabled",
                    default = false,
                    help_text = _("Selecting text runs the Bypass Action at once, in place of KOReader's highlight menu, or of whatever KOReader's own Long-press on text is set to (Highlight, Translate and so on). Turn it off and KOReader does its own thing again. A very long press still opens the highlight menu. Can also be toggled with a gesture."),
                    on_change = function(new_value, plugin)
                        if new_value and plugin.warnIfLongPressBlocks then
                            plugin:warnIfLongPressBlocks("highlight")
                        end
                    end,
                },
                {
                    id = "highlight_bypass_action",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local action_id = f.highlight_bypass_action or "translate"
                        -- the reader's own actions by name too (B610)
                        local name = require("koassistant.prompts.action_service").bypassActionName(plugin, "highlight", action_id)
                        return T(_("Bypass Action: %1"), name or T(_("%1 (no longer exists)"), action_id))
                    end,
                    callback = "buildHighlightBypassActionMenu",
                    help_text = _("The action selected text runs while the highlight bypass is on."),
                },
                {
                    -- What counts as a word (B791). KOReader has no count: a
                    -- word held in place is looked up, anything dragged is a
                    -- selection. Read through ChatGPTViewer.countsAsWord.
                    id = "short_selection_words",
                    type = "dropdown",
                    text = _("Short Selections as a Word"),
                    path = "features.short_selection_words",
                    default = 1,
                    options = SHORT_SELECTION_OPTIONS,
                    on_change = shortSelectionsChanged,
                    help_text = _("A selection of up to this many words is looked up like a single long-pressed word: in KOReader's dictionary, or by the dictionary bypass's action when that is on. Longer selections open the highlight menu, or run the highlight bypass, as before. It also counts for text you select inside KOAssistant's windows. Off by default. In the book it applies whatever KOReader's own Long-press on text is set to; a very long press still opens the highlight menu."),
                },
                {
                    -- (B1099: what the small panel of its button in Quick Actions and
                    -- in the highlight menu shows is made from this screen)
                    id = "select_from_page_settings",
                    type = "submenu",
                    text = _("Select from Page"),
                    items = {
                        {
                            -- (B1039, koassistant/ui/page_hold.lua: a book can have its own,
                            -- BookSettings.resolvePageHold)
                            id = "page_hold",
                            type = "dropdown",
                            text = _("Select from Page on Long-Press"),
                            path = "features.page_hold",
                            default = "off",
                            options = require("koassistant.ui.page_hold").CHOICES,
                            on_change = function(new_value, plugin)
                                if new_value ~= "off" then plugin:warnIfLongPressBlocks("page") end
                            end,
                            help_text = _("For PDF and DjVu books, such as scans: a long-press picks from the picture of the page, as Select from Page does, and its menu opens. It takes the word under your finger, or everything you drag over; where there is no word, the drawing or the table there, or a frame you drag.\n\nOn pages without text: only where KOReader finds none. On every page: also where it finds some, for a book whose text comes out wrong. Off by default. A book can have its own choice in Book Settings.\n\nThe bypasses work there too, and a very long press opens the menu. KOReader's own menu is one of its rows. Comics keep KOReader's Panel zoom, unless the book itself has this turned on."),
                        },
                        {
                            -- (B1100; Pictures.keptModel, Pictures.modelFor)
                            id = "picture_model",
                            type = "submenu",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Model: %1"), require("koassistant.ui.model_switch").pictureLabel(f))
                            end,
                            callback = "pictureModelItems",
                            path = "features.picture_model",
                            default = false,
                            options = PICTURE_MODEL_OPTIONS,
                            quick = 1,
                            help_text = _("The model for what you pick from a page with Select from Page: the actions you run on it, the chats you start about it, and the reading of a word for the dictionary.\n\nChat model (the default): the model you chat with. Another model…: any model that reads pictures, of a provider you have set up, from your favorites, your recent picks or the full list. A small, cheap one is often enough here. It does the whole job, from reading the picture to writing the answer, and the picture goes to its provider.\n\nAn action that has a model of its own keeps it, and so does a run or a chat you pick one for. A picture you attach to a chat goes to that chat's model."),
                        },
                    },
                },
                -- (Highlight-menu visibility toggles + actions manager live in
                -- Menus & Buttons; behavior settings stay here)
            },
        },

        -- Saved Answers & Anki (B796): what is kept as a highlight's note, how
        -- a kept answer is shown again, and the file for Anki. These rows stood
        -- in Highlight Settings; their ids, keys and values are as they were.
        {
            id = "saved_answers_settings",
            type = "submenu",
            text = _("Saved Answers & Anki"),
            emoji = "\u{1F516}",
            items = {
                {
                    id = "auto_note_actions",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local n = 0
                        for _k in pairs(Constants.resolveAutoNoteActions(f.auto_note_actions)) do n = n + 1 end
                        if n == 0 then return _("Auto-save Answers as Notes: Off") end
                        return T(_("Auto-save Answers as Notes: %1"), n)
                    end,
                    callback = "buildAutoNoteActionsMenu",
                    help_text = _("Answers of the ticked actions are saved automatically as a note on the text you selected, the way Save to Note saves them, with no tap. None by default. In the Minimal Popup such an answer arrives with a tick; tap the tick to take that one back out."),
                },
                {
                    -- A tap on a passage whose note the plugin wrote
                    -- (main.lua syncKeptNotePopup, HighlightNote.popupParts)
                    id = "kept_answer_popup",
                    type = "toggle",
                    text = _("Show Saved Answers in the Minimal Popup"),
                    path = "features.kept_answer_popup",
                    default = true,
                    help_text = _("A tap on a highlighted passage whose note holds an answer KOAssistant saved shows the note in the minimal popup, beside the passage, with its formatting. It applies to every saved answer, whatever action it came from and whether or not the popup is on for new answers. Tap the popup for the note's menu: Edit note, Delete note, Highlight menu, KOReader's own note window, and where the answer came from. Off: KOReader's note window opens at once."),
                    separator = true,
                },
                {
                    id = "anki_file_header",
                    type = "header",
                    text = _("File for Anki"),
                },
                {
                    -- Which saved answers go into a book's file for Anki
                    -- (koassistant/chat/anki_export.lua; the row that writes
                    -- the file is in the Book Hub's menu)
                    id = "anki_export_actions",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local n = 0
                        for _k in pairs(Constants.resolveAnkiExportActions(f.anki_export_actions)) do n = n + 1 end
                        return T(_("Answers Exported for Anki: %1"), n)
                    end,
                    callback = "buildAnkiExportActionsMenu",
                    help_text = _("A book's saved answers can be written as a file that Anki imports: open the book's Book Hub, tap the menu icon, then Export saved answers for Anki. Each highlight whose note holds a saved answer of a ticked action becomes one row: the passage, and the note as it reads. Translate, Quick Define and Dictionary by default. The whole file is written at every export, and Anki adds what is new."),
                },
                {
                    -- The file's columns as one list (B789): ticked, ordered
                    -- and named by the reader (AnkiExport.columns)
                    id = "anki_columns",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Anki Columns: %1"),
                            require("koassistant.chat.anki_export").columnsSummary(f))
                    end,
                    callback = "showAnkiColumns",
                    keep_menu_open = true,
                    help_text = _("The columns of the file for Anki: tick the ones you want in it, move them into your order, and give each the name of your note type's field. Anki fills a field from the column of the same name, so Front and Back fill Anki's own note types with no mapping. Model, Saved and Headword (what answered, the day, and the word a dictionary lists a kept definition under) are left out until you tick them. One setup for all books."),
                },
                {
                    -- One file for every book (B788); the per-book file stays in
                    -- each Book Hub's menu
                    id = "anki_export_all",
                    type = "action",
                    text = _("Export All Books' Saved Answers for Anki"),
                    callback = "exportAllForAnki",
                    keep_menu_open = true,
                    help_text = _("Writes one file with the saved answers of every book in KOReader's history, for Anki's File > Import. Each row names its book and carries it as a tag, so you can filter or move the cards by book inside Anki. The rows and their ids are the same as in a book's own file (the Book Hub's menu), so importing both adds nothing twice."),
                },
            },
        },

        -- Actions & Prompts submenu
        {
            id = "actions_and_prompts",
            type = "submenu",
            text = _("Actions & Prompts"),
            emoji = "🔧",
            items = {
                {
                    id = "manage_actions",
                    type = "action",
                    text = _("Manage Actions"),
                    callback = "showPromptsManager",
                    keep_menu_open = true,
                },
                {
                    id = "manage_behaviors",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local selected = f.selected_behavior or "standard"
                        -- Get display name for selected behavior
                        local SystemPrompts = require("koassistant.prompts.system_prompts")
                        local behavior = SystemPrompts.getBehaviorById(selected, f.custom_behaviors)
                        local name = behavior and behavior.display_name or selected
                        return T(_("Manage Behaviors (%1)"), name)
                    end,
                    callback = "showBehaviorManager",
                    keep_menu_open = true,
                    info_text = _("Select or create AI behavior styles that define how the AI communicates."),
                },
                {
                    id = "manage_domains",
                    type = "action",
                    text = _("Manage Domains..."),
                    callback = "showDomainManager",
                    keep_menu_open = true,
                    info_text = _("Manage knowledge domains. The selected domain applies globally or per book."),
                },
                {
                    id = "default_domain",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local name = _("None")
                        if f.selected_domain then
                            local DomainLoader = require("koassistant.prompts.domain_loader")
                            local d = DomainLoader.getDomainById(f.selected_domain, f.custom_domains or {})
                            name = d and (d.display_name or d.name) or f.selected_domain
                        end
                        return T(_("Default Domain (%1)"), name)
                    end,
                    callback = "showDomainSettingsEntry",
                    keep_menu_open = true,
                    info_text = _("The default domain for AI requests. A book can have its own in Book Settings, a group in Group Settings, a folder in Folder Settings."),
                },
                {
                    -- What a text is (B973): the word the AI is told, the shape of a
                    -- new X-Ray, research, spoiler protection (books/work_type.lua)
                    id = "default_type",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Default Type (%1)"), require("koassistant.books.work_type").label(
                            require("koassistant.books.book_settings").pickedType(nil, f).value))
                    end,
                    callback = "showDefaultTypePicker",
                    keep_menu_open = true,
                    info_text = _("What your texts are: books, papers, articles, manuals, or a word of your own. The AI is told that word, and it decides what a new X-Ray holds and whether there is anything to spoil. Automatic goes by what the file itself says (a DOI, an ISBN, where it was saved from). A book can have its own in Book Settings, a group in Group Settings, a folder in Folder Settings."),
                },
            },
        },

        -- Notebook Settings submenu
        {
            id = "notebooks",
            type = "submenu",
            text = _("Notebook Settings"),
            quick_text = _("Notebook"),
            emoji = "📓",
            items = {
                {
                    -- Not "browse_notebooks" — that id belongs to the main-menu
                    -- row and getItemById requires uniqueness across the schema
                    id = "browse_notebooks_settings",
                    type = "action",
                    text = _("Browse Notebooks..."),
                    callback = "showNotebookBrowser",
                    keep_menu_open = true,
                    separator = true,
                },
                {
                    id = "notebook_content_format",
                    type = "dropdown",
                    text = _("Content Format"),
                    path = "features.notebook_content_format",
                    default = "full_qa",
                    options = {
                        { value = "response", label = _("Response only") },
                        { value = "qa", label = _("Q&A") },
                        { value = "full_qa", label = _("Full Q&A (recommended)") },
                    },
                    help_text = _("What to include when saving to notebook.\nQ&A includes the highlighted text + your question + the response. Full Q&A adds anything you attached with the paperclip (notes, artifacts, chats, files)."),
                },
                {
                    id = "notebook_viewer",
                    type = "dropdown",
                    text = _("Viewer Mode"),
                    path = "features.notebook_viewer",
                    default = "chatviewer",
                    options = {
                        { value = "chatviewer", label = _("Chat Viewer") },
                        { value = "reader", label = _("KOReader") },
                    },
                    help_text = _("Chat Viewer shows notebook with editing and export buttons. KOReader opens as a full document with navigation."),
                    separator = true,
                },
                -- Save Location
                {
                    id = "notebook_save_location_dropdown",
                    type = "dropdown",
                    text = _("Save Location"),
                    path = "features.notebook_save_location",
                    default = "sidecar",
                    options = {
                        { value = "sidecar", label = _("Alongside book") },
                        { value = "central", label = _("KOAssistant notebooks folder") },
                        { value = "custom", label = _("Custom folder") },
                    },
                    help_text = function(plugin)
                        local DataStorage = require("datastorage")
                        local central = DataStorage:getDataDir() .. "/koassistant_notebooks"
                        local f = plugin.settings:readSetting("features") or {}
                        local custom = f.notebook_custom_path
                        if custom and custom ~= "" then
                            return T(_("Where to save notebook files.\n\nAlongside book: in the book's sidecar directory (current default).\n\nKOAssistant notebooks folder:\n%1\n\nCustom folder:\n%2"), central, custom)
                        end
                        return T(_("Where to save notebook files.\n\nAlongside book: in the book's sidecar directory (current default).\n\nKOAssistant notebooks folder:\n%1\n\nCustom folder: choose your own location (e.g. an Obsidian vault)."), central)
                    end,
                    on_change = function(new_value, plugin, old_value)
                        -- Re-selecting custom when already on custom: just reopen picker (no migration)
                        if new_value == "custom" and old_value == "custom" then
                            plugin:showNotebookPathPicker()  -- no revert_to = picker only
                            return
                        end
                        if new_value == old_value then return end
                        -- Revert immediately — setting only commits after migration
                        local features = plugin.settings:readSetting("features") or {}
                        features.notebook_save_location = old_value or "sidecar"
                        plugin.settings:saveSetting("features", features)
                        plugin:updateConfigFromSettings()

                        if new_value == "custom" then
                            -- Pick folder first, then migration is offered on confirm
                            plugin:showNotebookPathPicker(old_value or "sidecar")
                        else
                            -- Direct switch — offer migration
                            plugin:offerNotebookMigration(old_value or "sidecar", new_value)
                        end
                    end,
                },
                -- (Notebook entry-point toggles — highlight menu / file browser —
                -- live in Menus & Buttons)
            },
        },

        -- (Library Settings moved to Reading & Library section above)

        -- Privacy & Data submenu
        {
            id = "privacy_data",
            type = "submenu",
            text = _("Privacy & Data"),
            emoji = "🔒",
            items = {
                -- Trusted Providers
                {
                    id = "trusted_providers",
                    type = "action",
                    text_func = function(plugin)
                        return plugin:trustedProvidersLabel()
                    end,
                    help_text = _("Providers you trust (a local Ollama, say) follow their own column of values, \"What trusted providers may use\", Allow for everything unless you change it, so nothing is asked for requests that go to them. A book's own Never still wins.\n\nA standing Allow is also what background features (Automatic X-Ray, checkpoint builds) need: with a trusted provider they build without a question."),
                    callback = "showTrustedProvidersDialog",
                    keep_menu_open = true,
                },
                -- The trusted column (ruling 19 of 2026-10-14, shape B)
                {
                    id = "trusted_column",
                    type = "submenu",
                    text = _("What trusted providers may use"),
                    quick_text = _("Trusted Providers"),
                    help_text = _("The value of each kind of data for requests that go to a trusted provider. Allow by default: nothing is asked. Ask or Never here applies to trusted providers only; every other provider follows the rows below."),
                    items = {
                        { id = "trusted_book_text", type = "dropdown", text = _("Book text"), path = "features.trusted_book_text",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                        { id = "trusted_highlights", type = "dropdown", text = _("Highlights"), path = "features.trusted_highlights",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                        { id = "trusted_annotations", type = "dropdown", text = _("Annotation notes"), path = "features.trusted_annotations",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                        { id = "trusted_notebook", type = "dropdown", text = _("Notebook"), path = "features.trusted_notebook",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                        { id = "trusted_position", type = "toggle", text = _("Reading position"), path = "features.trusted_position",
                          default = true, help_text = _("Your reading progress, the current chapter and the time since you last read. Sent or not; never asked.") },
                        { id = "trusted_habits", type = "dropdown", text = _("Reading habits"), path = "features.trusted_habits",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                        { id = "trusted_book_list", type = "dropdown", text = _("Library Scan"), path = "features.trusted_book_list",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                        { id = "trusted_nearby_text", type = "dropdown", text = _("Text around what you tap"), path = "features.trusted_nearby_text",
                          default = "allow", options = TRUSTED_VALUE_OPTIONS, help_text = TRUSTED_VALUE_HELP },
                    },
                    separator = true,
                },
                -- The presets (ruling 10 of 2026-10-14; one row since B499): the
                -- row names the preset the values match, or Custom
                {
                    id = "privacy_preset",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Preset: %1"), require("koassistant.ui.data_access").presetLabel(
                            require("koassistant.request.privacy_gates").presetOf(f)))
                    end,
                    help_text = _("One tap sets every kind of data below for all books. Default (Ask) puts every value back to the one it ships with: Ask, with reading position and the text around what you tap sent, and Allow for trusted providers. Allow everything sends every kind without a question, book text included (it raises token costs). Block everything sets every kind to Never: only your question, the selected text and the book info go (and the behavior, domain and Background texts, which no preset touches); reading position goes off too, so spoiler protection no longer knows where you are. Allow everything and Block everything leave the trusted providers' own values alone, and every preset keeps the books' own values and Book info. The row names the preset your values match, or Custom."),
                    callback = "showPrivacyPresetPicker",
                    keep_menu_open = true,
                    separator = true,
                },
                -- The per-book values, made explicit (device note 2026-08-13)
                {
                    id = "privacy_per_book_tip",
                    type = "action",
                    text = _("Tip: Per-book values"),
                    help_text = _("Every kind of data here can have its own value for one book (Book Settings → Privacy & Data, or \"Allow for this book\" in the question). A book's Never always wins, even over trusted providers; its Allow sends without asking."),
                    callback = "showPrivacyOverridesTip",
                    keep_menu_open = true,
                },
                -- The kinds of data, one value each: Ask (the default), Allow, Never
                {
                    id = "enable_annotations_sharing",
                    type = "dropdown",
                    text = _("Annotation notes"),
                    path = "features.enable_annotations_sharing",
                    default = false,
                    options = PRIVACY_VALUE_OPTIONS,
                    help_text = _("Your personal notes attached to highlights. Allowing notes allows highlights too. Used by Analyze Notes, Connect with Notes, and actions with {annotations} placeholders."),
                    on_change = function(new_value, plugin)
                        if new_value == true then
                            -- Allowing notes allows highlights (the pairing)
                            local f = plugin.settings:readSetting("features") or {}
                            f.enable_highlights_sharing = true
                            plugin.settings:saveSetting("features", f)
                            plugin.settings:flush()
                            plugin:updateConfigFromSettings()
                        end
                    end,
                    refresh_menu = true,
                },
                {
                    id = "enable_highlights_sharing",
                    type = "dropdown",
                    text = _("Highlights"),
                    path = "features.enable_highlights_sharing",
                    default = false,
                    options = PRIVACY_VALUE_OPTIONS,
                    help_text = _("Your highlighted passages, without the notes. Never here is Never for notes too. Used by Recap, Analyze Notes, and actions with {highlights} placeholders. X-Ray does not send them: it only matches them locally, to offer them on an entity page."),
                    enabled_func = function(plugin)
                        -- Grayed out when notes are allowed (allowing notes allows highlights)
                        local f = plugin.settings:readSetting("features") or {}
                        return f.enable_annotations_sharing ~= true  -- raw-gate: the row's gray state, not a gate
                    end,
                },
                {
                    id = "enable_notebook_sharing",
                    type = "dropdown",
                    text = _("Notebook"),
                    path = "features.enable_notebook_sharing",
                    default = false,
                    options = PRIVACY_VALUE_OPTIONS,
                    help_text = _("Your notebook for the book. Used by Connect with Notes, \"Chat about this notebook\", the Attach chip and actions with the {notebook} placeholder."),
                },
                {
                    id = "enable_basic_stats",
                    type = "toggle",
                    text = _("Reading position"),
                    path = "features.enable_basic_stats",
                    default = true,
                    help_text = _("Your reading progress (percentage), the current chapter, chapters read and the time since you last read. A permission, on or off, never asked; on by default, since spoiler protection relies on it. It is sent only where something uses it: an action that asks for it (X-Ray, Recap, Reading Guide and others), the spoiler line of a book chat while spoiler protection is on, and every request when Book info is set to \"Title, author & position\"."),
                },
                {
                    id = "enable_library_scanning",
                    type = "dropdown",
                    text = _("Library Scan"),
                    path = "features.enable_library_scanning",
                    default = false,
                    options = PRIVACY_VALUE_OPTIONS,
                    help_text = _("The titles, authors and reading status of the books in your scan folders, for the library actions. A library action lets you pick its folders for that run: your default scan folders (Reading & Library) start ticked, and you can add others. The question offers \"Always allow\", which sets Allow here."),
                },
                {
                    id = "enable_advanced_stats",
                    type = "dropdown",
                    text = _("Reading habits"),
                    path = "features.enable_advanced_stats",
                    default = false,
                    options = PRIVACY_VALUE_OPTIONS,
                    help_text = _("Groups made from your reading statistics (books read extensively, stalled reads, briefly started), computed on the device; only the lists leave it. Used by the library actions."),
                },
                {
                    id = "nearby_text_sharing",
                    type = "dropdown",
                    text = _("Text around what you tap"),
                    path = "features.nearby_text_sharing",
                    default = "allow",
                    options = TRUSTED_VALUE_OPTIONS,
                    help_text = _("The bounded text around a selection (the context of a highlight or a dictionary lookup), your current page (page translate, the Scope chip's \"Current page\"), a picture of the page or a part of it (Select from Page) and the text around an image prompt: a few sentences or one page, never more. Allow by default; independent of book text, so a book can keep its text to itself while these still work."),
                },
                -- What the AI is told about the book (B500: from Chat & Export
                -- Settings). Never asked; the presets leave it alone.
                {
                    id = "book_info_in_chat",
                    type = "dropdown",
                    text = _("Book info"),
                    path = "features.book_info_in_chat",
                    default = "basic",
                    options = {
                        { value = "none", label = _("None") },
                        { value = "title", label = _("Title only") },
                        { value = "basic", label = _("Title & author") },
                        { value = "full", label = _("Title, author & position") },
                    },
                    help_text = _("What the AI is told about the book with every request: the title, the author, and with \"Title, author & position\" your reading progress, chapter and page (when Reading position is on). Never asked, and the presets leave it alone. None sends nothing that names the book: no line with its title, and an action's own prompt says \"this text\" where it would name the title; actions that answer from what the AI knows about the book (About, Find Similar, Reviews…) cannot run then, and say so. Image prompts follow it too. Override per book in Book Settings → Privacy & Data; one chat can switch it with the gear menu's Send book info, one run with the hold menu's Without book info."),
                    separator = true,
                },
                -- Text Extraction settings (moved from Advanced)
                {
                    id = "text_extraction",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local state = require("koassistant.request.privacy_gates").summary({ features = f }).book_text.state
                        return T(_("Text Extraction (book text: %1)"),
                            require("koassistant.books.book_settings").privacyStateLabel(state))
                    end,
                    items = {
                        {
                            id = "enable_book_text_extraction",
                            type = "dropdown",
                            text = _("Book text"),
                            path = "features.enable_book_text_extraction",
                            default = false,
                            options = PRIVACY_VALUE_OPTIONS,
                            help_text = _("The book's own text, up to your position or the whole of it: X-Ray, Recap, Summarize, Text Search and actions with text placeholders. Ask (the default): the first action that wants it asks, and \"Allow for this book\" keeps your answer. Allow: sent without a question, and background features (Automatic X-Ray, checkpoint builds) run on it. Never: those actions are refused.\n\nText raises token costs. Tip: Use Hidden Flows to exclude front matter, appendices, etc. You can also focus actions on a specific section or section range to extract only a chapter or part; for X-Ray, checkpoints cover the book in bounded incremental steps."),
                            on_change = function(new_value, plugin)
                                if new_value == true then
                                    local InfoMessage = require("ui/widget/infomessage")
                                    local UIManager = require("ui/uimanager")
                                    UIManager:show(InfoMessage:new{
                                        text = _("Book text goes to the AI without a question now, for every book without its own value. This uses tokens (increases API costs) and processing time; background features you opt into separately (such as Automatic X-Ray) will also read text without asking.\n\nTip: Use Hidden Flows to exclude front matter, appendices, etc. You can also focus actions on a specific section or section range to extract only a chapter or part; for X-Ray, checkpoints cover the book in bounded incremental steps."),
                                    })
                                end
                            end,
                        },
                        {
                            id = "max_book_text_chars",
                            type = "spinner",
                            text = _("Max Text Characters"),
                            path = "features.max_book_text_chars",
                            default = Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS,
                            min = 100000,
                            max = 10000000,
                            step = 100000,
                            precision = "%d",
                            help_text = _("Maximum characters to extract (100,000-10,000,000). Higher = more context but more tokens. Default: 4,000,000 (~1M tokens). The API will reject requests that exceed the model's context window.\n\nTip: Use Hidden Flows to exclude irrelevant content, or focus on a specific section instead of the full document."),
                            enabled_func = function(plugin)
                                -- usable unless book text is Never (the question comes at the run)
                                return require("koassistant.request.privacy_gates").summary({ features = plugin.settings:readSetting("features") or {} }).book_text.state ~= "never"
                            end,
                        },
                        {
                            id = "max_pdf_pages",
                            type = "spinner",
                            text = _("Max Pages (PDF, DJVU, CBZ…)"),
                            path = "features.max_pdf_pages",
                            default = Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES,
                            min = 100,
                            max = 5000,
                            step = 100,
                            precision = "%d",
                            help_text = _("Maximum pages to extract from page-based formats like PDF, DJVU, and CBZ (100-5,000). Higher = more context but slower. Default: 2,000.\n\nTip: Use Hidden Flows to exclude irrelevant pages, or focus on a specific section instead of the full document."),
                            enabled_func = function(plugin)
                                -- usable unless book text is Never (the question comes at the run)
                                return require("koassistant.request.privacy_gates").summary({ features = plugin.settings:readSetting("features") or {} }).book_text.state ~= "never"
                            end,
                        },
                        {
                            id = "suppress_truncation_warning",
                            type = "toggle",
                            text = _("Don't warn about truncated extractions"),
                            path = "features.suppress_truncation_warning",
                            default = false,
                            help_text = _("When unchecked, a blocking warning is shown before sending requests when Max Text Characters or Max Pages leaves out a part of the text. It says which part would be sent and which limit it is.\n\nBackground runs (Automatic X-Ray, checkpoint builds) never show this warning: a truncated background extraction aborts the run instead of sending dishonest coverage.\n\nCheck this if you don't need the reminder."),
                            enabled_func = function(plugin)
                                -- usable unless book text is Never (the question comes at the run)
                                return require("koassistant.request.privacy_gates").summary({ features = plugin.settings:readSetting("features") or {} }).book_text.state ~= "never"
                            end,
                        },
                        {
                            id = "suppress_large_extraction_warning",
                            type = "toggle",
                            text = _("Don't warn about large extractions"),
                            path = "features.suppress_large_extraction_warning",
                            default = false,
                            help_text = _("When unchecked, a warning is shown before a request with a lot of text is sent: over 500K characters (~125K tokens), or less when the model in use takes less. A model refuses a request larger than it can take, and a large one costs more.\n\nBehind the page nothing stops to show it: an X-Ray built in checkpoints pauses before a step this large until you resume it (the checkpoint spacing says how much one step reads). Only the first request of a build you start yourself can show the warning.\n\nCheck this if you know your model's limits and don't need the reminder: a build then does not pause for its size either."),
                            enabled_func = function(plugin)
                                -- usable unless book text is Never (the question comes at the run)
                                return require("koassistant.request.privacy_gates").summary({ features = plugin.settings:readSetting("features") or {} }).book_text.state ~= "never"
                            end,
                        },
                    },
                },
            },
        },

        -- Menus & Buttons submenu (entry-points audit 2026-07-16, Option A): every
        -- surface where KOAssistant appears gets one block — its visibility toggles
        -- plus a link to its action manager. Settings PATHS are unchanged (placement
        -- only); behavior-shaped settings stay in their feature sections.
        {
            id = "menus_and_buttons",
            type = "submenu",
            text = _("Menus & Buttons"),
            emoji = "🔌",
            items = {
                {
                    id = "integration_info",
                    type = "header",
                    text = _("Control where KOAssistant appears in KOReader"),
                },
                -- Highlight menu
                {
                    id = "highlight_menu_header",
                    type = "header",
                    text = _("Highlight menu"),
                },
                -- (No button of this menu has a switch of its own: each is an entry of
                -- Highlight Menu Actions below. Generate Image's switch went on
                -- 2026-08-13, Chat/Action's and Add to Notebook's with v0.27
                -- (B1037); main.lua's initSettings moved what a reader had set.)
                {
                    id = "show_quick_actions_in_highlight",
                    type = "toggle",
                    text = _("Show quick actions"),
                    path = "features.show_quick_actions_in_highlight",
                    default = true,
                    help_text = _("Show your actions (Explain, Translate and the others) in the highlight menu. With this off, only Chat/Action and Add to Notebook are left in it, as far as they are ticked in Highlight Menu Actions. Takes effect the next time the menu opens."),
                },
                {
                    id = "show_koa_suffix_in_highlight",
                    type = "dropdown",
                    text = _("(KOA) Mark"),
                    path = "features.show_koa_suffix_in_highlight",
                    default = Constants.KOA_MARK_DEFAULT,
                    options = KOA_MARK_OPTIONS,
                    help_text = _("Which of KOAssistant's buttons in the highlight menu end with '(KOA)', to tell them apart from KOReader's own.\n\nEvery KOAssistant button: all of them.\n\nOnly names KOReader has too (the default): only a button whose name one of KOReader's own buttons has as well, such as Translate and Dictionary.\n\nNever: no mark.\n\nTakes effect the next time the menu opens."),
                },
                {
                    id = "highlight_menu_actions",
                    type = "action",
                    text = _("Highlight Menu Actions"),
                    callback = "showHighlightMenuManager",
                    keep_menu_open = true,
                    help_text = _("Choose which of KOAssistant's buttons appear in the highlight menu, and in which order: your actions, Chat/Action, Add to Notebook, the model button (Switch model), Quick Answer and Select from Page. Changes take effect the next time the menu opens (up to 32 shown)."),
                    separator = true,
                },
                -- Dictionary popup
                {
                    id = "dictionary_popup_header",
                    type = "header",
                    text = _("Dictionary popup"),
                },
                {
                    id = "enable_dictionary_hook",
                    type = "toggle",
                    text = _("Show AI buttons"),
                    path = "features.enable_dictionary_hook",
                    default = true,
                    help_text = _("Add AI buttons to KOReader's dictionary popup."),
                },
                {
                    id = "show_koa_suffix_in_dictionary",
                    type = "dropdown",
                    text = _("(KOA) Mark"),
                    path = "features.show_koa_suffix_in_dictionary",
                    default = Constants.KOA_MARK_DEFAULT,
                    options = KOA_MARK_OPTIONS,
                    depends_on = { id = "enable_dictionary_hook", value = true },
                    help_text = _("Which of KOAssistant's buttons in KOReader's dictionary and Wikipedia windows end with '(KOA)', to tell them apart from KOReader's own.\n\nEvery KOAssistant button: all of them.\n\nOnly names KOReader has too (the default): a button whose name one of KOReader's own buttons has as well, such as Dictionary, and the Chat button, which stands among KOReader's own buttons.\n\nNever: no mark.\n\nTakes effect on the next lookup."),
                },
                {
                    id = "show_note_in_dictionary",
                    type = "toggle",
                    text = _("Show +Note"),
                    path = "features.show_note_in_dictionary",
                    default = true,
                    depends_on = { id = "enable_dictionary_hook", value = true },
                    help_text = _("Add a +Note button to KOReader's dictionary popup, for a word you looked up in a book: it saves the definition on screen as a note on that word, the way Save to Note saves an AI answer. The word keeps one highlight, the note shows again when you tap the word, and it can be exported for Anki. No AI is used."),
                },
                {
                    id = "dictionary_popup_actions",
                    type = "action",
                    text = _("Dictionary Popup Actions"),
                    callback = "showDictionaryPopupManager",
                    keep_menu_open = true,
                    help_text = _("Configure which actions appear in the dictionary popup"),
                    separator = true,
                },
                -- Input dialogs (A9 round 2 2026-08-17: the utility buttons
                -- were the only input-dialog rows without a settings surface —
                -- action rows have the managers, chips have Toolbar Buttons)
                {
                    id = "input_dialog_header",
                    type = "header",
                    text = _("Input dialogs"),
                },
                {
                    id = "show_artifacts_in_input",
                    type = "toggle",
                    text = _("Show View Artifacts button"),
                    path = "features.show_artifacts_in_input",
                    default = true,
                    help_text = _("Show the 'View Artifacts' button in book and highlight input dialogs. It only appears for books that have artifacts. Takes effect the next time the dialog opens."),
                },
                {
                    id = "show_group_in_input",
                    type = "toggle",
                    text = _("Show Group button"),
                    path = "features.show_group_in_input",
                    default = true,
                    help_text = _("Show the 'Group' button in input dialogs for books that belong to a group. Takes effect the next time the dialog opens."),
                },
                {
                    id = "input_dialog_actions",
                    type = "action",
                    text = _("Input Dialog Actions"),
                    callback = "showInputActionsChooser",
                    keep_menu_open = true,
                    help_text = _("Choose which actions appear in each input dialog (open book, closed book, highlight, X-Ray chat, library, general)."),
                },
                -- The row under the box where the reader types (B744): the
                -- session chips and Send (Constants.resolveSessionChips)
                {
                    id = "toolbar_buttons",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Toolbar Buttons: %1"),
                            #Constants.resolveSessionChips(f.session_chips, f._dismissed_session_chips))
                    end,
                    callback = "showToolbarButtons",
                    keep_menu_open = true,
                    help_text = _("The row of buttons right under the box where you type a message: Domain, Web search, Text search, Quick controls, Scope & context, Attach, Spoiler protection and Send. Tick the ones you want and move them into your order. Send can move, to the left for one, but always stays. One setup for every input window; a window leaves out the ones it has no use for. The Reply box of a chat has its own four (Web, Text, Quick, Attach) in the same order, hidden here or not, and Send on the same side. Also in the gear menu of the input window and of the Reply box (Toolbar Buttons…)."),
                    separator = true,
                },
                -- File browser
                {
                    id = "file_browser_header",
                    type = "header",
                    text = _("File browser"),
                },
                {
                    id = "show_in_file_browser",
                    type = "toggle",
                    text = _("Show KOAssistant actions"),
                    path = "features.show_in_file_browser",
                    default = true,
                    help_text = _("Add KOAssistant buttons to file browser context menus."),
                    on_change = function(new_value, plugin)
                        -- Live since the A9 sitting 2026-08-17 (maintainer: "are you
                        -- sure it can't be re-registered?"): the registered rows are
                        -- closures rebuilt per dialog open, so only this
                        -- register/unregister pair needed wiring — the old row said
                        -- "requires restart" while removeFileDialogButtons sat
                        -- uncalled. The setting is written before on_change runs, so
                        -- addFileDialogButtons' fresh feature read passes its gate.
                        if not plugin then return end
                        if new_value == false then
                            if plugin.removeFileDialogButtons then
                                plugin:removeFileDialogButtons()
                            end
                        elseif plugin.addFileDialogButtons then
                            plugin:addFileDialogButtons()
                        end
                    end,
                },
                -- Utility-button toggles in POPUP ORDER (File Browser Items
                -- round 2026-08-13); the File Browser Items manager mirrors
                -- these rows — same features.* keys, both surfaces in sync
                {
                    id = "show_chat_action_in_file_browser",
                    type = "toggle",
                    text = _("Show Chat/Action button"),
                    path = "features.show_chat_action_in_file_browser",
                    default = true,
                    help_text = _("Show 'Chat/Action' button when long-pressing books in the file browser."),
                },
                {
                    id = "show_notebook_in_file_browser",
                    type = "toggle",
                    text = _("Show Notebook button"),
                    path = "features.show_notebook_in_file_browser",
                    default = true,
                    help_text = _("Show 'Notebook' button when long-pressing books in the file browser."),
                },
                {
                    id = "notebook_button_require_existing",
                    type = "toggle",
                    text = _("Only for books with notebooks"),
                    path = "features.notebook_button_require_existing",
                    default = true,
                    depends_on = { id = "show_notebook_in_file_browser", value = true },
                    help_text = _("Only show button if notebook already exists. Disable to allow creating new notebooks from file browser."),
                },
                {
                    id = "show_chat_history_in_file_browser",
                    type = "toggle",
                    text = _("Show Chat History button"),
                    path = "features.show_chat_history_in_file_browser",
                    default = true,
                    help_text = _("Show 'Chat History' button when long-pressing books in the file browser. Only appears for books with saved chats."),
                },
                {
                    id = "show_artifacts_in_file_browser",
                    type = "toggle",
                    text = _("Show View Artifacts button"),
                    path = "features.show_artifacts_in_file_browser",
                    default = true,
                    help_text = _("Show 'View Artifacts' button when long-pressing books in the file browser. Only appears for books with artifacts."),
                },
                {
                    -- A4 follow-up (2026-08-11): the Book Hub utility button gets
                    -- the Notebook button's visibility-toggle shape
                    id = "show_book_hub_in_file_browser",
                    type = "toggle",
                    text = _("Show Book Hub button"),
                    path = "features.show_book_hub_in_file_browser",
                    default = true,
                    help_text = _("Show 'Book Hub' button when long-pressing books in the file browser."),
                },
                {
                    id = "show_book_settings_in_file_browser",
                    type = "toggle",
                    text = _("Show Book Settings button"),
                    path = "features.show_book_settings_in_file_browser",
                    default = true,
                    help_text = _("Show 'Book Settings' button when long-pressing books in the file browser."),
                },
                {
                    id = "show_folder_buttons_in_file_browser",
                    type = "toggle",
                    text = _("Show buttons for folders"),
                    path = "features.show_folder_buttons_in_file_browser",
                    default = true,
                    help_text = _("Long-pressing a folder in the file browser offers the settings for every book in it (Folder Settings), and a new group made from the books in it, or the Group Hub of the group that keeps in sync with it."),
                },
                {
                    id = "show_koa_suffix_in_file_browser",
                    type = "dropdown",
                    text = _("(KOA) Mark"),
                    path = "features.show_koa_suffix_in_file_browser",
                    default = Constants.KOA_MARK_DEFAULT,
                    options = KOA_MARK_OPTIONS,
                    help_text = _("Which of KOAssistant's buttons in the file browser's long-press menu end with '(KOA)', to tell them apart from KOReader's own.\n\nEvery KOAssistant button: all of them.\n\nOnly names KOReader has too (the default): a button whose name one of KOReader's own buttons has as well, and those whose name alone could be one of KOReader's: About, Book Hub, Book Settings and a folder's two buttons.\n\nNever: no mark."),
                },
                {
                    id = "file_browser_actions",
                    type = "action",
                    text = _("File Browser Items"),
                    callback = "showFileBrowserActionsManager",
                    keep_menu_open = true,
                    help_text = _("Choose which buttons and actions appear in the file browser long-press menu."),
                    separator = true,
                },
                -- Panels
                {
                    id = "panels_header",
                    type = "header",
                    text = _("Panels"),
                },
                {
                    id = "all_panels",
                    type = "action",
                    text = _("All Panels…"),
                    callback = "showPanels",
                    keep_menu_open = true,
                    help_text = _("Quick Settings, Quick Actions and panels of your own: what is on each (settings, actions, pages, chats and KOReader's own functions), in which order, and its gesture. New Panel… makes one. Each panel's own gear has the same."),
                    separator = true,
                },
                -- Gestures
                {
                    id = "gestures_header",
                    type = "header",
                    text = _("Gestures"),
                },
                {
                    id = "show_in_gesture_menu",
                    type = "toggle",
                    text = _("Register gesture actions"),
                    path = "features.show_in_gesture_menu",
                    default = true,
                    help_text = _("The actions ticked for KOReader's gesture list (on an action's page, In menus) stand there, where its gestures and profiles pick from. One that has a gesture stands there anyway. A change counts after a restart of KOReader."),
                    on_change = function()
                        local InfoMessage = require("ui/widget/infomessage")
                        local UIManager = require("ui/uimanager")
                        UIManager:show(InfoMessage:new{
                            text = _("Please restart KOReader for this change to take effect."),
                        })
                    end,
                    separator = true,
                },
                -- KOReader viewers
                {
                    id = "viewers_header",
                    type = "header",
                    text = _("Text selection in viewers"),
                },
                {
                    id = "enhance_text_selection",
                    type = "toggle",
                    text = _("Enhance text selection"),
                    path = "features.enhance_text_selection",
                    default = false,
                    help_text = _("Text you select in KOReader's own windows (its dictionary popup, its text viewers, its footnote popups) gets the menu a selection has in KOAssistant's windows: Copy, Dictionary, Wikipedia, Translate, your quick actions, and Save Selection to Note for a word you looked up in a book. One word is looked up in the dictionary at once; a longer selection, or a very long press, opens the menu. Off: KOReader does its own thing there. A change applies to the next window you open."),
                },
                {
                    -- Which actions the selection's menu offers as rows (B824):
                    -- KOAssistant's own windows and, with the switch above,
                    -- KOReader's
                    id = "selection_menu_actions",
                    type = "action",
                    text = _("Selection Menu Actions"),
                    callback = "showSelectionMenuManager",
                    keep_menu_open = true,
                    help_text = _("Choose and order the actions offered in the menu that text selected inside a window gets (a chat, an X-Ray page, and with Enhance text selection KOReader's dictionary, text viewers and footnote popups). An action runs on the selected text, with as much of the window's own text for context as the next setting says, and its answer opens beside the selection where the Minimal Popup is on for it. Until you add or remove an action it follows the Minimal Popup's own actions, with Translate first (Translate, Quick Define, Quick Explain and Simplify by default), or the highlight menu's actions if you tick that row instead; moving rows changes their order alone. A long-press on a row of the menu itself runs the action another way once, or removes it from the menu."),
                },
                {
                    -- How much of a window's own text goes along with a chat
                    -- or an action about words selected in it (B824 step 3,
                    -- B846; koassistant/ui/window_chat.lua reads it)
                    id = "window_selection_context",
                    type = "dropdown",
                    text = _("Text Sent Along from a Window"),
                    path = "features.window_selection_context",
                    default = "auto",
                    options = {
                        { value = "auto", label = _("Whole text when short, else the paragraph") },
                        { value = "whole", label = _("Whole text") },
                        { value = "paragraph", label = _("Paragraph") },
                        { value = "sentence", label = _("Sentence") },
                        { value = "none", label = _("Nothing") },
                    },
                    help_text = _("When you select words in a window (a footnote, a lookup entry, an answer, an X-Ray entry) and start a chat or run an action on them, this much of that window's own text goes along as context: the whole text when it is short (up to 8,000 characters; up to 2,000 for a footnote, which is the book's own text) and the paragraph when it is longer, the whole text whatever its length, the paragraph or the sentence around the words, or nothing. An action takes it where it would take the text around a selection in the book: Translate takes none unless its own Include Surrounding Context is on, and dictionary actions take the words' sentence as Dictionary Settings say. Change it for one chat with the Ctx chip of the input window, where the row for a long text says how long it is; hold the chip to change it here. Text that needs your yes for the provider (an X-Ray entry built from the book's text, for one) is asked for when it is sent."),
                    separator = true,
                },
                -- The buttons under an answer (B744): which stand on the
                -- window's row and in which order (window_buttons.lua)
                {
                    id = "window_buttons_header",
                    type = "header",
                    text = _("Window buttons"),
                },
                {
                    id = "chat_window_buttons",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Chat Window Buttons: %1"),
                            #require("koassistant.ui.window_buttons").picked("chat", f))
                    end,
                    callback = "showChatWindowButtons",
                    keep_menu_open = true,
                    help_text = _("The buttons under an answer in the chat window: tick the ones you want on the row and move them into your order. As shipped: Reply, Copy, Save to Note, Notebook, the arrows to the first and the last page, More… and Close. What is not ticked, or does not fit on the row, is under More… in the window. How the window shows its text (Markdown or plain, with or without the quote) is in its gear menu, on the row or not. One setup for all chats. This list is also in that gear menu, and a long press on More… opens it."),
                },
                {
                    id = "result_window_buttons",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Artifact Window Buttons: %1"),
                            #require("koassistant.ui.window_buttons").picked("result", f))
                    end,
                    callback = "showArtifactWindowButtons",
                    keep_menu_open = true,
                    help_text = _("The buttons under a saved result (a summary, a recap, a pinned answer, an AI Wiki entry, the X-Ray's Full View, your notebook): tick the ones you want on the row and move them into your order. As shipped: → Chat, Copy, Regenerate (or Update), the arrows to the first and the last page, More… and Close; a notebook has Edit and Open in Reader where a result has Regenerate. A window shows the buttons its result has; what is not ticked, or does not fit, is under More… there. Markdown or plain text is in its gear menu, on the row or not. One setup for every kind of saved result. This list is also in that gear menu, and a long press on More… opens it."),
                },
                {
                    id = "translate_window_buttons",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Translate Window Buttons: %1"),
                            #require("koassistant.ui.window_buttons").picked("translate", f))
                    end,
                    callback = "showTranslateWindowButtons",
                    keep_menu_open = true,
                    help_text = _("The buttons under a translation in its own window: tick the ones you want on the row and move them into your order. As shipped: → Chat (With AI after Google Translate), Copy, Save to Note, Show Original, the arrows to the first and the last page, More… and Close. What is not ticked, or does not fit on the row, is under More… in the window: Language, for one. Markdown or plain text, and Show Original, are in its gear menu, on the row or not. This list is also in that gear menu, and a long press on More… opens it. A translation in the Minimal Popup has no buttons: a tap inside it opens this window."),
                },
                {
                    -- A generated image on the whole screen (B881)
                    id = "image_window_buttons",
                    type = "action",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Image Window Buttons: %1"),
                            #require("koassistant.ui.window_buttons").picked("image", f))
                    end,
                    callback = "showImageWindowButtons",
                    keep_menu_open = true,
                    help_text = _("The buttons under a generated image on the whole screen: tick the ones you want on the row and move them into your order. As shipped: Change… (say what should be different in the picture), Regenerate… (its prompt drawn again, with the settings you pick), Original size, Rotate, Info (who drew it, and its prompt), Versions… (the other pictures of the same passage), Delete, the arrows to the picture before it and the next one, and Close. What is not ticked, or does not fit on the row, is under More… there. A tap in the middle of the picture takes the title and the buttons away, and another brings them back."),
                },
                {
                    -- The row under an entry of KOReader's dictionary in the
                    -- Minimal Popup (B1009): one row, there where it is switched on
                    id = "dict_popup_buttons",
                    type = "action",
                    text_func = dictPopupButtonsText,
                    callback = "showDictPopupButtons",
                    keep_menu_open = true,
                    help_text = _("The buttons under KOReader's dictionary in the Minimal Popup (Dictionary Settings, Buttons in the Popup: off by default, and also switched at the foot of this list). Tick the ones you want on the row and move them into your order. As shipped: Wikipedia, Search, Translate, your AI action and More…. The AI action is the Bypass Action of Dictionary Settings: tap it to run it, hold it for your other actions for a word. What is not ticked, or does not fit on the row, is under More… in the popup: Highlight, Copy, +Vocab, another word, a chat about the definition, KOReader's own window. This list is also in the menu of the popup's + (a long press), and a long press on More… opens it."),
                },
                {
                    id = "window_button_rows",
                    type = "radio",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        return T(_("Button Rows: %1"),
                            require("koassistant.ui.window_buttons").rowCount(f) == 2 and _("Two") or _("One"))
                    end,
                    path = "features.window_button_rows",
                    default = 1,
                    options = {
                        { value = 1, text = _("One row, the rest under More…") },
                        { value = 2, text = _("Two rows") },
                    },
                    help_text = _("How many rows of buttons the chat window, a saved result's window and the translate window have. One: the row you picked, and every other button under More…, which leaves the answer the room of the second row. Two: your ticked buttons run over two rows; until you arrange them yourself, the two rows hold most of what they held before, with More… for the rest. A generated image and the Minimal Popup always have one row. Also at the foot of those three windows' lists above."),
                },
                {
                    id = "window_button_icons",
                    type = "toggle",
                    text = _("Button Icons"),
                    path = "features.window_button_icons",
                    default = true,
                    help_text = _("Icons in place of words on the buttons of the chat window, a saved result, a translation, a generated image and KOReader's dictionary in the Minimal Popup. The buttons are equally wide then, whatever your language; Reply, → Chat, MD ON and your AI action keep their words. Hold an icon to see its name, or the choices behind it; More… in a window and the lists above show each icon beside its name. Turn this off for words on every button. The window an answer arrives in always has words. The icons are KOReader's own: there is nothing to install. Also at the foot of the lists above."),
                    separator = true,
                },
                -- (The old tail "Input dialog" header + gear-pointer info row is
                -- gone since round 4 2026-08-17: superseded by the Input dialogs
                -- section above — its id also collided with that section's header.)
            },
        },

        -- Gestures (B489, 2026-10-19): the Gestures screen, a top-level row
        {
            id = "gestures_screen",
            type = "action",
            text = _("Gestures"),
            emoji = "👆",
            callback = "showGesturesScreen",
            keep_menu_open = true,
            help_text = _("Every panel, page, setting and action of KOAssistant that KOReader's gestures can open or run, with the gestures it has now. Tap one to give it any KOReader gesture (a gesture in use shows what holds it and can be replaced) or to remove one. Changes apply at once while KOReader's gesture plugin is loaded."),
        },
        -- The Setup Wizard by topic (its two faces run at the first interaction)
        {
            id = "setup_wizard",
            type = "action",
            text = _("Setup Wizard"),
            emoji = "🪄",
            callback = "rerunSetupWizard",
            keep_menu_open = true,
            help_text = _("Re-run any part of the setup: the provider, privacy, your language, what a long press on a word brings up, text selection in KOReader's windows, the (KOA) mark on the plugin's buttons, the panels' gestures, the emoji icons and their font. Each topic shows what it is set to."),
        },
        -- Backup, Sync & Reset submenu
        {
            id = "backup_and_reset",
            type = "submenu",
            text = _("Backup, Sync & Reset"),
            emoji = "💾",
            items = {
                {
                    id = "create_backup",
                    type = "action",
                    text = _("Create Backup"),
                    help_text = _("Saves KOAssistant's data to one file: settings, actions, domains and behaviors, groups and book settings, chats, X-Rays and saved results, notebooks and, if selected, API keys."),
                    callback = "showCreateBackupDialog",
                    keep_menu_open = true,
                },
                {
                    id = "restore_backup",
                    type = "action",
                    text = _("Restore from Backup"),
                    help_text = _("Shows the backups on this device. Tap one to select what to restore. Merge adds it to the existing data, Replace sets it back to the state in the backup. A restore point is created first, so that a restore can be undone."),
                    callback = "showRestoreBackupDialog",
                    keep_menu_open = true,
                },
                {
                    id = "manage_backups",
                    type = "action",
                    text = _("View Backups"),
                    help_text = _("Shows the backups on this device with their date and size. Tap one to view, restore or delete it."),
                    callback = "showBackupListDialog",
                    keep_menu_open = true,
                },
                {
                    id = "backup_settings_info",
                    type = "header",
                    text = _("Backups are stored in: koassistant_backups/"),
                    separator = true,
                },
                -- Sync through a cloud folder (koassistant/storage/cloud_sync.lua)
                {
                    id = "device_sync",
                    type = "submenu",
                    text = _("Sync Between Devices"),
                    separator = true,
                    items = {
                        {
                            id = "cloud_folder",
                            type = "action",
                            text_func = function() return require("koassistant.storage.cloud_sync").label() end,
                            help_text = _("The folder in your cloud that your devices share: pick the same one on each of them. It uses KOReader's Cloud storage (WebDAV, Dropbox or FTP).\n\nChats, X-Rays, saved results and pinned answers are synced. Settings, API keys, actions, groups and notebooks are not: a backup brings them to another device. Highlights and pictures stay on each device."),
                            callback = "showCloudFolder",
                            keep_menu_open = true,
                        },
                        {
                            id = "sync_now",
                            type = "action",
                            text = _("Sync Now"),
                            help_text = _("Brings the chats and saved results of all your books together with what your other devices put into the cloud folder. A chat that went on in two places is kept as two chats."),
                            callback = "syncNow",
                            keep_menu_open = true,
                        },
                        {
                            id = "cloud_sync_auto",
                            type = "toggle",
                            text = _("Sync When a Book Opens or Closes"),
                            path = "features.cloud_sync_auto",
                            default = false,
                            help_text = _("Syncs a book's chats and saved results when you open it and when you close it. Only while there is a connection, and only once a cloud folder is picked.\n\nKOReader stands still for a moment while it talks to the cloud."),
                        },
                    },
                },
                -- Maintenance
                {
                    id = "validate_indexes",
                    type = "action",
                    text = _("Validate Data Indexes"),
                    help_text = _("Checks chat history, artifact, notebook, and pinned indexes for stale entries (books that were moved or deleted outside KOReader) and fixes count mismatches.\n\nThis runs automatically for individual entries when browsing, but you can run a full validation here if needed."),
                    callback = "validateAllIndexes",
                    keep_menu_open = true,
                },
                {
                    id = "rebuild_indexes",
                    type = "action",
                    text = _("Rebuild Data Indexes"),
                    help_text = _("Finds books whose KOAssistant data (artifacts, chats, notebooks, pinned) exists on disk but doesn't show in this device's browsers, e.g. after syncing sidecar files from another device, restoring a backup, or migrating devices.\n\nChecks your reading history, KOReader's sidecar locations, and the scan folders configured below, then removes stale entries. Books on unmounted storage get pruned; run again with the storage mounted to re-add them.\n\nMay take a while on large libraries."),
                    callback = "rebuildAllIndexes",
                    keep_menu_open = true,
                },
                {
                    id = "index_scan_folders",
                    type = "submenu",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local folders = f.index_scan_folders or {}
                        if #folders == 0 then
                            return _("Index Scan Folders: None")
                        else
                            return T(_("Index Scan Folders: %1"), #folders)
                        end
                    end,
                    help_text = _("Folders to scan during index rebuild: point this at your synced book folders. A rebuild, and a backup gathering the data of your books, scan only these folders. Folders that don't exist on this device are skipped.\n\nNote: a settings reset clears this list."),
                    callback = "getIndexScanFoldersMenuItems",
                },
                {
                    id = "index_rebuild_on_start",
                    type = "toggle",
                    text = _("Auto-Rebuild on Startup"),
                    path = "features.index_rebuild_on_start",
                    default = false,
                    help_text = _("Also run the index rebuild automatically after KOReader starts: at most once per day, only when scan folders are configured, quietly in the background."),
                    separator = true,
                },
                -- Reset Settings submenu
                {
                    id = "reset_settings",
                    type = "submenu",
                    text = _("Reset Settings..."),
                    items = {
                        -- Quick: Settings only
                        {
                            id = "quick_reset_settings",
                            type = "action",
                            text = _("Quick: Settings only"),
                            help_text = _("Resets ALL settings in this menu to defaults:\n• Provider, model, temperature\n• Streaming, display, export settings\n• Dictionary & translation settings\n• Reasoning & debug settings\n\nKeeps: API keys, your languages and selections (behavior, domain, trusted providers, X-Ray defaults, favorite models, toolbar buttons, export folder), what is on the panels, all actions, custom behaviors/domains, custom providers/models, gesture registrations, chat history."),
                            confirm = true,
                            confirm_text = _("Reset all settings to defaults?\n\nResets ALL settings in Settings menu:\n• Provider, model, temperature\n• Streaming, display, export settings\n• Dictionary & translation settings\n• Reasoning & debug settings\n\nKeeps: API keys, your languages and selections (behavior, domain, trusted providers, X-Ray defaults, favorite models, toolbar buttons, export folder), what is on the panels, all actions, custom behaviors/domains, custom providers/models, gesture registrations, chat history."),
                            callback = "quickResetSettings",
                        },
                        -- Quick: Actions only
                        {
                            id = "quick_reset_actions",
                            type = "action",
                            text = _("Quick: Actions only"),
                            help_text = _("Resets all action-related settings:\n• Custom actions you created\n• Edits to built-in actions, prompts included\n• Disabled actions (re-enables all)\n• All action menus (highlight, dictionary, selection, input dialogs, general, file browser)\n• What is on Quick Settings and Quick Actions\n\nKeeps: All settings, API keys, custom behaviors/domains, custom providers/models, the panels you made, gesture registrations, chat history."),
                            confirm = true,
                            confirm_text = _("Reset all action settings?\n\nResets:\n• Custom actions you created\n• Edits to built-in actions, prompts included\n• Disabled actions (re-enables all)\n• All action menus (highlight, dictionary, selection, input dialogs, general, file browser)\n• What is on Quick Settings and Quick Actions\n\nKeeps: All settings, API keys, custom behaviors/domains, custom providers/models, the panels you made, gesture registrations, chat history."),
                            callback = "quickResetActions",
                        },
                        -- Quick: Fresh start
                        {
                            id = "quick_reset_fresh_start",
                            type = "action",
                            text = _("Quick: Fresh start"),
                            help_text = _("Resets:\n• All settings (provider, model, temperature, all toggles)\n• All actions (custom, edits, menus, the + Gesture Menu list)\n• What is on Quick Settings and Quick Actions, and the panels you made\n• Custom behaviors & domains\n• Custom providers & models\n\nKeeps: API keys and subscription sign-in, your languages, gesture registrations, chats, notebooks, saved results, and what you set for single books, folders and groups. Offers the Setup Wizard when it is done."),
                            confirm = true,
                            confirm_text = _("Fresh start?\n\nResets:\n• All settings (provider, model, temperature, all toggles)\n• All actions (custom, edits, menus, the + Gesture Menu list)\n• What is on Quick Settings and Quick Actions, and the panels you made\n• Custom behaviors & domains\n• Custom providers & models\n\nKeeps: API keys and subscription sign-in, your languages, gesture registrations, chats, notebooks, saved results, and what you set for single books, folders and groups.\n\nThe Setup Wizard is offered when it is done."),
                            callback = "quickResetFreshStart",
                            separator = true,
                        },
                        -- Custom reset
                        {
                            id = "custom_reset",
                            type = "action",
                            text = _("Custom reset..."),
                            help_text = _("Opens a checklist to choose exactly what to reset:\n• Settings (all toggles and preferences)\n• Custom actions\n• Action edits\n• Action menus\n• Custom providers & models\n• Behaviors & domains\n• API keys (with warning)"),
                            callback = "showCustomResetDialog",
                            keep_menu_open = true,
                            separator = true,
                        },
                        -- Clear chat history
                        {
                            id = "clear_chat_history",
                            type = "action",
                            text = _("Clear all chat history"),
                            help_text = _("Deletes all saved conversations across all books."),
                            confirm = true,
                            confirm_text = function()
                                return _("Delete all chat history?\n\nThis removes all saved conversations across all books.\n\nThis cannot be undone.")
                                    .. require("koassistant.chat.chat_history_manager"):new():waitingNote()
                                    .. require("koassistant.storage.cloud_sync").clearNote()
                            end,
                            callback = "clearAllChatHistory",
                        },
                    },
                },
            },
        },

        -- Advanced submenu
        {
            id = "advanced",
            type = "submenu",
            text = _("Advanced"),
            emoji = "⚙️",
            items = {
                -- Reasoning / Thinking — per-model reasoning system.
                -- Global Minimal/Default/Maximum stance + optional per-model overrides
                -- (features.reasoning_prefs), resolved in koassistant/request/model_constraints.lua.
                {
                    id = "reasoning_submenu",
                    type = "submenu",
                    text = _("Reasoning"),
                    items = {
                        -- Global stance (base layer for every model)
                        {
                            id = "reasoning_stance",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local stance = (f.reasoning_prefs and f.reasoning_prefs.stance) or "default"
                                local labels = { minimal = _("Minimal"), default = _("Default"), maximum = _("Maximum") }
                                return T(_("Global stance: %1"), labels[stance] or stance)
                            end,
                            help_text = _("How much reasoning across all models, as far as each model allows. Override individual models below."),
                            path = "features.reasoning_prefs.stance",
                            default = "default",
                            -- (side by side in the long press of the Reasoning tile)
                            quick_choices = true,
                            options = {
                                { value = "minimal", text = _("Minimal (off where possible)"), short = _("Minimal") },
                                { value = "default", text = _("Default (let each model decide)"), short = _("Default") },
                                { value = "maximum", text = _("Maximum (most reasoning)"), short = _("Maximum") },
                            },
                            separator = true,
                        },
                        -- Per-model overrides (dynamic, callback-built submenu)
                        {
                            id = "reasoning_per_model",
                            type = "submenu",
                            text = _("Per-model reasoning"),
                            callback = "buildReasoningModelProviderMenu",
                            separator = true,
                        },
                        -- The link at an answer's end (display only; More… has Show Reasoning whatever it says)
                        {
                            id = "show_reasoning_indicator",
                            type = "toggle",
                            text = _("Show Link Under Answers"),
                            help_text = _("An answer the model reasoned for ends with the link \"Reasoning\". A tap on it shows what the model thought.\n\nOff: no link. Show Reasoning under More… still has it."),
                            path = "features.show_reasoning_indicator",
                            default = true,
                            separator = true,
                        },
                    },
                },
                -- Temperature (moved from the top level 2026-08-14: a dial a growing
                -- share of models ignore doesn't earn a slot beside the provider hub;
                -- Reasoning is its natural sibling — both are model-behavior dials).
                {
                    id = "temperature",
                    type = "spinner",
                    text = _("Temperature"),
                    path = "features.default_temperature",
                    default = 0.7,
                    min = 0,
                    max = 2,
                    step = 0.1,
                    precision = "%.1f",
                    info_text = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused, deterministic\nHigher = creative, varied\n\nApplies to free-form chat: most built-in actions set their own temperature."),
                    -- Item 19c: a growing share of models ignore or pin temperature. Annotate
                    -- rather than disable — this is a GLOBAL default that still applies to every
                    -- other model the reader switches to (same rule as the QS web-search tile).
                    suffix_func = function(plugin)
                        local mode = ModelConstraints.temperatureSupport(
                            plugin:getCurrentProvider(), plugin:getCurrentModel())
                        if mode == "rejected" then return _("ignored by this model") end
                        if mode == "forced" then return _("fixed by this model") end
                        return nil
                    end,
                    -- Static on purpose: settings_manager evaluates help_text ONCE at menu-build
                    -- time, so a model-specific string would go stale after switching models via
                    -- the Model row without leaving the menu. The live per-model state rides on
                    -- suffix_func above, which is re-evaluated on every render.
                    help_text = _("Applies to free-form chat: most built-in actions set their own temperature.\nSome models ignore this setting or accept only a fixed value; the row says so when the current model is one of them."),
                    separator = true,
                },
                -- Per-action model tiers (feature plan item 18e): actions carrying a
                -- model_tier hint switch to a faster model of the SAME provider for
                -- that request — model only, prompt/reasoning unchanged. ON by default
                -- (maintainer 2026-08-03: a tier set on an action's page must just
                -- work — hiding it behind an opt-in was a trap); this toggle is the
                -- global kill-switch for users who want uniform model behavior.
                {
                    id = "use_action_tiers",
                    type = "toggle",
                    text = _("Faster Models for Quick Actions"),
                    path = "features.use_action_tiers",
                    default = true,
                    help_text = _("Actions that declare a speed tier (Translate, Quick Define and Quick Explain by default; each action's own page has it under Model) use a faster model from your current provider for that request. Only the model changes; the prompt and settings stay the same. Providers without tier data keep the current model. Turn off to always use your configured model."),
                },
                -- Global tier pins (tier GUI phase 2, docs/tier_gui_plan.md):
                -- each slot follows the active provider's ladder by default, or
                -- pins one provider+model that tier-invoking requests switch to
                -- for that request only. Screen built in main.lua.
                {
                    id = "global_tier_pins",
                    type = "submenu",
                    text = _("Tier Models (Global)"),
                    callback = "buildGlobalTierMenu",
                    separator = true,
                },
                -- Web Search submenu
                {
                    id = "web_search_submenu",
                    type = "submenu",
                    text = _("Web Search"),
                    items = {
                        {
                            type = "info",
                            text = T(_("Supported: %1 (other providers currently ignore this)"),
                                ModelConstraints.getWebSearchProvidersLabel()),
                        },
                        {
                            id = "enable_web_search",
                            type = "toggle",
                            text = _("Enable Web Search"),
                            help_text = T(_("Allow AI to search the web for current information.\n\nSupported providers: %1.\n\nSome of them search with some of their models only: Gemini with those that have Google Search grounding, OpenAI with GPT-5 and newer, xAI with Grok 4 and newer, DeepSeek with its Flash model. OpenRouter works for any model via the :online suffix.\n\nPerplexity searches BY DEFAULT (its native behavior); the Web toggle turns it off per chat or per book.\n\nOther providers currently ignore this setting.\n\nThis is a global default: per-request toggles (input dialog, chat viewer) adapt to the active provider.\n\nIncreases token usage/cost."),
                                ModelConstraints.getWebSearchProvidersLabel())
                                -- Appended as its own sentence rather than folded into the
                                -- string above so the existing translations survive. Field
                                -- report 2026-07-26: a user read grounding 429s as "some
                                -- plugin features are broken" -- search runs on a quota of
                                -- its own, which nothing in the UI said.
                                .. "\n\n" .. _("Note: on Gemini, web search means Google Search grounding, which is billed against its own quota -- separate from normal requests, and on the free tier sometimes zero. If searching actions fail with a quota error while plain ones work, that is the usual cause."),
                            path = "features.enable_web_search",
                            default = false,
                        },
                        {
                            id = "web_search_effort",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local effort = f.web_search_effort or "standard"
                                local labels = {
                                    light = _("Light"),
                                    standard = _("Standard"),
                                    thorough = _("Thorough"),
                                }
                                return T(_("Search Depth: %1"), labels[effort] or effort)
                            end,
                            help_text = _("How much web searching the AI may do per question.\n\nLight: fewest searches, fastest and cheapest.\nStandard: balanced (provider defaults).\nThorough: most searches and context, slower and costlier.\n\nApplies where the provider offers control: Anthropic (up to 2/5/10 searches), OpenAI and Perplexity (search context size), OpenRouter (3/5/10 results), Z.AI (result count and snippet size). Gemini and xAI decide automatically."),
                            path = "features.web_search_effort",
                            default = "standard",
                            options = {
                                { value = "light", text = _("Light (fewest searches)") },
                                { value = "standard", text = _("Standard") },
                                { value = "thorough", text = _("Thorough (most searches)") },
                            },
                            depends_on = { id = "enable_web_search", value = true },
                            separator = true,
                        },
                        {
                            id = "show_web_search_indicator",
                            type = "toggle",
                            text = _("Show Link Under Answers"),
                            help_text = _("An answer the model searched the web for ends with the link \"Sources\" and their number. A tap on it lists the searches and the pages they found.\n\nOff: no link. Show Sources under More… still has them."),
                            path = "features.show_web_search_indicator",
                            default = true,
                        },
                    },
                },
                -- Text Search submenu (B950): the AI searches the open text itself
                -- (the book tools of the code; the keys keep their first names)
                {
                    id = "text_search_submenu",
                    type = "submenu",
                    text = _("Text Search"),
                    items = {
                        {
                            type = "info",
                            text = Constants.textSearchLine(),
                        },
                        {
                            -- Binary since the 2026-08-12 collapse (web-search model);
                            -- the old 3-way tools_posture migrates via _tools_binary_migrated
                            id = "enable_book_tools",
                            type = "toggle",
                            text = _("Enable Text Search"),
                            help_text = _("The AI can search the text and read what it needs. Only those parts are sent, so long books work too. A short text is sent whole (Read Short Texts Whole).\n\nIn a chat about the open book, the AI decides at every message whether it needs the text. The first time it does, you are asked (unless you allowed it). With spoiler protection on, it reads up to your place.\n\nThe Text button changes one chat, Book Settings one book. Explain in Context and Analyze in Context ask you when they start, whether this is on or off.\n\nIt needs a model that can use tools. With some models and servers it stays off until you tap the Text button (a long press on it says why)."),
                            path = "features.enable_book_tools",
                            default = Constants.TEXT_SEARCH_DEFAULT,
                            -- (a stored value says that the reader picked it:
                            -- BookSettings.resolveBookTools)
                            reset_unsets = true,
                        },
                        {
                            -- (features.action_sources: koassistant/ui/kept_source.lua)
                            id = "action_sources",
                            type = "action",
                            text = _("Source for Each Action…"),
                            help_text = _("Explain in Context, Analyze in Context and Thematic Connection ask what to take of the text each time: search it, send it, use its summary, or none of it. Pick an answer here, and a tap on that action runs at once.\n\nThe same choice is in the popup that asks (Always run like this) and behind a long-press on the action. A book, a group or a folder can have its own."),
                            callback = "showActionSources",
                            keep_menu_open = true,
                        },
                        {
                            -- (what goes along of it, and with which requests:
                            -- koassistant/ui/book_part.lua)
                            id = "text_along",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local BookSettings = require("koassistant.books.book_settings")
                                return T(_("Send with Every Request: %1"),
                                    BookSettings.textAlongLabel(BookSettings.resolveTextAlong(nil, f)))
                            end,
                            help_text = _("A part of the text goes along by itself with every message you type about the open book and every action on a passage.\n\nThe Scope button shows it (Ctx beside a passage): there you take it off for one chat. A book, a group or a folder can have its own. The chapter is the one you are in, and with spoiler protection on every part ends at your position.\n\nThe dictionary, Translate, actions that save their result and actions that pick their own source (Explain in Context) don't take it.\n\nA long text makes each request slower and dearer. Providers that cache prompts charge the repeats at a fraction."),
                            path = "features.text_along",
                            default = "none",
                            options = {
                                { value = "none", text = _("Nothing") },
                                { value = "chapter", text = _("Current chapter") },
                                { value = "to_position", text = _("Up to current position") },
                                { value = "full", text = _("Full document") },
                            },
                        },
                        {
                            id = "tool_lookup_effort",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local effort = f.tool_lookup_effort or "standard"
                                local labels = {
                                    quick = _("Quick"),
                                    standard = _("Standard"),
                                    thorough = _("Thorough"),
                                }
                                return T(_("Search Depth: %1"), labels[effort] or effort)
                            end,
                            help_text = _("How much the AI may look up for one question.\n\nQuick: up to 4 lookups in 2 rounds; fastest, for simple questions of fact.\nStandard: up to 8 lookups in 6 rounds, a good balance.\nThorough: up to 16 lookups in 10 rounds, with more text passed on; slower and costlier, for questions that need evidence from many places."),
                            path = "features.tool_lookup_effort",
                            default = "standard",
                            options = {
                                { value = "quick", text = _("Quick (up to 4 lookups)") },
                                { value = "standard", text = _("Standard (up to 8 lookups)") },
                                { value = "thorough", text = _("Thorough (up to 16 lookups)") },
                            },
                        },
                        {
                            id = "tool_whole_text",
                            type = "radio",
                            -- (the word alone: with its size the row is wider than a screen)
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Read Short Texts Whole: %1"),
                                    require("koassistant.books.book_settings").wholeTextLabel(f.tool_whole_text))
                            end,
                            help_text = _("When the readable text (up to your position while spoiler protection is on) is no longer than this, the AI gets it in one piece instead of searching it. Small: about 16,000 characters (some 4,000 tokens). Medium: 64,000, the default. Large: 128,000. Non-Latin scripts count two to three bytes per character.\n\nIt goes along from the first message of a chat that needs it, and with every one after it; providers that cache prompts charge the repeats at a fraction. When the model's known limits cannot take it, the text is searched instead. Off: always search, whatever the length."),
                            path = "features.tool_whole_text",
                            -- false and true are the old on/off switch's values, kept as Off and
                            -- Medium so a stored choice reads right (B402; koassistant/tools/book_tool_runner.lua wholeTextLimit)
                            default = true,
                            options = {
                                { value = false, text = _("Off") },
                                { value = "small", text = _("Small (16,000 characters)") },
                                { value = true, text = _("Medium (64,000 characters)") },
                                { value = "large", text = _("Large (128,000 characters)") },
                            },
                            separator = true,
                        },
                        {
                            id = "show_book_tools_indicator",
                            type = "toggle",
                            text = _("Show Link Under Answers"),
                            help_text = _("An answer the AI searched the text for ends with the link \"Text search\" and the number of lookups. A tap on it lists them.\n\nOff: no link. Show Sources under More… still has them."),
                            path = "features.show_book_tools_indicator",
                            default = true,
                        },
                        {
                            id = "tool_workflow_diagnostics",
                            type = "toggle",
                            text = _("Show Lookups (debug)"),
                            path = "features.tool_workflow_diagnostics",
                            default = false,
                            help_text = _("Adds every lookup, what it returned and the token count to the end of an answer. For finding faults: leave it off for clean answers. What it adds can hold passages of the book."),
                        },
                    },
                },
                -- Image Generation submenu (PR #96 polish)
                {
                    id = "image_generation_submenu",
                    type = "submenu",
                    text = _("Image Generation"),
                    items = {
                        {
                            type = "info",
                            text = _("Pictures from a highlight or your own words"),
                        },
                        {
                            -- A list built when opened (main.lua
                            -- imageProviderItems): these choices, the reader's
                            -- custom providers that could draw (B845), then
                            -- Another provider… (B851). `options` names the
                            -- listed choices for the generated reference
                            id = "image_gen_provider",
                            type = "submenu",
                            callback = "imageProviderItems",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Provider: %1"), require("koassistant.images.image_generator")
                                    .providerOptionText(f, f.image_gen_provider, plugin))
                            end,
                            help_text = _("Which provider generates images.\n\n'Follow main provider' uses your current chat provider when it is one of the four that also make images (OpenAI, xAI, Gemini, OpenRouter). Picking one explicitly lets image generation work no matter which chat provider is active: it uses that provider's own API key.\n\nReplicate makes images only (it is no chat provider): pick it here, with its API token under Settings → API Keys & Auth.\n\nA custom provider you added is listed here too when its address is an OpenAI-style chat address. Another provider… lists every other provider you have set up whose server can be asked for images the same way (Z.AI, for example, with the model ID glm-image, or NanoGPT with z-image-turbo), and ends with Add custom provider..., for a server you have not added yet. Apart from Z.AI and NanoGPT, KOAssistant has not tested these for images: pick one if its server makes images, then name its image model under Other provider model. A provider outside the four is never used for images unless you pick it.\n\nWhen nobody can make a picture yet (the provider in effect has no API key, or your chat provider is not one of those four), the first tap of Generate Image or Illustrate… asks who makes your images. You can add an API key right there, and the answer is saved here."),
                            path = "features.image_gen_provider",
                            default = "auto",
                            options = {
                                { value = "auto", text = _("Follow main provider") },
                                { value = "openai", text = "OpenAI" },
                                { value = "xai", text = "xAI (Grok)" },
                                { value = "gemini", text = "Gemini" },
                                { value = "openrouter", text = "OpenRouter" },
                                { value = "replicate", text = "Replicate" },
                            },
                            separator = true,
                        },
                        {
                            id = "image_gen_model_openai",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("OpenAI model: %1"), imageModelLabel("openai", f.image_gen_model_openai))
                            end,
                            help_text = _("gpt-image-2.6-flare is fast (about 10 s at low quality) and cheap; gpt-image-2.6-sunburst gives the finest detail but is slower (about 25 s). The 2.5 pair and gpt-image-2 stay listed."),
                            path = "features.image_gen_model_openai",
                            default = "default",
                            options = imageModelOptions("openai"),
                            enabled_func = function(plugin) return imageRowsProvider(plugin) == "openai" end,
                        },
                        {
                            id = "image_gen_model_xai",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("xAI model: %1"), imageModelLabel("xai", f.image_gen_model_xai))
                            end,
                            help_text = _("grok-imagine-image is fast and the cheapest; grok-imagine-image-2.0 makes better pictures at about twice the price."),
                            path = "features.image_gen_model_xai",
                            default = "default",
                            options = imageModelOptions("xai"),
                            enabled_func = function(plugin) return imageRowsProvider(plugin) == "xai" end,
                        },
                        {
                            id = "image_gen_model_gemini",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Gemini model: %1"), imageModelLabel("gemini", f.image_gen_model_gemini))
                            end,
                            help_text = _("Nano Banana 3 is Google's everyday image model; Flash Lite is the fastest and cheapest; 3 Pro gives the finest detail but is slower. Nano Banana 2.1, the one before, stays listed."),
                            path = "features.image_gen_model_gemini",
                            default = "default",
                            options = imageModelOptions("gemini"),
                            enabled_func = function(plugin) return imageRowsProvider(plugin) == "gemini" end,
                        },
                        {
                            -- A submenu built when opened: the listed models,
                            -- a model picked from the live catalog, and More
                            -- models… (main.lua openRouterImageModelItems)
                            id = "image_gen_model_openrouter",
                            type = "submenu",
                            callback = "openRouterImageModelItems",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("OpenRouter model: %1"), imageModelLabel("openrouter", f.image_gen_model_openrouter))
                            end,
                            help_text = _("OpenRouter draws with many makers' models through one key. GPT Image 2.5 Flare is fast and the cheapest (about half a cent at Draft), GPT Image 2.6 Flare its newer sibling (about 2 cents); Nano Banana 3 is Google's everyday model (about 4 cents); FLUX 3.1 (Black Forest Labs, about a cent), its small model FLUX 3 Klein (about a cent, and quick) and Seedream 5.0 Flash (ByteDance, about 2 cents) are other makers'; Recraft v4.1 Flash (under a cent) leans to illustration. Nano Banana 2.1 and FLUX 3, the ones before, stay listed.\n\nMore models… lists OpenRouter's whole image catalog. Shape and Detail adapt to what the picked model takes."),
                            enabled_func = function(plugin) return imageRowsProvider(plugin) == "openrouter" end,
                        },
                        {
                            -- Replicate's image model: the listed models or a
                            -- typed owner/name ID. A submenu built when opened
                            -- (main.lua replicateImageModelItems)
                            id = "image_gen_model_replicate",
                            type = "submenu",
                            callback = "replicateImageModelItems",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Replicate model: %1"), imageModelLabel("replicate", f.image_gen_model_replicate))
                            end,
                            help_text = _("Replicate runs many makers' image models behind one API token. FLUX Schnell is the fastest; Z-Image Turbo, a small model of Alibaba's, is quick too (half a cent at Draft); Nano Banana 2.1 is Google's; FLUX 3.1 Image is Black Forest Labs' newest (about 1.5 cents at Draft), FLUX.2 Pro the one before; Seedream 5 Lite and Seedream 4.5 (4 cents) are ByteDance's; GPT Image 2.6 Flare is OpenAI's fast model; Qwen Image 3 Pro is Alibaba's.\n\nEnter a model ID… takes any other model by its ID on Replicate (owner/name): it is sent the prompt and an aspect ratio only, and Detail does not apply to it. Shape and Detail adapt to what a listed model takes."),
                            enabled_func = function(plugin) return imageRowsProvider(plugin) == "replicate" end,
                            separator_func = function(plugin)
                                -- the model rows end here unless the open provider's row follows
                                return not imageOpenModelRowShown(plugin)
                            end,
                        },
                        {
                            -- An open provider's image model (a custom provider,
                            -- B845 and PR #130; another provider of the reader's,
                            -- B851): the id its server names it by, or none (the
                            -- server's own). A submenu built when opened (main.lua
                            -- customImageModelItems). Shown to a reader who has a
                            -- custom provider that could draw or picked another
                            -- provider.
                            id = "image_gen_model_custom",
                            type = "submenu",
                            callback = "customImageModelItems",
                            text_func = function(plugin)
                                local pick, f = imageOpenProvider(plugin)
                                return T(_("Other provider model: %1"), require("koassistant.images.image_options")
                                    .customModelLabel(pick and f["image_gen_model_" .. pick]))
                            end,
                            help_text = _("The image model of a provider picked under Another provider…, or of a custom provider picked as Provider above, by the ID its server knows it by.\n\nServer default names no model, for a server that draws with its own (LocalAI). Most services need the ID."),
                            visible_func = imageOpenModelRowShown,
                            enabled_func = function(plugin) return imageOpenProvider(plugin) ~= nil end,
                            separator = true,
                        },
                        {
                            id = "image_gen_shape",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Shape: %1"), optionText(IMAGE_SHAPE_OPTIONS, f.image_gen_shape or "fit"))
                            end,
                            help_text = _("The picture's proportions, for every image provider.\n\nFit my screen matches your screen as you hold it, so the picture fills an e-reader's page. Portrait, Landscape and Square are fixed. Let the model choose leaves it to the provider, which often draws a square or a wide picture.\n\nEach model gets the nearest proportions it can draw; OpenAI's 2.5 models and Replicate's Z-Image Turbo draw your screen's own."),
                            path = "features.image_gen_shape",
                            default = "fit",
                            options = IMAGE_SHAPE_OPTIONS,
                        },
                        {
                            id = "image_gen_detail",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Detail: %1"), optionText(IMAGE_DETAIL_OPTIONS, f.image_gen_detail or "draft"))
                            end,
                            help_text = _("How much detail a picture gets, for every image provider. Draft is the fastest and cheapest; Best is the slowest and costs the most.\n\nOpenAI: quality low, medium or high (xhigh on the 2.5 models). xAI: grok-imagine-image-2.0 draws at low or medium quality, and Best at 2k. Gemini: Best draws at 2K, Draft and Standard at 1K, and at Draft Nano Banana 3, Nano Banana 2.1 and Pro think as little as they can before drawing, which makes a picture faster. Replicate: Nano Banana 2.1 draws at 2K at Best and 1K otherwise, Z-Image Turbo, FLUX 3.1 Image and FLUX.2 Pro at 2 MP at Best and 1 MP otherwise, Seedream 5 Lite at 3K at Best and 2K otherwise, GPT Image 2.6 Flare at quality low, medium or high.\n\nGrayed out while the model in use has a single setting (grok-imagine-image, Gemini Flash Lite, and the Replicate models that take no such setting, a typed one included)."),
                            path = "features.image_gen_detail",
                            default = "draft",
                            options = IMAGE_DETAIL_OPTIONS,
                            enabled_func = function(plugin) return imageDetailApplies(plugin) end,
                        },
                        {
                            -- A door to Provider Settings → Content Filter:
                            -- the same value, choices and help text
                            id = "image_content_filter",
                            type = "radio",
                            text_func = contentFilterLabel,
                            help_text = CONTENT_FILTER_HELP,
                            path = "features.gemini_safety",
                            default = "relaxed",
                            options = CONTENT_FILTER_OPTIONS,
                            separator = true,
                        },
                        -- The prompt writer (image round S5, ruling R5: on by
                        -- default) and the style (S6). Opt-out: read ~= false
                        {
                            id = "image_gen_writer",
                            type = "toggle",
                            text = _("Write the prompt with AI"),
                            path = "features.image_gen_writer",
                            default = true,
                            help_text = _("Before each picture of a passage or an X-Ray entry, a text model (Prompt writer, below) writes the prompt the image model receives: from the passage, the text around it, the book's title and author, the book's Background, the X-Ray entries the passage names and your note, under rules that keep it to what the book says (and, with spoiler protection on, to nothing later than the passage).\n\nIt adds one text request (usually a fraction of a cent) and sends that material to the provider of the Prompt writer's model as well: your chat provider, unless Prompt writer names a model of another one. The viewer's caption and the gallery say who wrote the prompt and from what.\n\nOff: the image model gets the style, your note and the passage as it is, with the text around it and the book's title and author."),
                        },
                        -- The reader's own words (B965): who types what to
                        -- draw writes the prompt, so the writer is opt-in
                        -- there: read == true (PromptWriter.writerOn)
                        {
                            id = "image_gen_words_writer",
                            type = "toggle",
                            text = _("Write out your own words with AI"),
                            path = "features.image_gen_words_writer",
                            default = false,
                            help_text = _("For a picture you ask for in your own words (Generate Image in a chat window, without a highlight).\n\nOff: the image model gets the style, then your words as you typed them and, in a book, what the X-Ray says of the people and places you name and the book's title and author. Words that say how the picture is made (\"a photo of…\") go without the style.\n\nOn: the Prompt writer reads them first and writes them out as a full prompt. Everything you asked for stays; what you left open (the light, the distance, the small things) is the writer's to choose. It adds one text request (usually a fraction of a cent).\n\nThe picture's own window has the same choice: Prompt. With something attached there, or with Search the text on, AI always writes the prompt."),
                        },
                        {
                            -- A submenu built when opened (main.lua
                            -- imageWriterModelItems, B850): the chat model,
                            -- the fast model, or a model of its own from the
                            -- usual model list. `options` names the choices
                            -- for the generated reference
                            id = "image_gen_writer_model",
                            type = "submenu",
                            callback = "imageWriterModelItems",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Prompt writer: %1"), require("koassistant.images.image_options").writerModelLabel(f))
                            end,
                            help_text = _("The model that writes the prompt when Write the prompt with AI or Write out your own words with AI is on.\n\nChat model (the default): the model you chat with. Fast model: your chat provider's fast model (or the one a global Fast tier pin names), quicker and cheaper but less careful with the writer's rules. A provider without a fast model uses the chat model either way.\n\nAnother model…: any model of a provider you have set up, picked from your favorites, your recent picks or the full list. A larger model often writes a more detailed prompt. The material then goes to that model's provider."),
                            path = "features.image_gen_writer_model",
                            default = "chat",
                            options = IMAGE_WRITER_MODEL_OPTIONS,
                            enabled_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local writerOn = require("koassistant.images.prompt_writer").writerOn
                                return writerOn(f) or writerOn(f, true)
                            end,
                        },
                        {
                            -- A submenu built when opened (main.lua
                            -- imageStyleItems): the styles, then Custom…
                            id = "image_gen_style",
                            type = "submenu",
                            callback = "imageStyleItems",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Style: %1"), require("koassistant.images.prompt_writer").styleLabel(f))
                            end,
                            help_text = _("How pictures are drawn, for every image provider: Book illustration (the default), Watercolor, Ink drawing, Pencil sketch, Woodcut, Photographic, Film still, Comic, None (nothing about the look: just the words that ask for the picture), or Custom… (your own words, such as \"a 1920s travel poster\").\n\nThe prompt writer works it into the prompt; with the writer off it is the prompt's first line. For a picture in your own words, words that say how it is made (\"a photo of…\", \"…, oil painting\") win over it. What kind of picture it is (one scene, a storyboard, a map) is Layout, below.\n\nA book or a group can have its own (Book Settings → Image style)."),
                        },
                        {
                            -- What kind of picture (B882), beside how it is
                            -- drawn: every Layout goes with every Style
                            id = "image_gen_layout",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                return T(_("Layout: %1"), require("koassistant.images.prompt_writer").layoutLabel(f))
                            end,
                            help_text = _("What kind of picture, for every image provider: One scene (the default), Storyboard (the passage as three or four panels in order) or Map or diagram.\n\nIt goes with any Style: a storyboard in watercolor, a map as a woodcut. How well a look holds across panels or on a map depends on the image model.\n\nA book or a group can have its own (Book Settings → Image layout)."),
                            path = "features.image_gen_layout",
                            default = "scene",
                            options = IMAGE_LAYOUT_OPTIONS,
                            separator = true,
                        },
                        -- Prompt framing (2026-08-13): what surrounds the raw
                        -- selection in the prompt sent to the image API. Both
                        -- opt-out (default true) — ImageGenerator.buildPrompt
                        -- reads them with ~= false
                        {
                            id = "image_gen_frame_identity",
                            type = "toggle",
                            text = _("Include book title/author in prompt"),
                            path = "features.image_gen_frame_identity",
                            default = true,
                            help_text = _("Frame image prompts with the book's title and author, so illustrations can match the work's setting and era.\n\nApplies when generating from a book: from a passage, an X-Ray entry or your own words."),
                        },
                        {
                            id = "image_gen_frame_context",
                            type = "toggle",
                            text = _("Include surrounding text in prompt"),
                            path = "features.image_gen_frame_context",
                            default = true,
                            help_text = _("Add a short slice of the text around the selection, marked as context only, so the illustration reflects the scene the passage sits in."),
                        },
                        {
                            id = "image_gen_prompt_template",
                            type = "action",
                            text = _("Prompt template…"),
                            callback = "showImageGenPromptTemplate",
                            keep_menu_open = true,
                            help_text = _("Shows what goes to the models, with your current settings applied: the prompt writer's instructions and the material it reads when Write the prompt with AI is on, and the plain prompt (the writer's fallback, or the prompt itself with the writer off). The prompt for a picture in your own words follows."),
                            separator = true,
                        },
                        {
                            id = "generated_images_browser",
                            type = "action",
                            text = _("Generated images…"),
                            callback = "showImageBrowser",
                            keep_menu_open = true,
                            help_text = _("The images generated so far, as thumbnails, by book: tap one to view it; hold it to see how it was made, to have something in it changed, to draw its prompt again (as it was, edited, or with another style, shape, detail or model), or to delete it. A new picture is always saved beside the old one."),
                        },
                    },
                },
                -- Provider-specific settings
                {
                    id = "provider_settings",
                    type = "submenu",
                    text = _("Provider Settings"),
                    items = {
                        -- NOTE: the zai/qwen/kimi region rows and the Z.AI
                        -- search engine row are MIRRORED in the provider/model
                        -- hub panels (main.lua buildModelMenu
                        -- provider_radio_rows) — same features keys; keep the
                        -- option lists in sync in both places.
                        {
                            id = "zai_region",
                            type = "radio",
                            text_func = function(plugin)
                                return Constants.providerRegionLabel("zai", plugin.settings:readSetting("features"))
                            end,
                            help_text = _("Select the Z.AI API endpoint.\n\nThe same API key works on both endpoints:\n- International: api.z.ai\n- China: open.bigmodel.cn"),
                            path = "features.zai_region",
                            default = "international",
                            options = {
                                { value = "international", text = _("International (api.z.ai)") },
                                { value = "china", text = _("China (open.bigmodel.cn)") },
                            },
                        },
                        {
                            id = "zai_search_engine",
                            type = "radio",
                            text_func = function(plugin)
                                local f = plugin.settings:readSetting("features") or {}
                                local engine = f.zai_search_engine or "search_pro_jina"
                                local labels = {
                                    search_pro_jina = _("Jina (international)"),
                                    search_pro_bing = _("Bing (international)"),
                                    search_pro_quark = _("Quark (Chinese web)"),
                                    search_pro_sogou = _("Sogou (Chinese web)"),
                                    search_pro = _("Pro (Chinese web)"),
                                    search_std = _("Basic (Chinese web)"),
                                }
                                return T(_("Z.AI Search Engine: %1"), labels[engine] or engine)
                            end,
                            help_text = _("Search engine used for Z.AI web search.\n\nThe international engines (Jina, Bing) return much better sources for non-Chinese queries. The Chinese-web engines suit Chinese-language content."),
                            path = "features.zai_search_engine",
                            default = "search_pro_jina",
                            options = {
                                { value = "search_pro_jina", text = _("Jina (international, default)") },
                                { value = "search_pro_bing", text = _("Bing (international)") },
                                { value = "search_pro_quark", text = _("Quark (Chinese web)") },
                                { value = "search_pro_sogou", text = _("Sogou (Chinese web)") },
                                { value = "search_pro", text = _("Pro (Chinese web)") },
                                { value = "search_std", text = _("Basic (Chinese web)") },
                            },
                        },
                        {
                            -- Every provider whose filter a request can loosen
                            -- (B879); it was Gemini's alone, and named so,
                            -- until v0.27. Its door: Image Generation
                            id = "gemini_safety",
                            type = "radio",
                            text_func = contentFilterLabel,
                            help_text = CONTENT_FILTER_HELP,
                            path = "features.gemini_safety",
                            default = "relaxed",
                            options = CONTENT_FILTER_OPTIONS,
                        },
                        {
                            id = "qwen_region",
                            type = "radio",
                            text_func = function(plugin)
                                return Constants.providerRegionLabel("qwen", plugin.settings:readSetting("features"))
                            end,
                            help_text = _("Select your Alibaba Cloud region.\n\nAPI keys are region-specific and NOT interchangeable:\n- International: Singapore (dashscope-intl)\n- China: Beijing (dashscope)\n- US: Virginia (dashscope-us)"),
                            path = "features.qwen_region",
                            default = "international",
                            options = {
                                { value = "international", text = _("International (Singapore)") },
                                { value = "china", text = _("China (Beijing)") },
                                { value = "us", text = _("US (Virginia)") },
                            },
                        },
                        {
                            id = "kimi_region",
                            type = "radio",
                            text_func = function(plugin)
                                return Constants.providerRegionLabel("kimi", plugin.settings:readSetting("features"))
                            end,
                            help_text = _("Select the Kimi (Moonshot) platform your API key was issued on.\n\nKeys are NOT interchangeable between the two platforms:\n- International: platform.kimi.ai (api.moonshot.ai)\n- China: platform.moonshot.cn (api.moonshot.cn)"),
                            path = "features.kimi_region",
                            default = "international",
                            options = {
                                { value = "international", text = _("International (api.moonshot.ai)") },
                                { value = "china", text = _("China (api.moonshot.cn)") },
                            },
                        },
                        {
                            id = "bedrock_region",
                            type = "radio",
                            text_func = function(plugin)
                                return Constants.providerRegionLabel("bedrock", plugin.settings:readSetting("features"))
                            end,
                            help_text = _("The AWS region whose Bedrock runtime answers. A Bedrock API key is made in one region and works there; a model must be enabled for the account in that region. A base_url in configuration.lua overrides this setting."),
                            path = "features.bedrock_region",
                            default = "us-east-1",
                            options = {
                                { value = "us-east-1", text = _("US East (N. Virginia)") },
                                { value = "us-east-2", text = _("US East (Ohio)") },
                                { value = "us-west-2", text = _("US West (Oregon)") },
                                { value = "ca-central-1", text = _("Canada (Central)") },
                                { value = "eu-central-1", text = _("Europe (Frankfurt)") },
                                { value = "eu-west-1", text = _("Europe (Ireland)") },
                                { value = "eu-west-2", text = _("Europe (London)") },
                                { value = "eu-west-3", text = _("Europe (Paris)") },
                                { value = "eu-north-1", text = _("Europe (Stockholm)") },
                                { value = "ap-south-1", text = _("Asia Pacific (Mumbai)") },
                                { value = "ap-southeast-1", text = _("Asia Pacific (Singapore)") },
                                { value = "ap-southeast-2", text = _("Asia Pacific (Sydney)") },
                                { value = "ap-northeast-1", text = _("Asia Pacific (Tokyo)") },
                                { value = "sa-east-1", text = _("South America (São Paulo)") },
                            },
                        },
                    },
                },
                {
                    id = "debug",
                    type = "toggle",
                    text = _("Console Debug"),
                    help_text = _("Log requests, responses, routing decisions and feature diagnostics to the console/crash log, for developers. Large content is truncated (see below); API keys are never logged. Slows page turns slightly while X-Ray marking is on."),
                    path = "features.debug",
                    default = false,
                    on_change = function(new_value, plugin)
                        -- Routine tracing lives at the plugin logger's dbg, which
                        -- this switch alone turns on (KOReader's own level is
                        -- left as it is, issue #104).
                        require("koassistant.core.debug_utils").syncLogLevel(new_value)
                        -- Most consumers read the flag per request; the marks
                        -- module caches it at sync — resync so the toggle is
                        -- live there too
                        if plugin.syncXrayMarks then
                            local UIManager = require("ui/uimanager")
                            UIManager:nextTick(function()
                                plugin:syncXrayMarks()
                            end)
                        end
                    end,
                },
                {
                    id = "show_debug_in_chat",
                    type = "toggle",
                    text = _("Show Debug in Chat"),
                    help_text = _("Display debug information in chat viewer"),
                    path = "features.show_debug_in_chat",
                    default = false,
                },
                {
                    id = "debug_display_level",
                    type = "radio",
                    text_func = function(plugin)
                        local f = plugin.settings:readSetting("features") or {}
                        local level = f.debug_display_level or "names"
                        local labels = { minimal = _("Minimal"), names = _("Names"), full = _("Full") }
                        return T(_("Debug Detail Level: %1"), labels[level] or level)
                    end,
                    path = "features.debug_display_level",
                    default = "names",
                    help_text = _("How much of each request Show Debug in Chat shows."),
                    depends_on = { id = "show_debug_in_chat", value = true },
                    separator = true,
                    options = {
                        { value = "minimal", text = _("Minimal (messages only)") },
                        { value = "names", text = _("Names (config summary)") },
                        { value = "full", text = _("Full (system blocks)") },
                    },
                },
                {
                    id = "debug_truncate_content",
                    type = "toggle",
                    text = _("Truncate Large Content (debug)"),
                    help_text = _("Shorten long content (book text, cached responses) in debug output: a field over 5,000 characters shows its first and last 2,000 and says how much is left out. Only the output is short; what is sent is whole."),
                    path = "features.debug_truncate_content",
                    default = true,
                    depends_on = { id = "debug", value = true },
                    separator = true,
                },
                -- Asked at every page (request/right_to_left.lua): no restart, no cache to clear
                {
                    id = "repair_right_to_left",
                    type = "toggle",
                    text = _("Repair Arabic and Hebrew Text in PDFs"),
                    help_text = _("Puts Arabic, Persian, Urdu and Hebrew words right in PDFs where KOReader gets them with letters swapped, vowel signs on the wrong letter, or in the wrong order. This happens on your reader, without AI, for all that takes text from the page: selecting and looking up a word, highlights, KOReader's search, and everything the AI reads. It also helps with scans whose text was added by an OCR program. A highlight you already have keeps its text. It does not help where the file has no text or names wrong letters: there, Select from Page lets a model read the picture. Turn it off if a page reads worse with it."),
                    path = "features.repair_right_to_left",
                    default = true,
                    separator = true,
                },
                -- Story guides from BookOrbit (B840): the import's row on the X-Ray button.
                -- Off since BookOrbit stopped sharing guide files (2026-12-11); a guide
                -- already imported keeps working whatever this says (story_guide_ui.importRow)
                {
                    id = "story_guide_import",
                    type = "toggle",
                    text = _("Import Story Guides (BookOrbit)"),
                    help_text = _("Adds Import a story guide… to the X-Ray button of a book that has no X-Ray of its own. A story guide describes a book's people chapter by chapter; BookOrbit, a self-hosted library app, saved its guides as .storyguide files. BookOrbit stopped sharing guide files in December 2026, so work on this is paused, but a guide file you already have can be imported. A guide you imported stays until you remove it from its menu."),
                    path = "features.story_guide_import",
                    default = false,
                    separator = true,
                },
                {
                    id = "test_connection",
                    type = "action",
                    text = _("Test Connection"),
                    callback = "testProviderConnection",
                    keep_menu_open = true,
                },
                {
                    -- The wizard's dev tools (2026-08-11; live since
                    -- 2026-10-19): the probes, the stamps, the faces by hand
                    id = "setup_wizard_dev",
                    type = "action",
                    text = _("Setup Wizard (dev tools)"),
                    callback = "showSetupWizardDev",
                    depends_on = { id = "debug", value = true },
                },
            },
        },

        -- About
        {
            id = "about",
            type = "action",
            text = _("About KOAssistant"),
            callback = "showAbout",
            keep_menu_open = true,
        },
        {
            id = "auto_check_updates",
            type = "toggle",
            text = _("Auto-check for updates on startup"),
            path = "features.auto_check_updates",
            default = true,
            help_text = _("KOAssistant looks for a new version when KOReader starts."),
        },
        {
            id = "check_updates",
            type = "action",
            text = _("Check for Updates"),
            callback = "checkForUpdates",
            keep_menu_open = true,
        },
    },

    -- Helper functions for schema usage
    getItemById = function(self, item_id, items_list)
        items_list = items_list or self.items
        for _idx, item in ipairs(items_list) do
            if item.id == item_id then
                return item
            end
            -- Check submenu items
            if item.type == "submenu" and item.items then
                local found = self:getItemById(item_id, item.items)
                if found then
                    return found
                end
            end
        end
        return nil
    end,

    -- Get the path for dependency resolution
    getItemPath = function(self, item_id, items_list)
        local item = self:getItemById(item_id, items_list)
        if item then
            return item.path or item.id
        end
        return item_id
    end,

    -- Validate a settings value against its schema
    validateSetting = function(self, item_id, value)
        local item = self:getItemById(item_id)
        if not item then
            return false, "Unknown setting: " .. item_id
        end

        if item.type == "toggle" then
            return type(value) == "boolean", "Value must be true or false"
        elseif item.type == "number" or item.type == "spinner" then
            if type(value) ~= "number" then
                return false, "Value must be a number"
            end
            if item.min and value < item.min then
                return false, string.format("Value must be at least %d", item.min)
            end
            if item.max and value > item.max then
                return false, string.format("Value must be at most %d", item.max)
            end
            return true
        elseif item.type == "text" then
            return type(value) == "string", "Value must be text"
        elseif item.type == "radio" then
            for _idx, option in ipairs(item.options) do
                if option.value == value then
                    return true
                end
            end
            return false, "Invalid option selected"
        end

        return true -- No validation for other types
    end,
}

-- Extract all defaults from schema into a flat table
-- Returns: { ["features.render_markdown"] = true, ["features.default_temperature"] = 0.7, ... }
--- @return table defaults  by path
--- @return table unset  the paths a reset leaves unset (`reset_unsets`): where a stored value
---   says that the reader picked it, the default written by a reset would say so too
function SettingsSchema.getDefaults()
    local defaults, unset = {}, {}

    local function extractFromItems(items)
        for _idx, item in ipairs(items) do
            -- Extract default from item if it has path and default
            if item.path and item.default ~= nil then
                defaults[item.path] = item.default
                unset[item.path] = item.reset_unsets
            end
            -- Recurse into submenus
            if item.items then
                extractFromItems(item.items)
            end
        end
    end

    extractFromItems(SettingsSchema.items)
    return defaults, unset
end

-- Apply defaults to features table (used by reset functions)
-- @param features: current features table
-- @param preserve: table of paths to preserve (e.g., {"features.api_keys", "features.custom_behaviors"})
-- @return: new features table with defaults applied
function SettingsSchema.applyDefaults(features, preserve)
    local defaults, unset = SettingsSchema.getDefaults()
    local preserved_values = {}

    -- Save preserved values
    for _idx, path in ipairs(preserve or {}) do
        local key = path:match("^features%.(.+)$")
        if key and features[key] ~= nil then
            preserved_values[key] = features[key]
        end
    end

    -- Build new features with defaults
    local new_features = {}
    for path, default in pairs(defaults) do
        local key = not unset[path] and path:match("^features%.(.+)$")
        if key then
            -- One level of nesting (features.reasoning_prefs.stance) — a dotted key
            -- must land in a subtable, not as a junk flat key (audit settings MEDIUM).
            local parent, child = key:match("^([^%.]+)%.(.+)$")
            if parent then
                if type(new_features[parent]) ~= "table" then new_features[parent] = {} end
                new_features[parent][child] = default
            else
                new_features[key] = default
            end
        end
    end

    -- Restore preserved values
    for key, value in pairs(preserved_values) do
        new_features[key] = value
    end

    -- Keep migration flags
    new_features.behavior_migrated = true

    return new_features
end

return SettingsSchema
