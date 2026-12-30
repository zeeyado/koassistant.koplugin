--[[
    koassistant/storage/storage_registry.lua

    SINGLE SOURCE OF TRUTH for every file, directory, and settings key the
    KOAssistant plugin owns on disk. Track 33 (docs/storage_lifecycle_plan.md).

    Before this module, the inventory was tracked by three disjoint
    hand-maintained lists (`USER_FILES`/`USER_DIRS` in koassistant/storage/update_checker.lua,
    `KOASSISTANT_SIDECAR_FILES` in main.lua, and hardcoded copy lists in
    koassistant/storage/backup_manager.lua) plus several managers in none of them. This
    registry replaces them: update-preservation, backup, reset, and (future)
    in-plugin wipe all derive from one declarative table.

    NOTE: KOReader's `deletePluginSettings` plugin hook (issue #77) was evaluated
    and DROPPED — its synchronous, no-preview/no-confirm teardown is weaker than
    the plugin's own backup/reset/wipe. KOReader only deletes the plugin *folder*;
    the plugin owns its complete data-delete lifecycle in-app. The `uninstall`
    field below is retained as declarative teardown metadata for that in-plugin wipe.

    NO file merging — files stay where they are. The registry only *describes*
    them. Paths are resolved lazily (DataStorage) so this module is pure data at
    load time and unit-testable without heavy mocking.

    Phase 1 (this commit) wires `updateFiles()/updateDirs()/sidecarFiles()` into
    the update checker + main.lua and adds a coverage-guard test. The remaining
    accessors (backup/reset/wipe/uninstall enumeration) are declared here and
    consumed in later phases.

    ── Entry fields ───────────────────────────────────────────────────────────
      id            unique string id
      label         user-facing name (for previews / README)
      location      settings_dir | settings_subkey | global_key | sidecar_file
                    | sidecar_dockey | plugin_file | plugin_dir | data_dir
      ref           filename / key name / dir name (string), OR a function
                    returning a list of keys (for dockey groups)
      category      credentials | config | assets | conversations | artifacts
                    | notebooks | exports | backups | index | internal
      backup        true | false   (does createBackup() include it)
      kind          with `backup`: which row of the backup and restore windows it
                    is part of (one of Registry.KINDS)
      rebuildable   true for indexes (derivable from on-disk data; safe to clear)
      reset_in      list of presets that FORCE-clear it by default
                    (subset of: "fresh_start", "wipe_all")
      opt_in_reset  true if it appears as an opt-in checkbox in reset/wipe UI
      update_preserve  true if performUpdate() must carry it across (USER_FILES role)
      uninstall     teardown disposition for the in-plugin complete-wipe:
                    true = part of the plugin's global footprint (removed by a full
                    wipe); false = preserved (backups/exports/default vault)
      index_key     for sidecar items: the global index listing which books have it
      legacy        true for migrated-away names (clean but never create)
      notes         freeform

    See docs/storage_lifecycle_plan.md "Deletion semantics" for the full matrix.
]]

local Registry = {}

-- Storage roots resolved lazily AT CALL TIME (require, not a captured upvalue) so
-- the registry never holds a stale DataStorage reference — robust to module
-- load-order and any test that re-mocks `datastorage`.
local function settingsDir() return require("datastorage"):getSettingsDir() end
local function dataDir() return require("datastorage"):getDataDir() end

-- G_reader_settings keys we own that are NOT koassistant_-prefixed. The
-- coverage-guard test consults this so it knows these are deliberate, not drift.
Registry.UNPREFIXED_GLOBAL_KEYS = {
    "chat_storage_version",
    "chat_migration_in_progress",
}

-- Settings sub-key categories (inside koassistant_settings.lua). Used by the
-- reset engine (Phase 2): "config" = every sub-key NOT listed here (the plain
-- feature toggles + action menus/ordering/edits). These four buckets are the
-- non-config sub-keys, each with a different reset disposition. This replaces the
-- hardcoded preserve list in main.lua `_resetFeatureSettingsInternal`.
--
-- Reset disposition by bucket (decided 2026-06-19; Fresh Start = clean-slate):
--   credentials  preserved by Reset Settings + Fresh Start; cleared on wipe/uninstall
--   assets       user-authored customizations. Preserved by Reset Settings;
--                WIPED by Fresh Start (clean-slate); cleared on wipe/uninstall
--   languages    personal language setup. Preserved by Reset Settings + Fresh Start
--                (worth keeping across a fresh start); cleared on wipe/uninstall
--   preferences  selections/gestures/fonts. Preserved by Reset Settings;
--                RESET by Fresh Start
--   internal     migration/version flags. Preserved by Reset Settings + Fresh Start
--                (track data state — clearing risks re-migration); cleared on
--                wipe/uninstall — EXCEPT setup_wizard_completed, which Fresh Start
--                clears before offering the welcome chain (B519).
Registry.SETTINGS_SUBKEYS = {
    -- api_key_selected holds masked fingerprints (never keys) but is meaningless
    -- without the keys it points at, so it lives and dies with them.
    credentials = { "api_keys", "api_key_selected", "openai_codex_oauth" },
    assets = {
        "custom_actions", "custom_prompts",                 -- top-level (see TOPLEVEL_SUBKEYS)
        "custom_behaviors", "custom_domains",
        "custom_providers", "custom_models", "provider_default_models",
        "model_explicit",                                   -- which providers have a deliberate model pick
        "tier_overrides",                                   -- tier GUI placements (docs/tier_gui_plan.md)
        "global_tier_models",                               -- global tier pins (tier GUI phase 2)
        "ollama_endpoints",                                 -- Ollama server list + active pick (the row Server of its page)
        "ollama_live_models",                               -- cached /api/tags list for the active server (safe to lose; refetched)
        "panels",                                           -- what stands on which panel: { { id, tiles, seen, left }, ... }, one for each panel the reader has arranged (B501, koassistant/ui/panel_store.lua)
    },
    languages = {
        "translation_language", "dictionary_language",
        "interaction_languages", "additional_languages", "primary_language",
    },
    preferences = {
        "selected_behavior", "selected_domain", "trusted_providers",
        "work_type",                -- what every text is unless it, its group or its folder says otherwise (nil until the reader picks one; koassistant/books/work_type.lua, B973)
        "own_work_types",           -- the words the reader typed as a Type, newest first (plain words)
        "gesture_actions", "markdown_font_size", "export_custom_path",
        "session_chips", "_dismissed_session_chips",
        "_dismissed_gesture_actions",                        -- top-level (see TOPLEVEL_SUBKEYS): the gesture defaults the reader removed (B581)
        "minimal_popup_actions",
        "picture_popup_actions",    -- the same for the actions made for a picture of the page (nil = Read as Text; B1098)
        "action_sources",           -- what a tap on a passage's action takes of the book, for all books: { [action's key] = value } (a table, never none; B202, koassistant/ui/kept_source.lua)
        "auto_note_actions",        -- the actions whose answers are saved as a note automatically (none unless ticked; B722)
        "anki_export_actions",      -- the actions whose saved answers go into a book's file for Anki (nil = the defaults; B722)
        "selection_menu_actions",   -- the actions offered as rows of a selection's menu inside a window (nil = the Minimal Popup's list; B824)
        "selection_menu_order",     -- the reader's own order for that menu's rows while the list still follows the Minimal Popup's (rows moved, none added or removed; B858)
        "selection_menu_follows",   -- what that menu follows while it has no list of its own: "highlight" = the highlight menu's actions in its order (nil = the Minimal Popup's; B904)
        "selection_menu_chat",      -- that menu's row "Chat/Action": false = off (on unless switched off; its own switch, so the list's follow state is untouched)
        "anki_columns",             -- that file's columns as the reader set them up: { { id, name, on }, ... } in file order (nil = as shipped; B789)
        "anki_column_names",        -- the setting before the list: the first three names, "a, b, c"; read while no list is stored, removed at the list's first change
        "ollama_num_ctx",           -- ollama context-window cap (the row Context Window of its page; nil = the server decides)
        "xray_default_categories",  -- global default for new X-Rays' category groups (presets v0.21)
        "xray_default_depth",       -- global default for new X-Rays' depth rung (light/standard/deep; nil = standard)
        "xray_default_type",        -- the type of new X-Rays as it was set before texts had a Type (B337c): read until a Type is picked for all books, then "auto"; never written otherwise
        "xray_entry_buttons",       -- the buttons on an X-Ray entry's page, in the reader's order (nil = as shipped; B943)
        "chat_window_buttons",      -- the chat window's row of buttons, in the reader's order (anything but a list = as shipped; B744)
        "result_window_buttons",    -- a saved result's row of buttons, in the reader's order (anything but a list = as shipped; B744)
        "translate_window_buttons", -- the translate window's row of buttons, the same way
        "image_window_buttons",     -- the row under a generated image on the whole screen, the same way (B881)
        "image_gallery_order",      -- the order of the Generated Images: "book" = as in the book, anything else = newest first (B881)
        "dict_popup_buttons",       -- the buttons under an entry of KOReader's dictionary in the Minimal Popup, the same way (B1009)
        "xray_carried_entries",     -- where carried entries are listed (categories/list; nil = categories; #116, B393)
        "xray_default_status",      -- global default for new X-Rays' status block (on/off; nil = on; B271)
        "run_recent_models",        -- the hold menu's recent "More models…" picks (B345; newest first)
        "library_recent_folders",   -- folders added on the fly for a library run (newest first, five; never scan folders of their own)
        "favorite_models",          -- favorite models (B345): the long-press menus' first model spots; ♥ in pickers
        "rtl_font",                 -- the font of right-to-left text in the Markdown view (nil = Noto Naskh Arabic, a family KOReader knows, false = none; B558)
    },
    internal = {
        -- The counters the ids of own behaviors and domains came from until
        -- v0.27 (Constants.newId since): read by nothing, kept for an older
        -- version, which counts on from them
        "custom_behavior_next_id", "custom_domain_next_id",
        "languages_migrated", "behavior_migrated",
        "_reasoning_v2_migrated",
        "_xray_auto_v2_migrated",
        "_xray_auto_legacy_optin",  -- one-way legacy grant (old master=true users' per-book
                                    -- boolean opt-ins key on it); can NEVER be re-derived
        "_tools_posture_migrated", "_tools_binary_migrated",
        "_session_chips_migrated", "_session_chips_scope_v2",
        "_session_chips_attach_v1", "_session_chips_quick_v1",
        "_highlight_context_migrated", "_web_search_effort_migrated",
        "_dict_bypass_default_migrated",
        "_session_chips_registry_v1", "_model_switch_notice",
        "_quiz_chapter_level_reset", "_language_prompt_shown",
        "_last_auto_index_rebuild",  -- the once-a-day auto-rebuild gate (B476 note: a reset dropped it)
        "_qs_layout_v2",
        "_minimal_popup_prev_mode",  -- QS tile ON/OFF toggle: which on-state to restore (main.lua)
        "_image_gen_action_v1",  -- old Show-Generate-Image toggle → action dismissal seed (migrations.lua)
        "_highlight_buttons_in_list_v1",  -- the switches of Chat/Action and Add to Notebook moved into the highlight menu's list (B1037, migrations.lua)
        "_panels_migrated",  -- the lists of what stands on Quick Settings and Quick Actions became one list for each panel (B501, migrations.lua)
        "_dictionary_action_migrated",  -- the reader's actions that open in a dictionary window got the mark of a dictionary action (B687, migrations.lua)
        "_builtin_edits_tidied",  -- what a built-in action's old Save kept of its shipped values is gone (B571, migrations.lua)
        "_background_note_migrated",  -- the reader's actions got written down whether they send the Background note (B1181, migrations.lua)
        "_highlight_menu_order_migrated",  -- a stored highlight menu nobody had changed got its new order (B1199, migrations.lua)
        "_kimi_region_migrated", -- pre-split kimi keys stamped kimi_region="china" (migrations.lua)
        "setup_wizard_completed",                            -- top-level (see TOPLEVEL_SUBKEYS)
        -- Setup Wizard v2 (koassistant/ui/setup_wizard.lua, 2026-08-11; inert
        -- until the release flip). The two _wizard_*_install/_writes records
        -- track what the wizard wrote into KOREADER-OWNED state (font file +
        -- font_ui_fallbacks entry, gesture assignments) so uninstall/full
        -- reset can undo precisely — the "full reset actually resets" audit
        -- reads these; do not clear them while the installed state remains.
        "_wizard_pretend_unconfigured", "_wizard_gesture_writes",
        -- (written before v0.27 alone: the wizard installed the emoji font then, B1196)
        "_wizard_font_install", "_wizard_font_pending_confirm", "_wizard_resume", "_emoji_font_offered",
        "_wizard_version",  -- the plugin version whose setup or update check ran (SetupWizard.face; 2026-10-19)
        "_wizard_new_install",  -- a new install whose welcome has not run to its end (main.lua's seed, SetupWizard.faceFor; B1063)
        "_privacy_ask_migrated",   -- the sharing switches reset to Ask (B395 slice 2, migrations.lua)
        "_privacy_notice_pending", -- the one-time notice of that reset, cleared when shown (data_access.lua)
        "_privacy_decided",        -- a privacy preset was picked or Ask kept: the Setup Wizard's privacy probe (main.lua applyPrivacyPreset, setup_wizard.lua stepPrivacy)
        "_picture_notice_seen",    -- the reader was told once what a picture of a page shows, before the first one went out (data_access.lua pictureNotice, B085)
        "_selection_menu_decided", -- the Setup Wizard's question about the selection menu in KOReader's own windows was answered (setup_wizard.lua stepSelection, B795)
        "_hold_hints",             -- how many notices have said that a button has more on its long press: the first three do (window_buttons.lua withHoldHint, B1055)
        "_dictionary_popup_decided", -- the Setup Wizard's question about KOReader's dictionary in the Minimal Popup was answered (setup_wizard.lua stepDictionary, B1009)
        "_panels_decided", -- the Setup Wizard's question about Quick Settings' new tiles was answered (setup_wizard.lua stepPanels, B501)
        "_stream_autoscroll_off_migrated",  -- a stored "on" of Auto-scroll Streaming cleared once for the new default, off (B752, migrations.lua)
        "_minimal_popup_always_migrated",  -- a stored When it fits of the Minimal Popup's view cleared once for the new default, Always (B809, migrations.lua)
        "_highlight_context_sentence_migrated",  -- a stored None of Surrounding Context cleared once for the new default, Sentence (B876, migrations.lua)
        "_koa_mark_same_name_migrated",  -- a stored "every button" of the (KOA) mark cleared once for the new default, only names KOReader has too (migrations.lua)
        "_old_text_limits_migrated",  -- a limit on a book's text stored as an earlier release's default cleared once for today's (B1058, migrations.lua)
        "_minimal_popup_simplify_migrated",  -- Simplify joined, once, a list of the Minimal Popup's actions stored before it existed (B301, migrations.lua)
        "_text_search_on_migrated",  -- a stored "off" of Text Search cleared once: it is on by default now (B1073, migrations.lua)
        "_emojis_on_migrated",  -- the emojis are on by default now: a reader who had set one of the three switches keeps all three as they were (B1196, migrations.lua)
    },
}

-- Sub-keys that live at the TOP LEVEL of koassistant_settings.lua (siblings of
-- the `features` table), not inside features.*. `applyDefaults` only rebuilds the
-- `features` table, so these are excluded from its preserve list and handled by
-- their own delSetting() resets.
Registry.TOPLEVEL_SUBKEYS = {
    custom_actions = true,
    custom_prompts = true,
    setup_wizard_completed = true,
    _dismissed_gesture_actions = true,
}

-- ── What a setting is to a backup ────────────────────────────────────────────
-- A restore asks of every key of koassistant_settings.lua what it is (kindOf)
-- and, in Merge mode, how it is joined with the one that is here
-- (Registry.JOIN). A key named nowhere below is one of the reader's settings,
-- so a new setting travels by itself. A new one gets its line here when it
-- names actions, is about this device alone, is asked only once, or holds
-- things the reader adds one by one.

local function setOf(...)
    local set = {}
    for _idx, list in ipairs({ ... }) do
        for _idx2, key in ipairs(list) do set[key] = true end
    end
    return set
end

-- Which actions there are, what the reader changed about them, where they stand
-- (every key beside `features` is of this kind but the ones kindOf names)
local ACTION_KEYS = setOf{
    "panels", "gesture_actions", "action_sources",
    "minimal_popup_actions", "picture_popup_actions", "auto_note_actions", "anki_export_actions",
    "selection_menu_actions", "selection_menu_order", "selection_menu_follows", "selection_menu_chat",
    "highlight_bypass_action", "dictionary_bypass_action",
}

local CONTENT_KEYS = setOf{ "custom_domains", "custom_behaviors" }

-- What fits one device: its folders and its text sizes
local DEVICE_KEYS = setOf{
    "library_scan_folders", "index_scan_folders", "library_recent_folders",
    "notebook_save_location", "notebook_custom_path", "export_save_directory", "export_custom_path",
    "markdown_font_size", "minimal_popup_font_size", "chat_window_size",
}

-- Asked or told once: an answer that came with a backup spares the question
local ANSWER_KEYS = setOf{
    "_privacy_decided", "_privacy_notice_pending", "_picture_notice_seen",
    "_selection_menu_decided", "_dictionary_popup_decided", "_panels_decided", "_language_prompt_shown",
    "_hold_hints", "_xray_auto_legacy_optin", "_wizard_version", "setup_wizard_completed",
}

-- Never taken from a backup, beside the plugin's own marks: what this device sends
-- to a cloud by itself is asked for on this device
local STAYS = setOf(Registry.SETTINGS_SUBKEYS.internal, { "cloud_sync_auto", "backup_to_cloud" })

--- The setting that says which of a provider's sites a key is for: a key works
--- at its own alone, so it goes where the key goes.
Registry.KEY_REGIONS = {
    kimi_region = "kimi", zai_region = "zai", qwen_region = "qwen", bedrock_region = "bedrock",
}

local CREDENTIAL_KEYS = setOf(Registry.SETTINGS_SUBKEYS.credentials)

--- What a reader can pick in a backup and in a restore, in the order of the
--- windows (their names: BackupManager:labelOf).
---   settings  the plugin's settings, configuration.lua and custom_models.lua
---   actions   own and changed actions, custom_actions.lua, the menus and panels
---   content   domains and behaviors, made in the app and as files
---   books     the groups, and what a book, a folder or a group holds of settings
---   chats     every chat
---   results   X-Rays, other saved results, pinned answers, corrected names
---   notebooks the books' notebooks
---   api_keys  the keys, the subscription sign-in and apikeys.lua
Registry.KINDS = { "settings", "actions", "content", "books", "chats", "results", "notebooks", "api_keys" }

--- What a key of the settings file is to a backup.
--- @param key string
--- @param top boolean it stands beside `features`, not in it
--- @return string what the reader picks: "settings", "actions", "content"
---   (domains and behaviors), "api_keys"; or "region" (of a key), "device" (this
---   device's own), "answer" (asked once), "stays" (never taken, never cleared)
function Registry.kindOf(key, top)
    if ANSWER_KEYS[key] then return "answer" end
    if STAYS[key] then return "stays" end
    -- (what begins so is a mark of the plugin's own, or of a run that is on its way)
    if key:sub(1, 1) == "_" and key:sub(1, 11) ~= "_dismissed_" then return "stays" end
    if top then return (key == "provider" or key == "model") and "settings" or "actions" end
    if CREDENTIAL_KEYS[key] then return "api_keys" end
    if Registry.KEY_REGIONS[key] then return "region" end
    if DEVICE_KEYS[key] then return "device" end
    if CONTENT_KEYS[key] then return "content" end
    if ACTION_KEYS[key] then return "actions" end
    return "settings"
end

--- How Merge joins a setting both sides hold (koassistant/storage/settings_join.lua).
--- One that is not here is the backup's.
---   things  a list of what the reader made, each with an `id`
---   each    a table by provider, by tier or by action
---   list    a list: the backup's order, then what only this device has. With a
---           `_dismissed_<key>` beside it, what was taken out there stays out
---   lists   a table of such lists
---   keys    the keys of each provider, both sides'
---   parts   a table with such lists and tables in it, beside single values
---   panels  koassistant/ui/panel_store.lua's records
Registry.JOIN = {
    custom_domains = "things", custom_behaviors = "things",
    custom_providers = "things", custom_actions = "things",
    builtin_action_overrides = "each", disabled_actions = "each",
    gesture_actions = "each", action_sources = "each",
    api_keys = "keys", api_key_selected = "each",
    provider_default_models = "each", model_explicit = "each",
    tier_overrides = "each", global_tier_models = "each",
    custom_models = "lists",
    favorite_models = "list", own_work_types = "list",
    minimal_popup_actions = "list", picture_popup_actions = "list",
    auto_note_actions = "list", anki_export_actions = "list",
    selection_menu_actions = "list", selection_menu_order = "list",
    session_chips = "list", _dismissed_session_chips = "list",
    ollama_endpoints = "parts", reasoning_prefs = "parts",
    panels = "panels",
}

--- What a book's own settings file holds about files beside the book, which a
--- backup does not carry: neither taken nor cleared by a restore.
Registry.BOOK_KEYS_STAY = setOf{
    "koassistant_notebook_ref", "koassistant_written_notes",
    "koassistant_story_guide", "koassistant_last_opened",
}

-- ── The inventory ────────────────────────────────────────────────────────────
Registry.entries = {
    --========================= Settings-dir files =============================
    {
        id = "settings", label = "Settings & customizations",
        location = "settings_dir", ref = "koassistant_settings.lua",
        category = "config", backup = true, kind = "settings",
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Container file. In-place resets edit its sub-keys (see SETTINGS_SUBKEYS); it is only *deleted* on wipe/uninstall.",
    },
    {
        id = "general_chats", label = "General chats",
        location = "settings_dir", ref = "koassistant_general_chats.lua",
        category = "conversations", backup = true, kind = "chats",
        reset_in = { "wipe_all" }, opt_in_reset = true, uninstall = true,
    },
    {
        id = "library_chats", label = "Library chats",
        location = "settings_dir", ref = "koassistant_library_chats.lua",
        category = "conversations", backup = true, kind = "chats",
        reset_in = { "wipe_all" }, opt_in_reset = true, uninstall = true,
    },
    {
        id = "last_opened", label = "Last-opened chat pointer",
        location = "settings_dir", ref = "koassistant_last_opened.lua",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "model_caps_cache", label = "Model capability cache",
        location = "settings_dir", ref = "koassistant_model_caps.lua",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Machine-owned cache of provider-reported model metadata (OpenRouter supported_parameters). Safe to delete; re-fetched on demand.",
    },
    {
        id = "book_details", label = "Book details cache",
        location = "settings_dir", ref = "koassistant_book_details.lua",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "What the books on this device say of themselves (B105; koassistant/books/book_details.lua): books = { [path] = { time, size, series, index, authors, keywords } }, written once a group is made of a series, an author or a keyword. Machine-owned; safe to delete: the books are read once more.",
    },
    {
        id = "pinned_general", label = "Pinned (general)",
        location = "settings_dir", ref = "koassistant_pinned_general.lua",
        category = "artifacts", backup = true, kind = "results", merge = "pins",
        reset_in = { "wipe_all" }, opt_in_reset = true, uninstall = true,
    },
    {
        id = "pinned_library", label = "Pinned (library)",
        location = "settings_dir", ref = "koassistant_pinned_library.lua",
        category = "artifacts", backup = true, kind = "results", merge = "pins",
        reset_in = { "wipe_all" }, opt_in_reset = true, uninstall = true,
    },
    {
        id = "book_groups", label = "Groups",
        location = "settings_dir", ref = "koassistant_book_groups.lua",
        category = "artifacts", backup = true, kind = "books", merge = "groups",
        reset_in = { "wipe_all" }, opt_in_reset = true, uninstall = true,
        notes = "User-authored ordered book groups (item 46). NOT an index — never auto-pruned or rebuilt; missing member files stay listed.",
    },
    {
        id = "folder_settings", label = "Folder settings",
        location = "settings_dir", ref = "koassistant_folder_settings.lua",
        category = "artifacts", backup = true, kind = "books", merge = "folders",
        reset_in = { "wipe_all" }, opt_in_reset = true, uninstall = true,
        notes = "The per-book settings a folder holds for the books in it (B108), by the folder's path. Never auto-pruned: a folder that is not there keeps its settings until the reader takes them away.",
    },
    {
        id = "sync_device", label = "Sync between devices",
        location = "settings_dir", ref = "koassistant_sync.lua",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "This device's own (B506; koassistant/storage/book_sync.lua, device()): the cloud folder of its syncs and backups (its account by a fingerprint, never a password), the backups that wait to be uploaded, the codes of its books by path, what was last synced of the general and library chats, and what is synced (B1129; koassistant/storage/sync_choice.lua: which books, which kinds, the two chat stores). Never in a backup: another device picks its own folder and gets what is synced from there, and what was synced is remembered of this one alone.",
    },
    {
        id = "legacy_multi_book_chats", label = "Legacy multi-book chats",
        location = "settings_dir", ref = "koassistant_multi_book_chats.lua",
        category = "conversations", backup = false, legacy = true,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Renamed to koassistant_library_chats.lua on load; clean if stragglers remain.",
    },
    {
        id = "legacy_pinned_multi_book", label = "Legacy multi-book pinned",
        location = "settings_dir", ref = "koassistant_pinned_multi_book.lua",
        category = "artifacts", backup = false, legacy = true,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Renamed to koassistant_pinned_library.lua on load; clean if stragglers remain.",
    },

    --========================= Global keys (G_reader_settings) ================
    {
        id = "chat_index", label = "Chat index",
        location = "global_key", ref = "koassistant_chat_index",
        category = "index", rebuildable = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "notebook_index", label = "Notebook index",
        location = "global_key", ref = "koassistant_notebook_index",
        category = "index", rebuildable = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "artifact_index", label = "Artifact index",
        location = "global_key", ref = "koassistant_artifact_index",
        category = "index", rebuildable = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "pinned_index", label = "Pinned index",
        location = "global_key", ref = "koassistant_pinned_index",
        category = "index", rebuildable = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "sync_waiting", label = "Books changed since their last sync",
        location = "global_key", ref = "koassistant_sync_waiting",
        category = "index", rebuildable = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "{ [path] = true }: what Sync Now's sign counts (koassistant/storage/book_sync.lua, touched). A hint: a sync looks at the books' files themselves.",
    },
    {
        id = "last_update_check", label = "Last successful update-check timestamp",
        location = "global_key", ref = "koassistant_last_update_check",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "artifact_index_version", label = "Artifact index schema version",
        location = "global_key", ref = "koassistant_artifact_index_version",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
    },
    {
        id = "chat_storage_version", label = "Chat storage schema version",
        location = "global_key", ref = "chat_storage_version",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "NOT koassistant_-prefixed (see UNPREFIXED_GLOBAL_KEYS).",
    },
    {
        id = "chat_migration_in_progress", label = "Chat migration lock",
        location = "global_key", ref = "chat_migration_in_progress",
        category = "internal", backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Transient lock; NOT koassistant_-prefixed.",
    },
    {
        id = "legacy_chat_storage_version", label = "Orphan early-build version key",
        location = "global_key", ref = "koassistant_chat_storage_version",
        category = "internal", legacy = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Written by an early 2026 build and never read since; initSettings deletes it when present (storage sweep 2026-09-03).",
    },

    --========================= Sidecar files (per-book .sdr) ==================
    {
        id = "sidecar_notebook", label = "Per-book notebook",
        location = "sidecar_file", ref = "koassistant_notebook.md",
        category = "notebooks", backup = true, kind = "notebooks",
        index_key = "koassistant_notebook_index",
        opt_in_reset = true,
    },
    {
        id = "sidecar_cache", label = "Per-book artifact cache",
        location = "sidecar_file", ref = "koassistant_cache.lua",
        category = "artifacts", backup = true, kind = "results",
        index_key = "koassistant_artifact_index",
        opt_in_reset = true,
        notes = "In a backup as the records the sync between devices carries (book_sync.lua, Parts.results and Parts.ahead), with the pins, the corrected names and the versions built ahead.",
    },
    {
        id = "sidecar_user_aliases", label = "Per-book X-Ray search terms + never-merge pairs",
        location = "sidecar_file", ref = "koassistant_user_aliases.lua",
        category = "artifacts", backup = true, kind = "results",
        index_key = "koassistant_artifact_index",  -- best-effort: shares the artifact sidecar dir; has no dedicated index
        opt_in_reset = true,
    },
    {
        id = "sidecar_pinned", label = "Per-book pinned",
        location = "sidecar_file", ref = "koassistant_pinned.lua",
        category = "artifacts", backup = true, kind = "results",
        index_key = "koassistant_pinned_index",
        opt_in_reset = true,
    },
    {
        id = "sidecar_xray_checkpoints", label = "Per-book X-Ray checkpoints",
        location = "sidecar_file", ref = "koassistant_xray_checkpoints.lua",
        category = "artifacts", backup = true, kind = "results",
        index_key = "koassistant_artifact_index",  -- best-effort: shares the artifact sidecar dir (like user_aliases)
        opt_in_reset = true,
        notes = "Snapshot ring of pre-update X-Ray JSONs (max 5, newest first; a restore with Merge can leave more until the next update); deleted with the X-Ray. Not in the sync: earlier states of an X-Ray that is in it.",
    },
    {
        id = "sidecar_xray_ladder", label = "Per-book X-Ray version ladder",
        location = "sidecar_file", ref = "koassistant_xray_ladder.lua",
        category = "artifacts", backup = true, kind = "results",
        index_key = "koassistant_artifact_index",  -- best-effort: shares the artifact sidecar dir (like user_aliases)
        opt_in_reset = true,
        notes = "Create-ahead prefix versions (rungs, ascending by progress; xray_ecosystem_plan.md §6); promotion source; deleted with the X-Ray.",
    },
    {
        id = "sidecar_story_guide", label = "Per-book imported story guide",
        location = "sidecar_file", ref = "koassistant_story_guide.storyguide",
        category = "artifacts", backup = false,
        index_key = "koassistant_artifact_index",  -- best-effort: shares the artifact sidecar dir (like user_aliases)
        opt_in_reset = true,
        notes = "A BookOrbit story guide the reader imported for this book, as the file was (B840; koassistant/xray/story_guide_import.lua GUIDE_FILE): the source every view of it is made from. Its record (where the guide's chapters end in this copy, which view is shown) is the key koassistant_story_guide in the book's own settings file; its views are the book's live X-Ray and one ladder rung, both with the producer story_guide. Not in a backup, nor what is made from it. All of it leaves with Remove the story guide.",
    },
    {
        id = "sidecar_xray_index", label = "Per-book X-Ray name index",
        location = "sidecar_file", ref = "koassistant_xray_index.lua",
        category = "artifacts", backup = false, rebuildable = true,
        index_key = "koassistant_artifact_index",  -- best-effort: shares the artifact sidecar dir (like user_aliases)
        opt_in_reset = true,
        notes = "Where each X-Ray name form occurs, page by page, per layout (two kept); koassistant_xray_index.lua, xray_marks_freeze_plan.md round 4. Derived from the book text: found again in the background when missing, never backed up. Keyed by name form, so it outlives X-Ray deletes and rebuilds harmlessly.",
    },

    {
        id = "sidecar_sync", label = "Per-book memory of the last sync",
        location = "sidecar_file", ref = "koassistant_sync.lua",
        category = "internal", backup = false, rebuildable = true,
        index_key = "koassistant_artifact_index",  -- best-effort, as for the name index
        opt_in_reset = true,
        notes = "What this device and the cloud folder held of the book at the last sync, as fingerprints (B506; koassistant/storage/book_sync.lua, memoryOf). It counts only for the folder and the device it was written for. Missing, the next sync takes both sides together and deletes nothing.",
    },

    --========================= Plugin per-book files (Track 37, 2026-09-02) ===
    -- Everything the plugin used to keep INSIDE KOReader's metadata.lua (the
    -- Book Settings keys, chats, notebook ref, DOI cache, last-opened stamp,
    -- X-Ray coverage-ask stamp) now lives in these two files in the same .sdr
    -- folder as the other sidecar files. metadata.lua carries NO plugin keys
    -- any more; the migration + straggler nets live in koassistant/storage/book_store.lua.
    {
        id = "sidecar_book_settings", label = "Per-book settings",
        location = "sidecar_file", ref = "koassistant_book_settings.lua",
        category = "config", backup = true, kind = "books",
        opt_in_reset = true,
        notes = "Single key `settings` = { koassistant_book_* (BookSettings.SIDECAR_KEYS; and one koassistant_book_source_<action> for each action a source is kept for: BookSettings.SOURCE_PREFIX) + koassistant_notebook_ref + koassistant_doi + koassistant_first_page (what the file's first page said: DOIResolver.resolveDOI) + koassistant_last_opened + koassistant_written_notes (HighlightNote.RECORD_KEY: which of the book's highlight notes the plugin wrote, by the annotation's creation time) + koassistant_story_guide (StoryGuideImport.RECORD_KEY: an imported story guide's record, B840) + koassistant_picture_looks (ImageGenerator.LOOKS_KEY: how the people of the book's X-Ray look in pictures, in the reader's words, by the entry's name, B883) }. No dedicated index (per-book, small). Backed up as koassistant_book_settings.json.",
    },
    {
        id = "sidecar_chats", label = "Per-book chats",
        location = "sidecar_file", ref = "koassistant_chats.lua",
        category = "conversations", backup = true, kind = "chats",
        index_key = "koassistant_chat_index",
        opt_in_reset = true,
        notes = "Backed up as JSON. Single key `chats` = { [chat_id] = chat }. Was the `koassistant_chats` DocSettings key (metadata.lua) until Track 37.",
    },
    {
        id = "sidecar_chat_pictures", label = "Per-book pictures in chats",
        location = "sidecar_file", ref = "koassistant_chat_pictures.lua",
        category = "conversations", backup = true, kind = "chats",
        index_key = "koassistant_chat_index",
        opt_in_reset = true,
        notes = "The parts of a page and the pictures of an EPUB that a chat about the book was given (B085; koassistant/chat/chat_pictures.lua): { [picture id] = { mime, when, chats, data in base64 } }, 6 MB at most. Whole pages are never here, and nothing of a PDF, DjVu or comic, whose file draws it again. A picture leaves with the last chat that holds it (BookStore.writeChats). In a backup the file is copied as it is; not in the sync.",
    },

    --========================= Plugin-folder files (USER_FILES) ===============
    {
        id = "apikeys", label = "API keys file",
        location = "plugin_file", ref = "apikeys.lua",
        category = "credentials", backup = true, kind = "api_keys",
        update_preserve = true, uninstall = true,
        notes = "Removed by KOReader's folder purge on uninstall.",
    },
    {
        id = "configuration", label = "Configuration file",
        location = "plugin_file", ref = "configuration.lua",
        category = "config", backup = true, kind = "settings",
        update_preserve = true, uninstall = true,
    },
    {
        id = "custom_actions", label = "Custom actions file",
        location = "plugin_file", ref = "custom_actions.lua",
        category = "assets", backup = true, kind = "actions",
        update_preserve = true, uninstall = true,
    },
    {
        id = "custom_models", label = "Custom model definitions file",
        location = "plugin_file", ref = "custom_models.lua",
        category = "assets", backup = true, kind = "settings",
        update_preserve = true, uninstall = true,
        notes = "User overrides for model capabilities/reasoning profiles/constraints (item 19). See custom_models.lua.sample.",
    },

    --========================= Plugin-folder dirs (USER_DIRS) =================
    {
        id = "behaviors_dir", label = "Custom behaviors",
        location = "plugin_dir", ref = "behaviors",
        category = "assets", backup = true, kind = "content",
        update_preserve = true, uninstall = true,
    },
    {
        id = "domains_dir", label = "Custom domains",
        location = "plugin_dir", ref = "domains",
        category = "assets", backup = true, kind = "content",
        update_preserve = true, uninstall = true,
    },

    --========================= Data dirs (getDataDir) =========================
    {
        id = "chats_v1_dir", label = "Legacy v1 chats",
        location = "data_dir", ref = "koassistant_chats",
        category = "internal", legacy = true, backup = false,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "v1 hash-dir storage, retired as a storage path in Track 37 (the importer survives). NOT cleared by Fresh Start: a dir left by an old-build restore may still hold un-imported chats.",
    },
    {
        id = "chats_backup_dir", label = "v1→v2 migration backup",
        location = "data_dir", ref = "koassistant_chats.backup",
        category = "internal", backup = false,
        reset_in = { "fresh_start", "wipe_all" }, uninstall = true,
        notes = "The import's own copy of already-imported chats. Fresh Start removes it once chat_storage_version >= 2 (storage sweep 2026-09-03; was never purged before).",
    },
    {
        id = "backups_dir", label = "Backups",
        location = "data_dir", ref = "koassistant_backups",
        category = "backups", backup = false,
        -- NEVER auto-deleted: the survival point across uninstall/reinstall.
        uninstall = false,
        notes = "While a restore runs, .restoring lists the files it has changed and where they are kept as they were (koassistant/storage/set_aside.lua); previous_files_<date>_<time> has the ones a failed restore could not put back.",
    },
    {
        id = "exports_dir", label = "Exports",
        location = "data_dir", ref = "koassistant_exports",
        category = "exports", backup = false,
        opt_in_reset = true, uninstall = false,
        notes = "User-materialized files; preserved on teardown (user decision 2026-06-19).",
    },
    {
        id = "images_dir", label = "Generated images",
        location = "data_dir", ref = "koassistant_images",
        category = "exports", backup = false,
        opt_in_reset = true, uninstall = false,
        notes = "Kept images from highlight image generation (keep-all policy 2026-07-16); filenames carry date + prompt; koassistant/images/image_browser.lua manages deletion. Also holds koassistant_index.lua (the images index: book, prompt, who drew it, agenda 2b and image round S7) and thumbnails/ (one small JPEG per image, image round S7) — covered by dir-level flows, no separate entries. Preserved on teardown like exports.",
    },
    {
        id = "fonts_dir", label = "Fonts of the Markdown view",
        location = "data_dir", ref = "koassistant_fonts",
        category = "internal", backup = false, rebuildable = true,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "Copies of the fonts the Markdown view draws Arabic, Hebrew, Devanagari and emoji with, on a device that lets no app list its top folder (Android). Everywhere else each font is read where it lies (koassistant/ui/script_fonts.lua), and removeCopies() there takes the copies versions from 0.25 to 0.26 made, and the folder, away a while after a start.",
    },
    {
        id = "picture_file", label = "Picture on its way to a model",
        location = "data_dir", ref = "koassistant_picture",
        category = "internal", backup = false, rebuildable = true,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "The picture of a page, or of a part of it, for the moment KOReader's encoder needs a file (koassistant/ui/page_capture.lua): written, read and removed in one go, so it exists only if the app ended in that moment. The next picture replaces it.",
    },
    {
        id = "sync_files", label = "Files on their way to or from the cloud",
        location = "data_dir", ref = "koassistant_sync",
        category = "internal", backup = false, rebuildable = true,
        reset_in = { "wipe_all" }, uninstall = true,
        notes = "A file of the sync between devices for the moment KOReader's Cloud storage sends or fetches it (koassistant/storage/cloud_sync.lua): in a folder of its own for each sync, removed at once with that folder. One is here only if the app ended in that moment; the next session's first sync clears it.",
    },
    {
        id = "notebooks_vault_dir", label = "Notebook vault (default)",
        location = "data_dir", ref = "koassistant_notebooks",
        category = "notebooks", backup = false,
        opt_in_reset = true, uninstall = false,
        notes = "Default vault only. A CUSTOM/Obsidian notebook path is never touched by any path.",
    },
}

-- ── Path resolution ──────────────────────────────────────────────────────────
-- Returns the absolute path for settings_dir / data_dir entries (nil otherwise).
function Registry.resolvePath(entry)
    if entry.location == "settings_dir" then
        return settingsDir() .. "/" .. entry.ref
    elseif entry.location == "data_dir" then
        return dataDir() .. "/" .. entry.ref
    end
    return nil
end

-- ── Accessors ────────────────────────────────────────────────────────────────
function Registry.all()
    return Registry.entries
end

function Registry.byLocation(loc)
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.location == loc then out[#out + 1] = e end
    end
    return out
end

function Registry.byCategory(cat)
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.category == cat then out[#out + 1] = e end
    end
    return out
end

local function refsForLocation(loc)
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.location == loc then out[#out + 1] = e.ref end
    end
    return out
end

-- CONSUMED IN PHASE 1: replace the three hand-maintained lists.
-- Plugin-folder files/dirs that must survive auto-updates (USER_FILES/USER_DIRS).
function Registry.updateFiles()
    return refsForLocation("plugin_file")
end

function Registry.updateDirs()
    return refsForLocation("plugin_dir")
end

-- Per-book sidecar filenames tracked on book move/copy/delete (KOASSISTANT_SIDECAR_FILES).
function Registry.sidecarFiles()
    return refsForLocation("sidecar_file")
end

-- The files of the plugin's folder that go into a backup, as { ref, kind }. Single
-- source for the backup and the restore.
function Registry.backupPluginFiles()
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.location == "plugin_file" and e.backup then out[#out + 1] = { ref = e.ref, kind = e.kind } end
    end
    return out
end

-- The settings-dir files a backup copies as they are, under settings/, as
-- { ref, kind, holds }: `holds` = "pins", "groups" or "folders", which says how a
-- restore joins it (restore.lua). The settings file and the chat stores have ways
-- of their own.
function Registry.backupSettingsFiles()
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.location == "settings_dir" and e.backup
                and e.category ~= "config" and e.category ~= "conversations" then
            out[#out + 1] = { ref = e.ref, kind = e.kind, holds = e.merge }
        end
    end
    return out
end

-- Plugin-folder dirs the backup includes (domains/, behaviors/).
function Registry.backupPluginDirs()
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.location == "plugin_dir" and e.backup then
            out[#out + 1] = e.ref
        end
    end
    return out
end

-- Global indices (KOASSISTANT_INDICES analogue): rebuildable index keys.
function Registry.indexKeys()
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.location == "global_key" and e.category == "index" then
            out[#out + 1] = e.ref
        end
    end
    return out
end

-- ── Copying and moving a file ────────────────────────────────────────────────

--- A copy, whole or an error: a card that is full can cut one short and report nothing.
--- @param over boolean|nil straight over the file at `dest`, for a place that has no room
---   for both: it is torn where that fails. Else the file there stays as it is then
--- @return boolean ok, string|nil err for the log
function Registry.copyFile(src, dest, over)
    local lfs = require("libs/libkoreader-lfs")
    local at = over and dest or dest .. ".tmp"
    local from = io.open(src, "rb")
    local to = from and io.open(at, "wb")
    local ok = to ~= nil
    while ok do
        local block = from:read(65536)
        if not block then break end
        ok = to:write(block) and true or false
    end
    if from then from:close() end
    if to and not to:close() then ok = false end
    ok = ok and lfs.attributes(src, "size") == lfs.attributes(at, "size")
    if ok and (over or os.rename(at, dest)) then return true end
    if to and not over then os.remove(at) end
    return false, "no whole copy could be written"
end

--- What was written to a file is on the disk when this returns: a device that is switched
--- off by force loses what was written in the last seconds.
function Registry.toDisk(path)
    local ffiutil = require("ffi/util")
    local file = ffiutil.fsyncOpenedFile and io.open(path, "rb")
    if not file then return end
    ffiutil.fsyncOpenedFile(file)
    file:close()
end

--- To another place. That can be on another card, and no file is renamed from one card to
--- another: there it is copied, and removed here once the copy is whole.
--- @return boolean ok, string|nil err for the log
function Registry.moveFile(src, dest)
    if os.rename(src, dest) then return true end
    local ok, err = Registry.copyFile(src, dest)
    if ok then
        Registry.toDisk(dest)
        os.remove(src)
    end
    return ok, err
end

-- ── Sidecar relocation ───────────────────────────────────────────────────────
-- KOReader's "Book metadata location" moves ONLY its own metadata file. Every
-- plugin sidecar file follows lazily: when a reader finds its file missing at
-- the current location, this looks in the other locations and moves it over.
-- ONE implementation (storage sweep 2026-09-03; was four drifting copies in
-- action_cache / notebook / pinned_manager / book_store).
-- @param document_path string
-- @param current_path string the file's path in the current storage mode
-- @param filename string
-- @return boolean moved
function Registry.migrateSidecarFile(document_path, current_path, filename)
    local ok_ds, DocSettings = pcall(require, "docsettings")
    if not ok_ds or type(DocSettings) ~= "table" or not DocSettings.getSidecarDir then return false end
    local lfs = require("libs/libkoreader-lfs")
    local current = G_reader_settings:readSetting("document_metadata_folder", "doc")
    local alternates = { "doc", "dir" }
    if DocSettings.isHashLocationEnabled and DocSettings.isHashLocationEnabled() then
        table.insert(alternates, "hash")
    end
    for _, loc in ipairs(alternates) do
        if loc ~= current then
            local ok_dir, alt_dir = pcall(DocSettings.getSidecarDir, DocSettings, document_path, loc)
            local alt_path = ok_dir and type(alt_dir) == "string" and alt_dir ~= "" and (alt_dir .. "/" .. filename)
            if alt_path and lfs.attributes(alt_path, "mode") == "file" then
                local dir = current_path:match("(.*/)") or ""
                if dir ~= "" then require("util").makePath(dir) end
                local ok, err = Registry.moveFile(alt_path, current_path)
                local logger = require("koassistant.core.logger")
                if ok then
                    logger.info("KOAssistant: Migrated sidecar file", filename, "from alternate storage location")
                    return true
                end
                logger.warn("KOAssistant: Failed to migrate sidecar file", filename, ":", err)
            end
        end
    end
    return false
end

-- ── Reset preserve-lists (CONSUMED IN PHASE 2) ───────────────────────────────
-- Build the `features.*` dotted preserve paths for SettingsSchema.applyDefaults
-- from a set of sub-key buckets. Top-level sub-keys are excluded (applyDefaults
-- only rebuilds the features table; top-level keys are reset by their own delSetting).
function Registry.featuresPreserveList(buckets)
    local out = {}
    for _, bucket in ipairs(buckets) do
        for _, key in ipairs(Registry.SETTINGS_SUBKEYS[bucket] or {}) do
            if not Registry.TOPLEVEL_SUBKEYS[key] then
                out[#out + 1] = "features." .. key
            end
        end
    end
    return out
end

-- "Reset Settings": keep credentials, assets, languages, preferences, and internal
-- flags; reset only the plain feature toggles.
function Registry.settingsResetPreserve()
    return Registry.featuresPreserveList({ "credentials", "assets", "languages", "preferences", "internal" })
end

-- "Fresh Start" (clean-slate): keep credentials, languages, and internal flags.
-- Custom assets (no schema default) and preferences are dropped/reset; the wizard
-- flag is cleared separately (top-level) and the welcome chain is offered (B519).
function Registry.freshStartPreserve()
    return Registry.featuresPreserveList({ "credentials", "languages", "internal" })
end

-- Discrete (non-settings-subkey) entries that a reset preset force-clears by
-- default. preset is "fresh_start" | "wipe_all". (Settings sub-keys are handled
-- via the preserve-lists above, not here.)
function Registry.resetEntries(preset)
    local out = {}
    for _, e in ipairs(Registry.entries) do
        if e.reset_in then
            for _, p in ipairs(e.reset_in) do
                if p == preset then
                    out[#out + 1] = e
                    break
                end
            end
        end
    end
    return out
end

-- ── Folder moves (B507) ──────────────────────────────────────────────────────
-- A folder moved or renamed in KOReader's file browser: KOReader moves it
-- whole (each book's .sdr inside it goes along, the plugin's files with it,
-- where metadata sits beside the book) and re-keys its own History,
-- Collections and folder settings through ReadHistory:updateItemsByPath,
-- which main.lua patches to call this; it never calls
-- DocSettings.updateLocation for the books inside. Every list of the plugin's
-- that names a book or a folder by path follows here, by the same folder:
-- the moves KOReader follows for its own lists, no others.

--- Whether a book the plugin knows by its place in `old_dir` (its indexes, the
--- groups) lies in `new_dir` under the same name: the folder itself was renamed
--- or moved there, and what followFolderMove does is right.
function Registry.holdsBooksOf(old_dir, new_dir)
    local lfs = require("libs/libkoreader-lfs")
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local function isThere(path)
        local new_path = movedPath(path, old_dir, new_dir)
        return new_path ~= nil and lfs.attributes(new_path, "mode") == "file"
    end
    for _, key in ipairs(Registry.indexKeys()) do
        for path in pairs(G_reader_settings:readSetting(key) or {}) do
            if isThere(path) then return true end
        end
    end
    for _, group in ipairs(require("koassistant.books.book_groups").all()) do
        for _idx, path in ipairs(group.books) do
            if isThere(path) then return true end
        end
    end
    return false
end

-- The plugin's settings that name folders (lists, then single paths)
local FOLDER_LIST_SETTINGS = { "library_scan_folders", "index_scan_folders", "library_recent_folders" }
local FOLDER_SETTINGS = { "notebook_custom_path", "export_custom_path" }

--- @param old_dir string
--- @param new_dir string
--- @param settings table|nil the plugin's LuaSettings: its folder settings follow too
--- @return number entries re-keyed in the indexes and groups, boolean settings changed
function Registry.followFolderMove(old_dir, new_dir, settings)
    if type(old_dir) ~= "string" or type(new_dir) ~= "string" then return 0, false end
    old_dir = (old_dir:gsub("/+$", ""))
    new_dir = (new_dir:gsub("/+$", ""))
    if old_dir == "" or new_dir == "" or old_dir == new_dir then return 0, false end
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local count = 0
    -- The indexes (chats, notebooks, artifacts, pinned items), keyed by book
    local flush = false
    for _, key in ipairs(Registry.indexKeys()) do
        local index = G_reader_settings:readSetting(key)
        if type(index) == "table" then
            local found = {}
            for path in pairs(index) do
                found[path] = movedPath(path, old_dir, new_dir)
            end
            if next(found) then
                for path, new_path in pairs(found) do
                    index[new_path] = index[path]
                    index[path] = nil
                    count = count + 1
                end
                G_reader_settings:saveSetting(key, index)
                flush = true
            end
        end
    end
    if flush then G_reader_settings:flush() end
    -- Groups and pictures name their books; the per-book store memo knows
    -- them by the old path
    count = count + require("koassistant.books.book_groups").updateForFolderMove(old_dir, new_dir)
    count = count + require("koassistant.books.folder_settings").updateForFolderMove(old_dir, new_dir)
    require("koassistant.books.book_details").updateForFolderMove(old_dir, new_dir)
    require("koassistant.images.image_generator").updateIndexForMove(old_dir, new_dir, false, true)
    require("koassistant.chat.chat_history_manager").lastOpenedMoved(old_dir, new_dir)
    require("koassistant.storage.book_sync").followMove(old_dir, new_dir)
    local BookStore = require("koassistant.storage.book_store")
    BookStore.invalidateUnder(old_dir)
    BookStore.invalidateUnder(new_dir)
    -- The links between books (X-Ray data, pinned items): the moved-book
    -- sweep, which finds the books by the indexes and groups re-keyed above
    require("koassistant.xray.xray_merge").noteMoved(old_dir, new_dir, true)
    -- The folders the settings name follow, as KOReader's home folder does
    local changed = false
    local features = settings and settings:readSetting("features")
    if type(features) == "table" then
        for _, key in ipairs(FOLDER_LIST_SETTINGS) do
            if type(features[key]) == "table" then
                for i, folder in ipairs(features[key]) do
                    local new_path = movedPath(folder, old_dir, new_dir)
                    if new_path then
                        features[key][i] = new_path
                        changed = true
                    end
                end
            end
        end
        for _, key in ipairs(FOLDER_SETTINGS) do
            local new_path = movedPath(features[key], old_dir, new_dir)
            if new_path then
                features[key] = new_path
                changed = true
            end
        end
        if changed then
            settings:saveSetting("features", features)
            settings:flush()
        end
    end
    if count > 0 or changed then
        require("koassistant.core.logger").info("KOAssistant: followed a folder move:", count,
            "entries re-keyed", changed and "(folder settings too)" or "")
    end
    return count, changed
end

return Registry
