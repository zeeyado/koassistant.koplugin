--[[--
Where every row of the Settings menu stands (B1077): the menu's pages with their names
and signs, and the rows on each, in their order. What a row IS (its kind, its words, the
setting behind it, its help) is koassistant/ui/settings_schema.lua's, which lays its rows
out by this list and hands the menu on.

An entry of a page is

    "id"            the row of the schema: its one home
    door("id")      the same row once more, on a second page a reader looks for it on
    page(id, words, rows)   a page inside this one
    LINE            a line under the row before it

and a page's `words` are
    text            its name; or text_func(plugin), its name with a value ("Chapter
                    Quiz: Off"), with `name` = the name alone
    emoji           its sign, on the first level alone
    help_text       what a long press on it says
    quick_text      its name in a tile's, where a setting's name alone does not tell it
                    from another one ("Note Content (Translate)")
    quick           the rows of its short panel, in their groups (quick_panel.lua): what a
                    reader changes while reading, never what is set once
    window          in its place: the module whose show(plugin, opts) is that panel, a window
                    of its own over the page's rows (the X-Ray's: books/xray_settings.lua)

The rules (test_settings_order): every row of the schema has one home here, or in the
list of a row that stands for it (`of`, `foot`: settings_schema.lua); what a tap opens
comes first (ten rows, KOReader's first page of the menu), then the settings, two pages
of ten; a page has ten rows at the most, so that it is one screen (Privacy & Data alone
has more: its values are looked at together).

@module koassistant.ui.settings_order
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local Constants = require("koassistant.core.constants")

local SettingsOrder = {}

local LINE = {}

local function door(id) return { door = id } end

local function page(id, words, rows)
    words.id, words.type, words.rows = id, "submenu", rows
    return words
end

--- What a tap opens: the first page of the menu in KOReader's
SettingsOrder.OPEN = {
    "quick_settings_panel", "quick_actions_panel", "chat_about_book", "book_hub", "new_general_chat",
    "library_actions", "chat_history", "browse_notebooks", "browse_artifacts", "book_groups",
}

--- The settings: all there is in the plugin's own Settings window
SettingsOrder.SETTINGS = {
    -- ── The AI, and what it does for the reader ─────────────────────────────
    "search_settings",
    page("model_and_keys", { text = _("Model & Keys"), emoji = "🤖" }, {
        "provider_model", "api_keys", "global_tier_pins", "use_action_tiers", "gemini_safety", "test_connection",
    }),
    page("how_the_ai_answers", { text = _("AI Answers"), emoji = "\u{1F9E0}" }, {
        "default_behavior", "default_domain", "default_type",
        page("quick_answer_preset", { text = _("Quick Answer") }, {
            "quick_answer_default", "quick_preset_nudge_mode", "quick_preset_model_mode", "quick_preset_behavior",
            "quick_preset_reasoning_off", "quick_preset_web_off", "quick_preset_tools_off",
            "quick_preset_skip_domain", "quick_preset_skip_background",
        }),
        page("reasoning_submenu", { text = _("Reasoning") }, { "reasoning_stance", "reasoning_per_model" }),
        page("web_search_submenu", { text = _("Web Search") }, { "enable_web_search", "web_search_effort" }),
        page("text_search_submenu", { text = _("Text Search") }, {
            "enable_book_tools", "action_sources", "text_along", "tool_lookup_effort", "tool_whole_text",
        }),
        "spoiler_free_chat",
        page("surrounding_context", { text = _("Surrounding Context") }, {
            "highlight_context_mode", "highlight_context_direction", "highlight_context_paragraphs",
            "highlight_context_chars", "spoiler_context_limit",
        }),
        "temperature",
    }),
    page("answer_windows", { text = _("Answer Windows"), emoji = "💬" }, {
        "render_markdown", "chat_window_size",
        page("text_and_fonts", { text = _("Text & Fonts") }, { "render_math", "rtl_font", "strip_markdown_in_text_mode" }),
        "show_quote",
        page("streaming_settings", { text = _("Streaming") }, {
            "enable_streaming", "stream_auto_scroll", "stream_keep_read_position", "stream_page_scroll",
            "stream_markdown", "large_stream_dialog",
        }),
        page("background_tasks_settings", { text = _("Background Tasks") }, {
            "background_ready_picture", "background_ready_xray", "background_ready_artifact", "background_ready_chat",
        }),
        page("links_under_answers", { text = _("Links Under Answers") }, {
            "show_reasoning_indicator", "show_web_search_indicator", "show_book_tools_indicator",
        }),
        "chat_exchange_page_breaks", "scroll_to_last_message",
    }),
    page("highlight_settings", { text = _("Text Selection"), emoji = "\u{1F446}" }, {
        "dictionary_bypass", "highlight_bypass", "koreader_long_press",
        page("select_from_page_settings", { text = _("Select from Page Image"), quick = { { "picture_model" } } }, {
            "page_hold", "picture_model",
        }),
        "short_selection_words", door("xray_selection_intercept"), "skip_margin_text",
        page("window_selection", { text = _("Text Selection in Windows") }, {
            "selection_menu_actions", "window_selection_context", "enhance_text_selection",
        }),
    }),
    page("dictionary_settings", {
        text = _("Dictionary"), emoji = "📔",
        quick = {
            { "dictionary_language" },
            { "dictionary_bypass", "short_selection_words", "dictionary_in_popup" },
            { "dictionary_context_mode", "auto_note_actions" },
        },
    }, {
        "dictionary_language", door("dictionary_bypass"), door("short_selection_words"),
        "dictionary_context_mode", "dictionary_context_chars",
        page("dictionary_answer", { text = _("Answer Display"), quick_text = _("Dictionary") }, {
            "dictionary_show_excerpt", "dictionary_enable_streaming", "dictionary_text_mode",
        }),
        page("dictionary_koreader", { text = _("KOReader's Dictionary") }, {
            "dictionary_in_popup", "dict_popup_headword", "dict_popup_name", "dict_popup_row", door("dict_popup_buttons"),
        }),
        page("dictionary_saving", { text = _("Notes & Saving"), quick_text = _("Dictionary") }, {
            door("auto_note_actions"), door("show_note_in_dictionary"), "dict_selection_saves_note",
            "dict_note_headword", "dictionary_note_content", "dictionary_copy_content",
            "dictionary_disable_auto_save", "dictionary_bypass_vocab_add",
        }),
    }),
    page("translate_settings", {
        text = _("Translate"), emoji = Constants.SIGNS.translate,
        quick = {
            { "translate_engine", "translation_language" },
            { "translate_takeover_koreader", "translate_use_context", "translate_auto_note" },
        },
    }, {
        "translate_engine", "translation_language", "translate_takeover_koreader", "translate_use_context",
        page("translate_answer", { text = _("Answer Display"), quick_text = _("Translate") }, {
            "translate_enable_streaming", "translate_hide_highlight_mode", "translate_long_highlight_threshold",
            "translate_hide_full_page",
        }),
        page("translate_saving", { text = _("Notes & Saving"), quick_text = _("Translate") }, {
            "translate_auto_note", "translate_note_content", "translate_copy_content", "translate_disable_auto_save",
        }),
    }),
    page("minimal_popup_settings", {
        text = _("Minimal Popup"), emoji = "💭",
        quick = { { "minimal_popup_mode", "minimal_popup_style", "minimal_popup_font_size", "minimal_popup_actions",
            "dictionary_in_popup" } },
    }, {
        "minimal_popup_mode", "minimal_popup_style", "minimal_popup_font_size", "minimal_popup_actions",
        door("kept_answer_popup"), door("dictionary_in_popup"), "dict_popup_buttons",
    }),
    page("xray_settings_menu", {
        text = _("X-Ray"), emoji = "\u{1FAAA}", window = "koassistant.books.xray_settings",
    }, {
        "xray_auto_update", door("spoiler_free_chat"),
        page("xray_new", { text = _("New X-Rays") }, {
            "xray_default_preset_picker", "xray_default_categories_picker", "xray_default_depth_picker", door("default_type"),
        }),
        page("xray_building", { text = _("Building & Updates") }, {
            "xray_ladder_chapter_snap", "xray_versions_kept", "xray_auto_notify", "xray_auto_cooldown",
        }),
        page("xray_marks_and_cards", { text = _("Underlined Names & Cards") }, {
            "passive_marking", "xray_marking_families", "xray_marking_tap", "xray_selection_intercept",
            "upcoming_entities", LINE, "exact_hits", "xray_card_length", "xray_card_connections", "xray_card_names",
        }),
        page("xray_lists", { text = _("Lists & Entry Pages") }, {
            "xray_button_opens", "xray_entry_lists", "xray_carried_entries_picker", "xray_appearances_rows",
            "xray_entry_buttons", "xray_entry_connections",
        }),
    }),
    page("image_generation_submenu", { text = _("Images"), emoji = "\u{1F5BC}\u{FE0F}" }, {
        "image_gen_provider", "image_gen_model", "image_gen_style", "image_gen_layout", "image_gen_shape", "image_gen_detail",
        page("image_prompt", { text = _("Image Prompt") }, {
            "image_gen_writer", "image_gen_words_writer", "image_gen_writer_model",
            "image_gen_frame_identity", "image_gen_frame_context", "image_gen_prompt_template",
        }),
        door("gemini_safety"), "generated_images_browser",
    }),

    -- ── The reader's books and data, the menus, the plugin itself ───────────
    page("reading_and_library", { text = _("Reading & Library"), emoji = "📖" }, {
        page("chapter_quiz_menu", {
            name = _("Chapter Quiz"),
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                return T(_("Chapter Quiz: %1"), f.enable_chapter_quiz == true and _("On") or _("Off"))
            end,
        }, {
            "enable_chapter_quiz", "quiz_chapter_depth", "quiz_min_chapter_pages", "quiz_min_chapter_time",
            "quiz_question_count", "quiz_difficulty", "quiz_mc_enabled", "quiz_short_answer_enabled", "quiz_essay_enabled",
        }),
        "recap_reminder", "enable_end_of_book_suggestion",
        door("enable_library_scanning"), "library_scan_folders_reading", "folder_settings",
    }),
    page("saving_and_exporting", { text = _("Saving & Exporting"), emoji = "\u{1F516}", quick_text = _("Chats") }, {
        "auto_save", "continue_last_chat", "auto_note_actions", "kept_answer_popup",
        page("content_format", { text = _("Content Format"), quick_text = _("Chats") }, {
            "export_style", "copy_content", "note_content", "export_content", "history_copy_content",
        }),
        "export_save_directory", "export_book_to_book_folder",
        page("notebooks", { text = _("Notebook") }, {
            "notebook_content_format", "notebook_viewer", "notebook_save_location_dropdown",
        }),
        page("anki_file", { text = _("File for Anki") }, { "anki_export_actions", "anki_columns", "anki_export_all" }),
    }),
    -- (🌍 as on the panels' Language tile; 🌐 is the web search's)
    page("ai_language_settings", { text = _("Language"), emoji = "🌍" }, {
        "interaction_languages", "primary_language", "additional_languages",
        door("translation_language"), door("dictionary_language"),
        "answer_in_book_language", "book_text_language", "plugin_ui_language",
    }),
    page("privacy_data", { text = _("Privacy & Data"), emoji = "🔒" }, {
        "privacy_preset", LINE,
        "enable_book_text_extraction", "enable_highlights_sharing", "enable_annotations_sharing", "enable_notebook_sharing",
        "enable_basic_stats", "enable_advanced_stats", "enable_library_scanning", "nearby_text_sharing", "book_info_in_chat",
        page("trusted_column", {
            text = _("Trusted Providers"),
            help_text = _("The providers you trust, and the value of each kind of data for requests that go to them. Allow by default: nothing is asked. Ask or Never here applies to trusted providers only; every other provider follows the rows under Privacy & Data."),
        }, {
            "trusted_providers", LINE,
            "trusted_book_text", "trusted_highlights", "trusted_annotations", "trusted_notebook",
            "trusted_position", "trusted_habits", "trusted_book_list", "trusted_nearby_text",
        }),
        page("text_extraction", { text = _("Text Extraction") }, {
            "max_book_text_chars", "max_pdf_pages", "suppress_truncation_warning", "suppress_large_extraction_warning",
        }),
        door("what_to_sync"), "privacy_per_book_tip",
    }),
    page("actions_and_prompts", { text = _("Actions & Prompts"), emoji = "🔧" }, {
        "manage_actions", "manage_behaviors", "manage_domains",
    }),
    -- Which buttons show where; what a touch DOES stands with its feature
    page("menus_and_buttons", { text = _("Menus & Buttons"), emoji = "🔌" }, {
        page("highlight_menu", { text = _("Highlight Menu") }, {
            "highlight_menu_actions", "show_quick_actions_in_highlight", "show_koa_suffix_in_highlight",
        }),
        page("dictionary_window", { text = _("Dictionary Window") }, {
            "dictionary_popup_actions", "enable_dictionary_hook", "show_note_in_dictionary", "show_koa_suffix_in_dictionary",
        }),
        page("input_window", { text = _("Chat/Action Window") }, {
            "input_dialog_actions", "toolbar_buttons", "show_artifacts_in_input", "show_group_in_input",
        }),
        page("file_browser", { text = _("File Browser") }, {
            "file_browser_actions", "show_in_file_browser", "show_folder_buttons_in_file_browser",
            "notebook_button_require_existing", "show_koa_suffix_in_file_browser",
        }),
        "all_panels",
        page("window_buttons", { text = _("Window Buttons") }, {
            "chat_window_buttons", "result_window_buttons", "translate_window_buttons", "image_window_buttons",
            door("dict_popup_buttons"), "window_button_rows", "window_button_icons",
        }),
        page("emoji_settings", { text = _("Emoji & Icons") }, {
            "emoji_font", "enable_emoji_icons", "enable_emoji_panel_icons", "enable_data_access_indicators",
            door("window_button_icons"),
        }),
        "gestures_screen",
    }),
    "setup_wizard",
    page("backup_and_reset", { text = _("Backup, Sync & Reset"), emoji = "💾" }, {
        "create_backup", "restore_backup", "manage_backups", "auto_backup", "backup_to_cloud",
        page("device_sync", { text = _("Sync Between Devices") }, { "cloud_folder", "what_to_sync", "sync_now", "cloud_sync_auto" }),
        page("data_indexes", { text = _("Data Indexes") }, {
            "validate_indexes", "rebuild_indexes", "index_scan_folders", "index_rebuild_on_start",
        }),
        page("reset_settings", { text = _("Reset Settings...") }, {
            "quick_reset_settings", "quick_reset_actions", "quick_reset_fresh_start", "custom_reset", "clear_chat_history",
        }),
    }),
    page("advanced", { text = _("Advanced"), emoji = "⚙️" }, {
        page("debug_settings", { text = _("Debug") }, {
            "debug", "show_debug_in_chat", "debug_display_level", "debug_truncate_content", "tool_workflow_diagnostics",
        }),
        "show_in_gesture_menu", "stream_poll_interval", "stream_display_interval",
        "repair_right_to_left", "story_guide_import", "setup_wizard_dev",
    }),
    page("about_and_updates", { text = _("About & Updates"), emoji = Constants.SIGNS.info }, {
        "about", "auto_check_updates", "check_updates",
    }),
}

--- The menu, made of the schema's rows.
-- @param rows the schema's own list: rows, and groups of rows ({ items = … })
-- @return table
--   open, settings  lists of rows and pages, a page with its rows in `items`. A row is
--            the schema's own table; a door is a copy of it with `door = true`
--   by_id    every row and every page by its id
--   above    of each: the pages (and the row whose list holds it) on the way to it, the
--            outermost first; nil = it has no place of its own
--   holder   of a setting that a row stands for together with others: that row
function SettingsOrder.lay(rows)
    local by_id, above, holder = {}, {}, {}
    local function index(list)
        for _idx, item in ipairs(list) do
            if item.id then
                assert(not by_id[item.id], "two rows have the id " .. item.id)
                by_id[item.id] = item
                for _i, part in ipairs(item.of or {}) do holder[part] = item end
            else
                index(item.items)
            end
        end
    end
    index(rows)
    local function known(id) return by_id[id] or error("the settings have no row " .. tostring(id)) end
    local function under(way, item)
        local longer = {}
        for i, one in ipairs(way) do longer[i] = one end
        longer[#longer + 1] = item
        return longer
    end
    for _id, item in pairs(by_id) do
        if item.foot then
            item.foot_rows = {}
            for i, id in ipairs(item.foot) do item.foot_rows[i] = known(id) end
        end
    end
    local function lay(list, way)
        local out = {}
        for _idx, entry in ipairs(list) do
            local item
            if entry == LINE then
                out[#out].separator = true
            elseif type(entry) == "string" then
                item = known(entry)
                above[entry] = way
                for _i, row in ipairs(item.foot_rows or {}) do above[row.id] = under(way, item) end
            else
                item = {}
                for k, v in pairs(entry.door and known(entry.door) or entry) do item[k] = v end
                if entry.door then
                    item.door = true
                else
                    by_id[item.id], above[item.id] = item, way
                    item.rows, item.items = nil, lay(entry.rows, under(way, item))
                end
            end
            out[#out + 1] = item
        end
        return out
    end
    return {
        open = lay(SettingsOrder.OPEN, {}), settings = lay(SettingsOrder.SETTINGS, {}),
        by_id = by_id, above = above, holder = holder,
    }
end

return SettingsOrder
