-- Generates wiki/Settings-Reference.md from koassistant/ui/settings_schema.lua:
-- every row of the KOAssistant menu in menu order (settings_order.lua's), with
-- its help text, its default and its choices, and a link to the wiki page that
-- explains it. A row that stands on a second page too is explained once.
-- The page is never edited by hand; a schema change is followed by
--     lua tests/tools/gen_settings_reference.lua
-- and tests/unit/test_wiki_pages.lua fails until the committed page equals
-- this script's output. OWNERS maps row ids (never positions) to pages, so a
-- row that moves in a menu reorganization keeps its owner; a submenu's owner
-- is inherited by its rows unless they name their own.
--
-- As a module (the unit test): local Gen = dofile(path); Gen.generate() -> text
-- As a script: writes the page and prints its path.

local Gen = {}

-- Owner page per row or submenu id. A row without an entry inherits its
-- nearest ancestor's; the fallback is the Settings-Reference page itself.
Gen.OWNERS = {
    anki_export_actions = "Conversations-Notebooks-and-Export",
    anki_columns = "Conversations-Notebooks-and-Export",
    gestures_screen = "Setup-Gestures-and-Panels",
    setup_wizard = "Setup-Gestures-and-Panels",
    search_settings = "Setup-Gestures-and-Panels",
    about = "Backups-and-Updates",
    auto_check_updates = "Backups-and-Updates",
    check_updates = "Backups-and-Updates",
    temperature = "Providers-and-Models",
    use_action_tiers = "Providers-and-Models",
    book_info_in_chat = "Privacy-and-Data",
    spoiler_free_chat = "Spoiler-Protection",
    folder_settings = "Book-Settings-and-Book-Hub",
    -- top rows
    quick_settings_panel = "Setup-Gestures-and-Panels",
    quick_actions_panel = "Setup-Gestures-and-Panels",
    all_panels = "Setup-Gestures-and-Panels",
    chat_about_book = "Contexts-and-Chat",
    book_hub = "Book-Settings-and-Book-Hub",
    new_general_chat = "Contexts-and-Chat",
    library_actions = "Contexts-and-Chat",
    chat_history = "Conversations-Notebooks-and-Export",
    browse_notebooks = "Conversations-Notebooks-and-Export",
    browse_artifacts = "Artifacts-and-Caching",
    book_groups = "Book-Groups-and-Series",
    provider_model = "Providers-and-Models",
    api_keys = "Providers-and-Models",
    -- the pages of the settings
    model_and_keys = "Providers-and-Models",
    how_the_ai_answers = "Contexts-and-Chat",
    answer_windows = "Chat-Windows",
    emoji_settings = "Actions-and-Menus",
    quick_answer_preset = "Contexts-and-Chat",
    reading_and_library = "Reading-Analysis-Actions",
    xray_settings_menu = "Using-X-Ray",
    enable_library_scanning = "Privacy-and-Data",
    library_scan_folders_reading = "Privacy-and-Data",
    saving_and_exporting = "Conversations-Notebooks-and-Export",
    ai_language_settings = "Languages",
    repair_right_to_left = "Languages",
    skip_margin_text = "Contexts-and-Chat",
    dictionary_settings = "Dictionary-and-Translation",
    translate_settings = "Dictionary-and-Translation",
    minimal_popup_settings = "Chat-Windows",
    highlight_settings = "Contexts-and-Chat",
    select_from_page_settings = "Select-from-Page-Image",
    page_hold = "Select-from-Page-Image",
    dictionary_bypass = "Dictionary-and-Translation",
    short_selection_words = "Dictionary-and-Translation",
    actions_and_prompts = "Actions-and-Menus",
    manage_behaviors = "Prompts-Behaviors-and-Domains",
    manage_domains = "Prompts-Behaviors-and-Domains",
    default_behavior = "Prompts-Behaviors-and-Domains",
    default_domain = "Prompts-Behaviors-and-Domains",
    default_type = "Types-of-Text",
    privacy_data = "Privacy-and-Data",
    menus_and_buttons = "Actions-and-Menus",
    window_buttons = "Chat-Windows",
    backup_and_reset = "Backups-and-Updates",
    about_and_updates = "Backups-and-Updates",
    device_sync = "Sync-Between-Devices",
    advanced = "Advanced-Configuration-and-Development",
    reasoning_submenu = "Reasoning-Web-Search-and-Text-Search",
    global_tier_pins = "Providers-and-Models",
    web_search_submenu = "Reasoning-Web-Search-and-Text-Search",
    text_search_submenu = "Reasoning-Web-Search-and-Text-Search",
    image_generation_submenu = "Image-Generation",
    provider_settings = "Providers-and-Models",
}

Gen.PAGE_NAMES = {
    ["Setup-Gestures-and-Panels"] = "Setup, Gestures and Panels",
    ["Contexts-and-Chat"] = "Contexts and Chat",
    ["Chat-Windows"] = "Chat Windows",
    ["Select-from-Page-Image"] = "Select from Page Image",
    ["Book-Settings-and-Book-Hub"] = "Book Settings and Book Hub",
    ["Conversations-Notebooks-and-Export"] = "Conversations, Notebooks and Export",
    ["Artifacts-and-Caching"] = "Artifacts and Caching",
    ["Book-Groups-and-Series"] = "Book Groups and Series",
    ["Providers-and-Models"] = "Providers and Models",
    ["Reading-Analysis-Actions"] = "Reading Analysis Actions",
    ["Using-X-Ray"] = "Using X-Ray",
    ["Types-of-Text"] = "Types of Text",
    ["Prompts-Behaviors-and-Domains"] = "Prompts, Behaviors and Domains",
    ["Spoiler-Protection"] = "Spoiler Protection",
    ["Privacy-and-Data"] = "Privacy and Data",
    ["Languages"] = "Languages",
    ["Dictionary-and-Translation"] = "Dictionary and Translation",
    ["Actions-and-Menus"] = "Actions and Menus",
    ["Backups-and-Updates"] = "Backups and Updates",
    ["Sync-Between-Devices"] = "Sync Between Devices",
    ["Advanced-Configuration-and-Development"] = "Advanced Configuration and Development",
    ["Reasoning-Web-Search-and-Text-Search"] = "Reasoning, Web Search and Text Search",
    ["Image-Generation"] = "Image Generation",
    ["Settings-Reference"] = "Settings Reference",
}

-- Labels for rows whose menu text is computed at run time (text_func): what
-- the row shows, with its live part as "…".
Gen.DYNAMIC_LABELS = {
    provider_model = "Model: current model (provider)",
    emoji_font = "Emoji Font: Installed / Restart KOReader / Not Installed",
    quick_preset_nudge_mode = "Answer Length: …",
    quick_preset_behavior = "Behavior: …",
    quick_preset_model_mode = "Model: … (or Keep current / Fastest for provider / a tier)",
    chapter_quiz_menu = "Chapter Quiz: On / Off",
    xray_card_length = "Card Shows: …",
    xray_card_connections = "Connections on the Card: Always / With the whole entry / Never",
    xray_card_names = "Other Names on the Card: Always / With the whole entry / Never",
    xray_marking_families = "Names to Underline: All / People Only / People & Places",
    xray_button_opens = "X-Ray Button Opens: The X-Ray / The Popup",
    xray_entry_lists = "Entry Lists: Roomy / Two Lines / Compact / Names Only",
    xray_entry_buttons = "Entry Page Buttons: 4",
    toolbar_buttons = "Toolbar Buttons: 8",
    chat_window_buttons = "Chat Window Buttons: 8",
    result_window_buttons = "Artifact Window Buttons: 9",
    translate_window_buttons = "Translate Window Buttons: 8",
    image_window_buttons = "Image Window Buttons: 11",
    window_button_rows = "Button Rows: One / Two",
    dict_popup_buttons = "Minimal Popup Buttons: 5",
    xray_entry_connections = "Entry Page Connections: One Button / Name Buttons",
    xray_appearances_rows = "Mentions by Chapter Rows: KOReader ToC Settings / Compact",
    library_scan_folders_reading = "Library Folders: …",
    folder_settings = "Folder Settings: …",
    interaction_languages = "Your Languages: …",
    primary_language = "Answer Language: …",
    additional_languages = "Additional Languages: …",
    dictionary_language = "Dictionary Language: …",
    dictionary_context_mode = "Surrounding Context: Sentence / Paragraph / Characters / None",
    dictionary_bypass = "Dictionary Bypass: an action",
    highlight_bypass = "Highlight Bypass: an action",
    koreader_long_press = "Long-press on text: one of KOReader's choices",
    translation_language = "Translation Language: …",
    translate_hide_highlight_mode = "Original Text: Follow Global / Always Hide / Hide Long / Never Hide",
    minimal_popup_actions = "Actions Using Minimal Popup: …",
    picture_model = "Model: Chat model / Another model…",
    auto_note_actions = "Auto-save Answers as Notes: …",
    anki_export_actions = "Answers Exported for Anki: …",
    anki_columns = "Anki Columns: ID, Front, Back +5",
    translate_auto_note = "Auto-save Translations as Notes: …",
    manage_behaviors = "Manage Behaviors (N)",
    default_behavior = "Behavior: …",
    default_domain = "Domain: …",
    xray_default_preset_picker = "Preset: …",
    xray_default_categories_picker = "Categories: …",
    xray_default_depth_picker = "Depth: Light / Standard / Deep",
    xray_carried_entries_picker = "Entries from Other Books: In the lists too / Separate list only",
    default_type = "Type: Automatic / Book / Fiction / Nonfiction / Academic book / Textbook / Paper / Article / Manual / your own word",
    trusted_providers = "Trusted Providers: …",
    privacy_preset = "Preset: Default (Ask) / Allow everything / Block everything / Custom",
    index_scan_folders = "Index Scan Folders: …",
    cloud_folder = "Cloud Folder: …",
    reasoning_stance = "All Models: Default / Off where possible / Low / Medium / High / Max",
    web_search_effort = "Search Depth: Light / Standard / Thorough",
    image_gen_provider = "Provider: Follow main provider / … / Another provider…",
    image_gen_model = "Model: …",
    image_gen_shape = "Shape: Fit my screen / Portrait / Landscape / Square / Let the model choose",
    image_gen_detail = "Detail: Draft / Standard / Best",
    image_gen_writer_model = "Prompt writer: Chat model / Fast model / Another model…",
    image_gen_style = "Style: Book illustration / Watercolor / Ink drawing / Pencil sketch / Woodcut / Photographic / Film still / Comic / None / Custom…",
    image_gen_layout = "Layout: One scene / Storyboard / Map or diagram",
    gemini_safety = "Content Filter: Least strict / Provider default",
    text_along = "Send with Every Request: Nothing / Current chapter / Up to current position / Full document",
    tool_lookup_effort = "Search Depth: Light / Standard / Thorough",
    tool_whole_text = "Read Short Texts Whole: Off / Small / Medium / Large",
    debug_display_level = "Debug Detail Level: Minimal / Names / Full",
}

local function label(item)
    if type(item.text) == "string" and item.text ~= "" then return item.text end
    if item.id and Gen.DYNAMIC_LABELS[item.id] then return Gen.DYNAMIC_LABELS[item.id] end
    return "(" .. tostring(item.id or "row") .. ")"
end

-- What a row's words are asked of where they depend on the settings: a new reader's
local NEW_READER = { settings = { data = {}, readSetting = function() return {} end } }

local function plain(s)
    -- one line, pipes escaped for the table
    s = tostring(s or ""):gsub("\n+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return (s:gsub("|", "\\|"))
end

local function optionText(o)
    local words = o.label or o.text
    if type(words) == "function" then words = words(NEW_READER) end
    return plain(words or tostring(o.value))
end

local function valueText(item, v)
    if item.options then
        for _idx, o in ipairs(item.options) do
            if o.value == v then return optionText(o) end
        end
    end
    -- (a row that says the opposite of what is stored)
    if type(v) == "boolean" then return v ~= (item.turned == true) and "On" or "Off" end
    if type(v) == "table" then return "(list)" end
    if type(v) == "function" then return "" end
    if v == nil then return "" end
    return plain(tostring(v))
end

local function choices(item)
    if not item.options then return "" end
    local out = {}
    for _idx, o in ipairs(item.options) do out[#out + 1] = optionText(o) end
    return table.concat(out, " / ")
end

local function anchor(text)
    local s = text:lower():gsub("[^%w%s%-]", ""):gsub("%s", "-")
    return s
end

function Gen.generate(schema)
    schema = schema or require("koassistant.ui.settings_schema")
    local out = {}
    local function w(s) out[#out + 1] = s end
    w("# Settings Reference")
    w("")
    w("Every row of the KOAssistant menu (Tools → KOAssistant, the first row of KOReader's Tools menu), in menu order, with what it does, its default and its choices, and the page that explains the feature. Generated from the plugin's settings schema by `tests/tools/gen_settings_reference.lua`; do not edit by hand, the test suite compares it with the schema.")
    w("")
    w("The first page of the menu holds what a tap opens, the next two the settings. The plugin's own Settings window (the KOAssistant Settings gesture, More Settings… on Quick Settings, every All Settings… button) shows the settings alone.")
    w("")
    w("A row's type: **toggle** (on or off), **choice** (a list of values), **number**, **action** (opens a screen or runs something), **submenu** (holds more rows). A row that is **toggle, choice** has a box before its name: a tap on the box turns it on or off, a tap on the name opens its list. Some rows stand on two pages: they are explained on the first and named on the second. \"Settings → …\" paths on the other pages follow the same words as this page.")
    w("")

    -- what each row does, and when it is grayed out
    local function does(item)
        local help = item.help_text or item.info_text
        if type(help) == "function" then
            -- (one that needs more of the plugin than its settings has no words here)
            local ok, words = pcall(help, NEW_READER)
            help = ok and words or nil
        end
        local parts = {}
        for _idx, need in ipairs(schema.needsOf(item)) do
            local value = need.option and optionText(need.option) or need.value ~= nil and valueText({}, need.value)
            if value then parts[#parts + 1] = schema.nameOf(need.row) .. " is " .. value end
        end
        local text = plain(help)
        if #parts == 0 then return text end
        return text .. (text ~= "" and " " or "") .. "(Grayed out unless " .. table.concat(parts, " and ") .. ".)"
    end
    local function default(item)
        if item.box then return valueText({}, schema:getItemById(item.of[1]).default) end
        for _idx, o in ipairs(item.of and item.options or {}) do
            local is = true
            for id, value in pairs(o.set) do is = is and schema:getItemById(id).default == value end
            if is then return optionText(o) end
        end
        local text = item.default ~= nil and valueText(item, item.default) or ""
        if item.type == "spinner" then
            local range = {}
            if item.min then range[#range + 1] = "min " .. tostring(item.min) end
            if item.max then range[#range + 1] = "max " .. tostring(item.max) end
            if item.step then range[#range + 1] = "step " .. tostring(item.step) end
            if #range > 0 then text = text .. " (" .. table.concat(range, ", ") .. ")" end
        end
        return text
    end

    -- the pages, each a section; the rows between them are "Top rows"
    local top = { title = "Top rows", owner = "Settings-Reference", rows = {} }
    local sections = { top }
    local function walk(items, path, owner, bucket)
        for _idx, item in ipairs(items) do
            local own = Gen.OWNERS[item.id] or owner
            bucket[#bucket + 1] = { path = path .. label(item), owner = own, item = item }
            if item.items then walk(item.items, path .. schema.nameOf(item) .. " → ", own, bucket) end
            for _i, row in ipairs(not item.door and item.foot_rows or {}) do
                -- (a provider's own row stands on that provider's page)
                local page = row.provider and require("koassistant.request.model_lists").providerName(row.provider) .. " → " or ""
                bucket[#bucket + 1] = { path = path .. schema.nameOf(item) .. " → " .. page .. label(row), owner = own, item = row }
            end
        end
    end
    for _idx, item in ipairs(schema.items) do
        if item.items then
            local section = { title = schema.nameOf(item), owner = Gen.OWNERS[item.id] or "Settings-Reference", rows = {} }
            sections[#sections + 1] = section
            walk(item.items, "", section.owner, section.rows)
        else
            walk({ item }, "", "Settings-Reference", top.rows)
        end
    end

    -- contents
    w("## Contents")
    w("")
    for _idx, sec in ipairs(sections) do
        w(string.format("- [%s](#%s)", sec.title, anchor(sec.title)))
    end
    w("")

    local TYPE_WORD = { toggle = "toggle", dropdown = "choice", radio = "choice", spinner = "number", action = "action", submenu = "submenu" }

    for _idx, sec in ipairs(sections) do
        w("## " .. sec.title)
        w("")
        if sec.owner ~= "Settings-Reference" then
            w(string.format("Explained on [%s](%s).", Gen.PAGE_NAMES[sec.owner] or sec.owner, sec.owner))
            w("")
        end
        w("| Row | Type | Does | Default | Choices | Page |")
        w("|---|---|---|---|---|---|")
        for _j, r in ipairs(sec.rows) do
            local item = r.item
            if item.door then
                w(string.format("| %s | | The same row as %s. | | | |", plain(r.path), plain(schema.pathOf(item.id))))
            else
                local kind = item.box and "toggle, choice" or item.of and item.type == "submenu" and "choice" or TYPE_WORD[item.type] or item.type
                local page = r.owner ~= "Settings-Reference" and string.format("[%s](%s)", Gen.PAGE_NAMES[r.owner] or r.owner, r.owner) or ""
                w(string.format("| %s | %s | %s | %s | %s | %s |", plain(r.path), kind, does(item), default(item), choices(item), page))
            end
        end
        w("")
    end
    w("## Related")
    w("")
    w("- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): the per-book rows, which follow these unless set for one book.")
    w("- [Setup, Gestures and Panels](Setup-Gestures-and-Panels): the Quick Settings panel, which holds the rows most people change.")
    w("")
    return table.concat(out, "\n")
end

local function thisScript()
    local src = debug.getinfo(1, "S").source
    return src and src:match("^@?(.*)$") or ""
end

if arg and arg[0] and arg[0]:match("gen_settings_reference") then
    local script = thisScript()
    if script:sub(1, 1) ~= "/" then script = (os.getenv("PWD") or ".") .. "/" .. script end
    local tools_dir = script:match("(.+)/[^/]+$")
    local plugin_dir = tools_dir:match("(.+)/[^/]+$"):match("(.+)/[^/]+$")
    package.path = table.concat({ plugin_dir .. "/?.lua", plugin_dir .. "/tests/?.lua", plugin_dir .. "/tests/lib/?.lua", package.path }, ";")
    require("mock_koreader")
    local text = Gen.generate()
    local path = plugin_dir .. "/wiki/Settings-Reference.md"
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
    print(path)
end

return Gen
