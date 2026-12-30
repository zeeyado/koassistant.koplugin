--[[
KOAssistant Setup Wizard v2 (wizard_onboarding_plan.md, built 2026-08-11).

Its doors: the first interaction (main.lua's checkSetupWizard: the welcome of
a new install, or the check after an update; SetupWizard.face), Settings >
Setup Wizard (the topic menu), Quick: Fresh start (every topic) and the dev
tools (Settings > Advanced, visible with Console Debug on).

The welcome asks seven questions (B1063): the provider, privacy, the language,
what a long press on a word brings up, the panels' gestures, the automatic
backup, the icons (last: their font can need a restart). NOT_IN_WELCOME's two
wait for the topic menu, Run everything or a later update check.

Steps are FUNCTIONS with per-step "configured?" PROBES, so one implementation
serves both first-run onboarding and the completer re-run (maintainer
2026-08-11: the wizard must respect what is already set — never re-ask, only
offer change). The topic menu runs any single step with `force = true`.

Every question is one window, question_window.lua, of one shape (B1196;
`question`): what is set now, or what is recommended, is marked from the start, a
tap marks another answer and writes nothing, and the buttons under the answers do
the rest: Back, Skip and Next in a chain, Cancel and Save in a topic opened from
the menu.

Font install target (maintainer rule 2026-08-11): the user koreader folder's
fonts/ everywhere KOReader scans it — that is `data_dir/fonts` (the install
dir on e-ink/PocketBook, <external storage>/koreader/fonts on Android).
Desktop mac/linux is the lone exception: KOReader does not scan its data dir
there, so we use KOReader's own designated user font dir (first
FontSettings:getPath() entry). Both branches call KOReader's functions; no
paths of our own. We never touch system font locations.

Everything the wizard writes into KOReader-owned state is RECORDED in plugin
settings for precise undo (features._wizard_font_install /
_wizard_gesture_writes — registered in the storage registry's internal
bucket): the full-reset audit item.
]]

local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

--- Where one of the settings is, for a text that sends the reader there.
local function settingPath(id) return require("koassistant.ui.settings_schema").pathOf(id) end

local SetupWizard = {}

-- The plugin's root folder (for the bundled font), without a trailing slash
local PLUGIN_DIR = (require("koassistant.core.paths").ROOT:gsub("/$", ""))

SetupWizard.FONT_FILE = "NotoEmoji-Regular.ttf"
-- Mirrors Font.additional_fallback_max_nb (KOReader ui/font.lua); the
-- fallback list is shared with the user's own language fallbacks — never
-- evict, only inform (plan §2 cap-full rule).
SetupWizard.FALLBACK_MAX = 4

-- Curated picker for the connect step: the maintained providers a fresh user
-- should choose from (brand names untranslated). Community providers and
-- custom endpoints stay in Settings — the wizard names the door instead.
SetupWizard.PROVIDER_CHOICES = {
    { id = "anthropic",  name = "Anthropic" },
    { id = "openai",     name = "OpenAI" },
    { id = "gemini",     name = "Google Gemini" },
    { id = "deepseek",   name = "DeepSeek" },
    { id = "mistral",    name = "Mistral" },
    { id = "xai",        name = "xAI (Grok)" },
    { id = "openrouter", name = "OpenRouter" },
    { id = "zai",        name = "Z.AI" },
    { id = "perplexity", name = "Perplexity" },
    { id = "ollama",     name = "Ollama (local)" },
}

-- The update check (the wizard's second face, 2026-10-19): the steps a
-- release asks an existing install to look at, by version (the base version,
-- "-dev" dropped). An install is asked the steps of every listed release
-- newer than its last check (the stamp features._wizard_version) and not
-- newer than the version it runs (SetupWizard.updateStepsFor), so a reader
-- who skips a release is still asked what it asked, and a version with no
-- entry of its own runs the check of the releases before it (B947). A step
-- that would change nothing for this install is left out (SetupWizard.applies).
-- Adding a step to a release = one function in CHAIN, its probe, its key here
-- and a line in NOTES (runUpdate).
SetupWizard.UPDATE_STEPS = {
    ["0.24.0"] = { "privacy", "icons", "gestures" },
    ["0.26.0"] = { "selection" },
    ["0.27.0"] = { "dictionary", "panels", "backup" },
}

--========================================================================--
--  Pure helpers (unit-tested in tests/unit/test_setup_wizard.lua;
--  no KOReader state, everything injected)
--========================================================================--

-- Where the emoji font goes. opts = { is_desktop, data_dir, user_font_path }
-- (user_font_path = FontSettings:getPath(), possibly semicolon-joined).
function SetupWizard.resolveFontDir(opts)
    if opts.is_desktop then
        local first = opts.user_font_path and opts.user_font_path:match("[^;]+")
        if first and first ~= "" then
            return first
        end
    end
    return opts.data_dir .. "/fonts"
end

-- Append a font path to a font_ui_fallbacks list (KOReader semantics: new
-- entries go to position 1 of the additional list). Returns the new list,
-- or nil + reason ("present" | "cap"). Never mutates the input.
function SetupWizard.appendFallback(list, path, max_nb)
    local fname = path:match("[^/]+$")
    local out = {}
    for i = 1, #(list or {}) do
        local entry = list[i]
        if entry:match("[^/]+$") == fname then
            return nil, "present"
        end
        out[i] = entry
    end
    if #out >= (max_nb or SetupWizard.FALLBACK_MAX) then
        return nil, "cap"
    end
    table.insert(out, 1, path)
    return out
end

-- Registered emoji fallback in a font_ui_fallbacks list? Returns the path.
function SetupWizard.findEmojiFallback(list)
    for i = 1, #(list or {}) do
        if list[i]:match("[^/]+$") == SetupWizard.FONT_FILE then
            return list[i]
        end
    end
    return nil
end

-- The emoji font's state for the icons' question and the Emoji Font row in
-- Settings (B397): "installed" (KOReader draws the icons), "missing" (ours is
-- not registered, or the registered file is gone), "restart" (registered, but
-- KOReader reads the list at startup and has not loaded it).
function SetupWizard.fontState(registered_path, file_exists, loaded)
    if loaded then
        return "installed"
    end
    if not registered_path or not file_exists then
        return "missing"
    end
    return "restart"
end

function SetupWizard.fontRowLabel(state)
    if state == "installed" then
        return _("Emoji Font: Installed")
    elseif state == "restart" then
        return _("Emoji Font: Restart KOReader")
    end
    return _("Emoji Font: Not Installed")
end

function SetupWizard.probeLanguageF(features)
    if features.interaction_languages and #features.interaction_languages > 0 then
        return true, features.interaction_languages[1]
    end
    if features.user_languages and features.user_languages ~= "" then
        return true, features.user_languages
    end
    return false
end

-- Privacy counts as configured when the reader decided: a preset was picked
-- or Ask kept (the stamp features._privacy_decided, written by main.lua's
-- applyPrivacyPreset and the update face's Keep Ask; Default (Ask) clears
-- every key, so the keys alone cannot tell a decision from a fresh install),
-- or any of the consent keys is explicitly present (a value set by hand; an
-- explicit false is as much a decision as a true). The detail is the preset
-- the values match (Default (Ask), Allow everything, Block everything, Custom).
local PRIVACY_KEYS = {
    "enable_highlights_sharing", "enable_annotations_sharing",
    "enable_notebook_sharing", "enable_basic_stats", "enable_advanced_stats",
    "enable_book_text_extraction", "enable_library_scanning", "nearby_text_sharing",
}
function SetupWizard.probePrivacyF(features)
    local decided = features._privacy_decided == true
    if not decided then
        for _idx, key in ipairs(PRIVACY_KEYS) do
            if features[key] ~= nil then decided = true; break end
        end
    end
    if not decided then return false end
    local Gates = require("koassistant.request.privacy_gates")
    return true, require("koassistant.ui.data_access").presetLabel(Gates.presetOf(features))
end

--- Which mark the three menus show: "all", "same_name" or "none"; nil where
--- they differ. Pure.
function SetupWizard.marksMode(features)
    local Constants = require("koassistant.core.constants")
    local first
    for surface in pairs(Constants.KOA_SUFFIX_KEYS) do
        local mode = Constants.koaMode(surface, features)
        if first == nil then first = mode elseif mode ~= first then return nil end
    end
    return first
end

-- The (KOA) mark on KOAssistant's buttons (B511, B875): three per-surface
-- keys (Constants.KOA_SUFFIX_KEYS), each a choice of three read through
-- Constants.koaMode. Decided when any of them is explicitly present; an
-- answer here writes all three, so a kept default reads as a decision (the
-- privacy stamp's lesson). The detail says what the three menus show.
function SetupWizard.probeMarksF(features)
    local decided = false
    for _surface, key in pairs(require("koassistant.core.constants").KOA_SUFFIX_KEYS) do
        if features[key] ~= nil then decided = true end
    end
    local mode = SetupWizard.marksMode(features)
    local detail
    if mode == nil then
        detail = _("set menu by menu")
    elseif mode == "none" then
        detail = _("hidden")
    elseif mode == "same_name" then
        detail = _("shown only on names KOReader has too")
    else
        detail = _("shown")
    end
    return decided, detail
end

--- KOAssistant's selection menu in KOReader's own windows (B795; Menus &
--- Buttons, Selection Menu in KOReader's Windows, off unless turned on). Decided once the
--- reader answered the wizard's question or turned it on by hand: a stamp,
--- since a settings reset writes the schema's default into the file and a
--- stored off is no sign of a choice. The detail says where the menu opens.
function SetupWizard.probeSelectionF(features)
    local on = features.enhance_text_selection == true
    return on or features._selection_menu_decided == true,
        on and _("also in KOReader's windows") or _("in KOAssistant's windows only")
end

--- What a long press on a word brings up (B1009, B1063; Settings → Dictionary):
--- KOReader's dictionary in its own window (the default) or in the Minimal Popup, or
--- the Dictionary Bypass's action. Decided as the selection menu is: the wizard's
--- question answered (a stamp), or one of the two switches turned on by hand.
--- places = their names (LongPress.wordPlaces).
function SetupWizard.probeDictionaryF(features, places)
    return features.dictionary_bypass_enabled == true or features.dictionary_in_popup == true
        or features._dictionary_popup_decided == true,
        places[require("koassistant.core.long_press").wordPlace(features)]
end

--- The automatic backup (B1128; Backup, Sync & Reset), off as shipped. What is
--- stored is the reader's own pick, an "off" too: a settings reset leaves this
--- one unset (reset_unsets). The detail is the word of the row in Settings.
function SetupWizard.probeBackupF(features)
    local detail
    for _idx, option in ipairs(require("koassistant.ui.settings_schema"):getItemById("auto_backup").options) do
        if option.value == (features.auto_backup or "off") then detail = option.label end
    end
    return features.auto_backup ~= nil, detail
end

--- Whether the question about a long-pressed word has something to ask this
--- reader (pure). The welcome asks where there is something to choose: a
--- dictionary in use, or a provider for the answer. An update check asks about
--- what is new, the popup, so only where a word goes to KOReader's dictionary
--- and the popup is not on already.
--- @param features table
--- @param dictionaries number|nil KOReader's dictionaries in use (nil: not known)
--- @param update boolean|nil an update check asks
--- @param provider boolean|nil an AI provider is connected
function SetupWizard.dictionaryAsks(features, dictionaries, update, provider)
    local has_dictionary = (tonumber(dictionaries) or 0) >= 1
    if update then
        return has_dictionary and features.dictionary_bypass_enabled ~= true
            and features.dictionary_in_popup ~= true
    end
    return has_dictionary or provider == true
end

--- The providers with a usable key: a GUI key or an apikeys.lua key that is
--- not the placeholder (a multi-key entry counts when it holds anything),
--- plus the OpenAI Subscription when its token is present; a key that only
--- draws pictures (ModelLists.isImageOnly) is not one. Sorted. Pure.
function SetupWizard.keyedProviders(gui_keys, file_keys, has_oauth, is_placeholder)
    local seen, out = {}, {}
    local ModelLists = require("koassistant.request.model_lists")
    local function add(provider, key)
        -- a key that only draws pictures (Replicate) connects no chat provider
        if seen[provider] or type(provider) ~= "string" or ModelLists.isImageOnly(provider) then return end
        local keyed = (type(key) == "string" and not is_placeholder(key))
            or (type(key) == "table" and next(key) ~= nil)
        if keyed then
            seen[provider] = true
            out[#out + 1] = provider
        end
    end
    for provider, key in pairs(gui_keys or {}) do add(provider, key) end
    for provider, key in pairs(file_keys or {}) do add(provider, key) end
    if has_oauth and not seen.openai_codex then out[#out + 1] = "openai_codex" end
    table.sort(out)
    return out
end

-- gui_keys = features.api_keys, file_keys = decoded apikeys.lua table (or
-- nil), has_oauth = codex token present, is_placeholder = predicate;
-- opts.main = the main chat provider's id, opts.name(id) = a display name.
-- The detail names the main provider when it has a key, else the first keyed
-- one, and how many more have one ("Anthropic and 2 more").
function SetupWizard.probeProviderF(gui_keys, file_keys, has_oauth, is_placeholder, opts)
    local keyed = SetupWizard.keyedProviders(gui_keys, file_keys, has_oauth, is_placeholder)
    opts = opts or {}
    local name = opts.name or function(id) return (id:gsub("^%l", string.upper)) end
    if #keyed == 0 then
        -- a main provider that needs no key (Ollama, a local custom provider)
        if opts.keyless_main and type(opts.main) == "string" then return true, name(opts.main) end
        return false
    end
    local first = keyed[1]
    for _idx, id in ipairs(keyed) do
        if id == opts.main then first = id end
    end
    if #keyed == 1 then return true, name(first) end
    return true, T(_("%1 and %2 more"), name(first), #keyed - 1)
end

-- Any KOAssistant action bound in a gestures table? Returns count + a
-- description of the first hit. Entry tables may carry a "settings"
-- ordering subtable — that key is not an action.
function SetupWizard.scanGestures(gestures_data)
    local count, first = 0, nil
    for _idx, section_name in ipairs({ "gesture_reader", "gesture_fm" }) do
        local section = (gestures_data or {})[section_name]
        if type(section) == "table" then
            for slot, entry in pairs(section) do
                if type(entry) == "table" then
                    for action_id in pairs(entry) do
                        if type(action_id) == "string" and action_id:find("^koassistant") then
                            count = count + 1
                            first = first or (action_id .. " @ " .. slot)
                            break
                        end
                    end
                end
            end
        end
    end
    return count, first
end

-- Free/taken state of one gesture slot entry.
function SetupWizard.slotState(entry)
    if entry == nil or (type(entry) == "table" and next(entry) == nil) then
        return "free", 0
    end
    local n = 0
    if type(entry) == "table" then
        for k in pairs(entry) do
            if k ~= "settings" then n = n + 1 end
        end
    end
    return "taken", n
end

--- "0.24.0-dev" and "0.24.0" are one version here.
function SetupWizard.baseVersion(v)
    return (tostring(v or ""):gsub("%-.*$", ""))
end

--- The steps an update check asks about (pure): those of every listed
--- release newer than the install's last check and not newer than this
--- version, the oldest release first, each step once (B947: a reader who
--- skipped a release is still asked what it asked). last_version = the stamp
--- features._wizard_version; with none, or one that does not read as a
--- version, every listed release up to this version counts. applies(key) =
--- whether the step has something to ask this install (SetupWizard.applies;
--- without it every step has).
function SetupWizard.updateStepsFor(last_version, this_version, update_steps, applies)
    local Versions = require("koassistant.storage.update_checker")
    local this_base = SetupWizard.baseVersion(this_version)
    if not Versions.parseVersion(this_base) then return {} end
    local last_base = SetupWizard.baseVersion(last_version)
    local has_last = Versions.parseVersion(last_base) ~= nil
    local due = {}
    for version, steps in pairs(update_steps or {}) do
        if type(steps) == "table" and #steps > 0 and Versions.parseVersion(version)
            and Versions.compareVersions(version, this_base) <= 0
            and (not has_last or Versions.compareVersions(version, last_base) > 0) then
            due[#due + 1] = version
        end
    end
    table.sort(due, function(a, b) return Versions.compareVersions(a, b) < 0 end)
    local keys, seen = {}, {}
    for _idx, version in ipairs(due) do
        for _j, key in ipairs(update_steps[version]) do
            if not seen[key] then
                seen[key] = true
                if not applies or applies(key) then keys[#keys + 1] = key end
            end
        end
    end
    return keys
end

--- Which face an install gets at the first interaction (pure): "fresh"
--- (nothing set up: the welcome chain), "update" (a configured install that
--- has update steps to be asked, SetupWizard.updateStepsFor) or "none".
--- completed = the completion stamp of either wizard, configured = the
--- provider probe, last_version = features._wizard_version (the old wizard
--- wrote none), applies = updateStepsFor's, new_install = no wizard has run
--- since the plugin was installed (features._wizard_new_install): a key put
--- into apikeys.lua before the first start is no update (B1063).
function SetupWizard.faceFor(completed, configured, last_version, this_version, update_steps, applies, new_install)
    if not completed and (new_install or not configured) then return "fresh" end
    if #SetupWizard.updateStepsFor(last_version, this_version, update_steps, applies) > 0 then return "update" end
    return "none"
end

--- The icons step's branch (pure): icons_on = any icon switch on, font_state
--- from readFontState. "test" = icons on and the font there (nothing for an
--- update check to do), "install" = the font offer, "restart" = the restart
--- ask, "offer" = ask to turn the icons on (the font installs with them).
function SetupWizard.iconsPlan(icons_on, font_state)
    if not icons_on then return "offer" end
    if font_state == "installed" then return "test" end
    if font_state == "restart" then return "restart" end
    return "install"
end

-- What the welcome does not ask: they are about buttons and windows a new
-- reader has not met yet (B1063). Run everything asks them, the topic menu
-- opens them, and a later update check asks once what is still not set.
SetupWizard.NOT_IN_WELCOME = { marks = true, selection = true }

--- Whether the chain runs a step (pure). In an update check the listed
--- steps run, forced, plus any CONFIGURE step its probe says is not set; the
--- welcome belongs to the fresh face; finish always runs. In the fresh chain
--- every step but NOT_IN_WELCOME's runs and decides for itself (its probe, or
--- force).
--- @return boolean run, boolean forced
function SetupWizard.shouldRun(key, opts, configured)
    opts = opts or {}
    if key == "finish" then return true, opts.force or false end
    if opts.update then
        if key == "welcome" then return false, false end
        if opts.only and opts.only[key] then return true, true end
        return not configured, false
    end
    if SetupWizard.NOT_IN_WELCOME[key] and not opts.force then return false, false end
    return true, opts.force or false
end

--========================================================================--
--  Live state readers
--========================================================================--

local function feats(plugin)
    return plugin.settings:readSetting("features") or {}
end

local function saveFeats(plugin, features)
    plugin.settings:saveSetting("features", features)
    plugin.settings:flush()
end

-- Whether any of the icon switches is on
local function iconsOn(features)
    return (features.enable_emoji_icons or features.enable_emoji_panel_icons
        or features.enable_data_access_indicators) and true or false
end

-- The icons the wizard shows. Where KOReader can draw these it has a font for ours
local SAMPLE = "📄 📝 📓 🔍 🌐 🎭 📜 🔖 📖"

-- The emoji font as KOReader sees it now. What counts is whether KOReader can draw
-- the icons (its fonts are asked), never which file they come from: a reader may have
-- given it an emoji font of their own. A KOReader that cannot be asked: ours is
-- registered in font_ui_fallbacks, its file present, and loaded into Font.fallbacks.
-- Returns the state and the registered path.
function SetupWizard.readFontState()
    local registered = G_reader_settings
        and SetupWizard.findEmojiFallback(G_reader_settings:readSetting("font_ui_fallbacks"))
    local exists, loaded = false, false
    if registered then
        local lfs = require("libs/libkoreader-lfs")
        exists = lfs.attributes(registered, "mode") ~= nil
        local ok, Font = pcall(require, "ui/font")
        local fallbacks = (ok and type(Font) == "table") and Font.fallbacks or {}
        for _idx, path in ipairs(fallbacks) do
            if path == registered then
                loaded = true
                break
            end
        end
    end
    local drawn = require("koassistant.ui.mark_font").draws(SAMPLE)
    if drawn ~= nil then loaded = drawn end
    return SetupWizard.fontState(registered, exists, loaded), registered
end

-- KOReader reads its list of fonts when it starts. One that came after that is put into
-- the running KOReader by us (KOAssistant's own copy of it), so that nothing waits for a
-- restart. False where KOReader's list has no room for one more.
local function drawIcons()
    local MarkFont = require("koassistant.ui.mark_font")
    return MarkFont.add("fonts/" .. SetupWizard.FONT_FILE) and MarkFont.draws(SAMPLE) ~= false
end

local function fontInstallDir()
    local Device = require("device")
    local DataStorage = require("datastorage")
    local is_desktop = Device:isDesktop() or Device:isEmulator()
    local user_path
    if is_desktop then
        local ok, FontSettings = pcall(require, "ui/elements/font_settings")
        if ok and FontSettings then
            local ok2, path = pcall(function() return FontSettings:getPath() end)
            user_path = ok2 and path or nil
        end
    end
    return SetupWizard.resolveFontDir({
        is_desktop = is_desktop,
        data_dir = DataStorage:getDataDir(),
        user_font_path = user_path,
    })
end

local function readFileApiKeys()
    local path = PLUGIN_DIR .. "/apikeys.lua"
    local lfs = require("libs/libkoreader-lfs")
    if not lfs.attributes(path, "mode") then return nil end
    local ok, keys = pcall(dofile, path)
    if ok and type(keys) == "table" then return keys end
    return nil
end

local function readGesturesData(plugin)
    -- Prefer the live Gestures plugin instance (its settings object is
    -- class-level, shared by reader and file-browser instances).
    local ges = plugin.ui and plugin.ui.gestures
    if ges and ges.settings and ges.settings.data then
        return ges.settings.data, ges.settings
    end
    local DataStorage = require("datastorage")
    local LuaSettings = require("luasettings")
    local settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/gestures.lua")
    settings.data = settings.data or {}
    return settings.data, settings
end

-- Raw probes (ignore the pretend flag). Each returns configured, detail.
local function probeRaw(plugin, name)
    local f = feats(plugin)
    if name == "language" then
        return SetupWizard.probeLanguageF(f)
    elseif name == "provider" then
        local Base = require("koassistant.api.base")
        local has_oauth = type(f.openai_codex_oauth) == "table"
            and next(f.openai_codex_oauth) ~= nil
        local main = require("koassistant.core.config_helper").mainProvider(f)
        return SetupWizard.probeProviderF(f.api_keys, readFileApiKeys(),
            has_oauth, Base.isPlaceholderKey, {
                main = main,
                -- Ollama and a local custom provider need no key
                keyless_main = main ~= "openai_codex" and plugin.isProviderConfigured ~= nil
                    and plugin:isProviderConfigured(main) == true,
                name = function(id) return plugin:getProviderDisplayName(id) end,
            })
    elseif name == "privacy" then
        return SetupWizard.probePrivacyF(f)
    elseif name == "icons" then
        -- Configured = the user decided the toggles (any of the three
        -- explicitly present). Registration state rides in the detail.
        local registered = G_reader_settings
            and SetupWizard.findEmojiFallback(G_reader_settings:readSetting("font_ui_fallbacks"))
        local decided = f.enable_emoji_icons ~= nil
            or f.enable_emoji_panel_icons ~= nil
            or f.enable_data_access_indicators ~= nil
        local detail
        if registered then
            detail = f.enable_emoji_icons and _("font registered, icons on")
                or _("font registered")
        elseif decided then
            detail = _("decided without font install")
        end
        return decided, detail
    elseif name == "marks" then
        return SetupWizard.probeMarksF(f)
    elseif name == "selection" then
        return SetupWizard.probeSelectionF(f)
    elseif name == "dictionary" then
        return SetupWizard.probeDictionaryF(f, SetupWizard.wordPlaces(plugin))
    elseif name == "panels" then
        return f._panels_decided == true,
            require("koassistant.ui.panel_store").isArranged(f, "quick_settings") and _("your own tiles") or _("the new tiles")
    elseif name == "backup" then
        return SetupWizard.probeBackupF(f)
    elseif name == "gestures" then
        local data = readGesturesData(plugin)
        local count = SetupWizard.scanGestures(data)
        if count > 0 then
            return true, T(_("%1 assigned"), count)
        end
        return false
    end
    return false
end

-- Probe with the dev "pretend unconfigured" flag honored (skip logic only;
-- the inspector shows raw values).
function SetupWizard.probe(plugin, name)
    if feats(plugin)._wizard_pretend_unconfigured then
        return false
    end
    return probeRaw(plugin, name)
end

--- How many of KOReader's dictionaries are in use (installed and not turned
--- off in KOReader); nil where KOReader does not say.
function SetupWizard.dictionariesInUse(plugin)
    local dictionary = plugin.ui and plugin.ui.dictionary
    if type(dictionary) ~= "table" or type(dictionary.getNumberOfDictionaries) ~= "function" then return nil end
    local ok, _installed, in_use = pcall(dictionary.getNumberOfDictionaries, dictionary)
    return ok and tonumber(in_use) or nil
end

--- What a long press on a word can bring up, by name, as KOReader is set now.
-- @param action_id string|nil the bypass's action, where it is not the stored one
function SetupWizard.wordPlaces(plugin, action_id)
    local LongPress = require("koassistant.core.long_press")
    return LongPress.wordPlaces(LongPress.read(G_reader_settings), plugin:bypassLabel("dictionary", action_id))
end

--- Whether the word's sentence goes along with that action's request, for the
--- wizard's own words: Dictionary Settings' context (Sentence as shipped) and
--- the privacy setting for the text around what you tap.
function SetupWizard.sendsSentence(plugin)
    local f = feats(plugin)
    if (f.dictionary_context_mode or "sentence") == "none" then return false end
    local Gates = require("koassistant.request.privacy_gates")
    return Gates.allows("nearby_text",
        Gates.context(f, require("koassistant.core.config_helper").mainProvider(f), {})) == true
end

--- Whether a step has something to ask this install, for a chain and for the
--- update check (update = true); the topic menu opens every step. A question
--- whose answer nobody could see is not asked: the one about a long-pressed
--- word (dictionaryAsks), and in an update check the icons where they are on
--- and the font is there (the maintainer, 2026-10-19), and the automatic backup
--- where the reader has picked something already.
--- @param provider_to_come boolean|nil the provider is still being asked about:
---   count the questions that need one as if it were connected
function SetupWizard.applies(plugin, key, update, provider_to_come)
    if key == "icons" and update then
        local f = feats(plugin)
        return f._wizard_font_pending_confirm == true
            or SetupWizard.iconsPlan(iconsOn(f), (SetupWizard.readFontState())) ~= "test"
    end
    -- After an update alone, and only of a reader whose own list of tiles was kept
    if key == "panels" then
        return update == true
            and require("koassistant.ui.panel_store").keepsOldQuickSettings(plugin.settings, feats(plugin))
    end
    if key == "backup" then return not update or feats(plugin).auto_backup == nil end
    if key ~= "dictionary" then return true end
    return SetupWizard.dictionaryAsks(feats(plugin), SetupWizard.dictionariesInUse(plugin), update,
        provider_to_come == true or probeRaw(plugin, "provider") == true)
end

--- This plugin's version, from its own _meta.lua.
function SetupWizard.thisVersion()
    local ok, meta = pcall(function() return require("koassistant.core.paths").meta() end)
    return ok and type(meta) == "table" and meta.version or "0"
end

--- The face this install gets now (SetupWizard.faceFor over the live state).
function SetupWizard.face(plugin)
    local completed = plugin.settings:readSetting("setup_wizard_completed") and true or false
    local configured = probeRaw(plugin, "provider") and true or false
    local face = SetupWizard.faceFor(completed, configured, feats(plugin)._wizard_version,
        SetupWizard.thisVersion(), SetupWizard.UPDATE_STEPS,
        function(key) return SetupWizard.applies(plugin, key, true) end,
        feats(plugin)._wizard_new_install == true)
    logger.dbg("KOAssistant wizard: face", face)
    return face
end

--========================================================================--
--  The windows
--========================================================================--

-- Every window of the setup is this one (question_window.lua). In a chain it
-- also shows how far along the reader is, stands on the chain's page, and is one
-- to come back to (ctx.step, ctx.page, ctx.seen: runChain).
local function ask(ctx, spec)
    if ctx then
        spec.step, spec.page = ctx.step, ctx.page
        if ctx.seen and ctx.key then ctx.seen[ctx.key] = true end
    end
    return require("koassistant.ui.question_window").show(spec)
end

-- One of several answers: a tap marks it in `draft` and writes nothing
local function pick(draft, value, text)
    return { text = text, stays = true, on = function() return draft.value == value end,
        run = function() draft.value = value end }
end

-- A question of the setup, all of one shape: under its answers stand Back (the
-- question before; the first one has none), Skip and Next, and in a topic opened
-- from the menu Cancel and Save. The device's Back key does what the first of them
-- does.
-- @param go table
--   next   writes what is marked and goes on
--   skip   goes on and writes nothing (a topic: back to the menu); nil where a window
--          only tells something
--   back   the window this one came from, where that is not the question before
--   ready  function: whether an answer is marked; Next is grey until then
--   word   the last button's word, where another window follows in a topic too
local function question(ctx, spec, go)
    local row, back = {}, go.back or ctx.back
    if ctx.single and not go.back then
        back = go.skip or go.next
        if go.skip then row[1] = { text = _("Cancel"), quiet = true, run = back } end
    elseif back then
        row[1] = { text = _("Back"), quiet = true, run = back }
    end
    if go.skip and not ctx.single then row[#row + 1] = { text = _("Skip"), quiet = true, run = go.skip } end
    row[#row + 1] = { enabled = go.ready, run = go.next,
        text = go.word or not ctx.single and _("Next") or go.skip and _("Save") or _("Done") }
    spec.foot = spec.foot or {}
    table.insert(spec.foot, row)
    spec.back = back
    return ask(ctx, spec)
end

-- A question's last line: where its setting is changed later
local function later(id) return T(_("Later: %1."), settingPath(id)) end

local function addPairs(rows, items)
    return require("koassistant.ui.question_window").addPairs(rows, items)
end

-- A panel can stand under the setup, which comes up with the first thing of ours that is
-- opened: it shows what has been set by now (its icons, the provider, the language)
local function refreshPanel() require("koassistant.ui.panels").refresh() end

-- A chain stands on a page of its own (runChain): it goes when the chain ends
-- (or went at a tap that reached it)
local function leave(ctx)
    local UIManager = require("ui/uimanager")
    if ctx.page and UIManager:isWidgetShown(ctx.page) then UIManager:close(ctx.page) end
    ctx.page = nil
    refreshPanel()
end

-- A topic's name: in the topic menu, the update note and the last window
local function topicLabel(key)
    if key == "provider" then return _("AI provider") end
    if key == "privacy" then return _("Privacy") end
    if key == "language" then return _("Language") end
    if key == "icons" then return _("Icons") end
    if key == "marks" then return _("Button marks") end
    if key == "selection" then return _("Selection menu") end
    if key == "dictionary" then return _("Long press on a word") end
    if key == "panels" then return _("Quick Settings") end
    if key == "gestures" then return _("Gestures") end
    if key == "backup" then return _("Automatic backup") end
    return tostring(key)
end

-- The two panels, each in its own mode (the Quick Actions panel is a reader
-- gesture, the Quick Settings panel a file-browser one)
local PANELS = {
    { id = "koassistant_quick_actions", label = _("Quick Actions"), section_key = "gesture_reader" },
    { id = "koassistant_ai_settings", label = _("Quick Settings"), section_key = "gesture_fm" },
}

-- A panel's gestures in words, with the mode only where it is not the panel's
-- own; nil when it has none
local function panelGestures(data, panel)
    local GesturePicker = require("koassistant.ui.gesture_picker")
    local parts = {}
    for _idx, b in ipairs(GesturePicker.bindingsFor(data, panel.id)) do
        local slot = GesturePicker.slotLabel(b.slot)
        parts[#parts + 1] = b.section == panel.section_key and slot
            or T(_("%1 (%2)"), slot, GesturePicker.modeLabel(b.section))
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

-- The languages in use, by their own names; nil when none is set
local function languageNames(features)
    local Languages = require("koassistant.core.languages")
    local names = {}
    for _idx, id in ipairs(features.interaction_languages or {}) do names[#names + 1] = Languages.getDisplay(id) end
    if #names > 0 then return table.concat(names, ", ") end
    -- (an install from before the list keeps them as one text)
    local text = features.user_languages
    return type(text) == "string" and text ~= "" and text or nil
end

--- What a topic is set to now, in a few words, for the topic menu and the last
--- window.
function SetupWizard.stateOf(plugin, key)
    local f = feats(plugin)
    if key == "privacy" then
        return require("koassistant.ui.data_access").presetLabel(
            require("koassistant.request.privacy_gates").presetOf(f))
    elseif key == "language" then
        local names = languageNames(f)
        if names then return names end
        local Languages = require("koassistant.core.languages")
        local detected = Languages.detectFromKOReader()
        return detected and T(_("%1 (auto)"), Languages.getDisplay(detected)) or _("not set")
    elseif key == "icons" then
        if f._wizard_font_pending_confirm or (iconsOn(f) and SetupWizard.readFontState() == "restart") then
            return _("on after a restart")
        end
        return iconsOn(f) and _("on") or _("off")
    end
    return (select(2, probeRaw(plugin, key))) or _("not set")
end

-- The last window's lines about a topic: { name, what it is set to }, one for
-- each of the two panels where it is their gestures
local function topicFacts(plugin, key)
    if key ~= "gestures" then
        return { { topicLabel(key), SetupWizard.stateOf(plugin, key),
            as_is = key == "provider" and probeRaw(plugin, key) == true } }
    end
    local facts, data = {}, (readGesturesData(plugin))
    for _idx, panel in ipairs(PANELS) do
        facts[#facts + 1] = { panel.label, panelGestures(data, panel) or _("not set") }
    end
    return facts
end

--========================================================================--
--  The emoji font
--========================================================================--

-- The icons themselves. In the menus' own font they show what every menu
-- shows; from the bundled file they show what it would bring, before it is
-- installed (nil where KOReader cannot open the file).
-- (that font's space is as wide as an icon)
local function iconSample(installed)
    if installed then return { text = SAMPLE } end
    local path = require("koassistant.ui.mark_font")._path("fonts/" .. SetupWizard.FONT_FILE)
    local ok, face = pcall(function() return path and require("ui/font"):getFace(path, 26) end)
    return ok and face and { text = (SAMPLE:gsub(" ", "")), face = face } or nil
end

-- KOAssistant's three icon switches: its menus and buttons, its panels, the
-- marks beside an action's name
local function setIcons(plugin, on)
    local f = feats(plugin)
    f.enable_emoji_icons = on
    f.enable_emoji_panel_icons = on
    f.enable_data_access_indicators = on
    f._wizard_font_pending_confirm = nil
    saveFeats(plugin, f)
    plugin:updateConfigFromSettings()
end

-- The heading of a window about the font: the question it belongs to, or the
-- row in Settings it was opened from (ctx.font_row)
local function fontTitle(ctx)
    return ctx and not ctx.font_row and _("Icons") or _("Emoji font")
end

-- Only where the font could not be put into the running KOReader (drawIcons), or
-- was copied again. In a chain Restart now keeps what is left of it (_wizard_resume): after the restart the icons are looked at
-- and the last window ends the setup. Restart later goes on now, and that look
-- comes at a later start (resumePending). A device that cannot restart itself
-- (Android, a Mac): a chain says nothing here, its last window asks for it.
-- back = the question about the icons, where they were asked about.
local function askRestart(plugin, ctx, done, back)
    local UIManager = require("ui/uimanager")
    local chain = ctx ~= nil and not ctx.single
    -- (apart from what the gestures need: No icons takes this one back)
    if ctx then ctx.font_restart = true end
    local can = require("device"):canRestart()
    if chain and not can then return done(true) end
    local function no() done(true) end
    local row = { { text = can and _("Restart later") or _("OK"), quiet = can, run = no } }
    if back then table.insert(row, 1, { text = _("Back"), quiet = true, run = back }) end
    if can then
        row[#row + 1] = { text = _("Restart now"), run = function()
            if chain then
                local f = feats(plugin)
                -- (a chain that asks everything goes on asking everything; an
                -- update check's own steps are in `steps`)
                f._wizard_resume = { update = ctx.update or false, mark_complete = ctx.mark_complete or false,
                    force = ctx.all or false, steps = ctx.steps, topics = ctx.topics, seen = ctx.seen, tiles = ctx.tiles }
                saveFeats(plugin, f)
            end
            UIManager:broadcastEvent(require("ui/event"):new("Restart"))
        end }
    end
    local words
    if not can then
        words = _("The emoji font is installed. Restart KOReader to use it.")
    elseif chain then
        words = _("The emoji font is installed. KOReader has to restart to use it; the setup then goes on from here.")
    else
        words = _("The emoji font is installed. KOReader has to restart to use it.")
    end
    ask(ctx, { title = fontTitle(ctx), text = words, foot = { row }, back = back or no })
end

-- Install the bundled font into KOReader's fonts folder and enable it as a UI
-- fallback: ONE installer, run by the wizard's Icons step and by the Emoji
-- Font row in Settings (B397). The font is drawn from at once: the wizard's
-- Show icons is on with it, the row goes on to the look at the icons. Where that
-- cannot be, KOReader has to restart (askRestart).
-- opts.wizard = the wizard's session (its restart flag, the look at the icons
-- after a restart); opts.done(installed) runs when the flow's last window
-- closes; opts.back = askRestart's; opts.again = the file is copied once more
-- because the icons do not show: read at the next start.
function SetupWizard.installFont(plugin, opts)
    opts = opts or {}
    local ctx = opts.wizard
    local done = opts.done or function() end
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local lfs = require("libs/libkoreader-lfs")
    local util = require("util")
    local ffiutil = require("ffi/util")

    local src = PLUGIN_DIR .. "/fonts/" .. SetupWizard.FONT_FILE
    local dest_dir = fontInstallDir()
    local dest = dest_dir .. "/" .. SetupWizard.FONT_FILE

    if not lfs.attributes(dest, "mode") then
        if not lfs.attributes(src, "mode") then
            UIManager:show(InfoMessage:new{
                icon = "notice-warning",
                text = _("The bundled emoji font is missing from this build. The wiki's Troubleshooting page has the manual route."),
                dismiss_callback = function() done(false) end,
            })
            return
        end
        util.makePath(dest_dir)
        local err = ffiutil.copyFile(src, dest)
        if err then
            UIManager:show(InfoMessage:new{
                icon = "notice-warning",
                text = T(_("Could not install the font: %1"), tostring(err)),
                dismiss_callback = function() done(false) end,
            })
            return
        end
    end

    -- Register as a UI fallback (KOReader reads this at startup).
    local fallback_added = false
    local list = G_reader_settings:readSetting("font_ui_fallbacks")
    local new_list, reason = SetupWizard.appendFallback(list, dest, SetupWizard.FALLBACK_MAX)
    if new_list then
        G_reader_settings:saveSetting("font_ui_fallbacks", new_list)
        fallback_added = true
    elseif reason == "present" then
        fallback_added = true -- already registered (possibly by the user)
    end

    -- Record what we wrote into KOReader-owned state (precise undo; the
    -- "full reset actually resets" audit reads this).
    local f = feats(plugin)
    f._wizard_font_install = { path = dest, fallback_added = fallback_added }
    logger.info("KOAssistant: emoji font installed at", dest, fallback_added and "and registered" or "(the fallback list is full)")
    if fallback_added and not opts.again and drawIcons() then
        saveFeats(plugin, f)
        if ctx then
            setIcons(plugin, true)
        elseif iconsOn(f) then
            UIManager:show(require("koassistant.ui.notice"):new{ text = _("The emoji font is installed.") })
        else
            SetupWizard.showFontRow(plugin)
        end
        return done(true)
    end
    -- The look at the icons after the restart: for the wizard, and for whoever
    -- has them off (it turns them on)
    if ctx or not iconsOn(f) then
        f._wizard_font_pending_confirm = true
    end
    saveFeats(plugin, f)

    local function restartThen() askRestart(plugin, ctx, done, opts.back) end
    if reason == "cap" then
        UIManager:show(InfoMessage:new{
            icon = "notice-warning",
            text = T(_("The font was installed, but KOReader's additional fallback list is full (limit %1). Uncheck one in KOReader Settings > Device > Additional UI fallback fonts, then check Noto Emoji there."), SetupWizard.FALLBACK_MAX),
            dismiss_callback = restartThen,
        })
        return
    end
    restartThen()
end

-- The install offer outside the wizard (whose Icons step asks by itself): the
-- Emoji Font row in Settings, and the one-time offer when icons are on without a
-- font (note = the row's place, for next time).
function SetupWizard.offerFontInstall(plugin, note)
    ask(nil, {
        title = fontTitle(),
        text = iconsOn(feats(plugin))
            and _("KOAssistant's icons are on, but KOReader has no font for them: they show as empty boxes. Install the one KOAssistant brings (860 KB)?")
            or _("KOAssistant's icons need an emoji font, and KOReader has none. Install the one KOAssistant brings (860 KB)?"),
        note = note,
        rows = { {
            { text = _("Install the font"), run = function() SetupWizard.installFont(plugin) end },
            { text = _("Not now"), quiet = true },
        } },
        modal = true,
    })
end

-- The bundled font copied again over a file that does not work
local function reinstallFont(plugin, ctx, done, back)
    os.remove(fontInstallDir() .. "/" .. SetupWizard.FONT_FILE)
    SetupWizard.installFont(plugin, { wizard = ctx, done = done, back = back, again = true })
end

-- The look at the icons once the font is there. Icons off: a yes turns them
-- on; on already: a no copies the font again.
local function showGlyphTest(plugin, ctx, next_step)
    local on, draft = iconsOn(feats(plugin)), { value = "yes" }
    -- (looked at once: it does not come up at every start)
    local function no()
        local f = feats(plugin)
        if f._wizard_font_pending_confirm then
            f._wizard_font_pending_confirm = nil
            saveFeats(plugin, f)
        end
        next_step()
    end
    question(ctx, {
        title = fontTitle(ctx),
        sample = iconSample(true),
        text = _("Do you see small pictures here, and no empty boxes?"),
        rows = { {
            pick(draft, "yes", on and _("Yes") or _("Yes, turn the icons on")),
            pick(draft, "no", on and _("No, install the font again") or _("No")),
        } },
        modal = true,
    }, { skip = no, next = function()
        if draft.value == "yes" then
            setIcons(plugin, true)
            return next_step()
        end
        if on then return reinstallFont(plugin, ctx, next_step) end
        no()
    end })
end

-- The Emoji Font row of the settings (B397): the install
-- offer while the font is missing, the look at the icons (which turns them on)
-- once KOReader draws them, the restart ask where it could not load the font.
function SetupWizard.showFontRow(plugin)
    local state = SetupWizard.readFontState()
    if state == "restart" and drawIcons() then state = "installed" end
    if state == "installed" then
        return showGlyphTest(plugin, { font_row = true, single = true }, function() end)
    end
    if state == "restart" then
        return askRestart(plugin, nil, function() end)
    end
    SetupWizard.offerFontInstall(plugin)
end

-- Once per install: emoji icons are on but no emoji font is there (B397).
-- Runs from ensureInitialized after the first-run wizard and the language
-- prompt; the stamp is written whatever the answer. Returns true when shown.
function SetupWizard.maybeOfferFont(plugin)
    if not plugin.settings:readSetting("setup_wizard_completed") then
        return false
    end
    local f = feats(plugin)
    if f._emoji_font_offered or not iconsOn(f) then
        return false
    end
    if SetupWizard.readFontState() ~= "missing" then
        return false
    end
    f._emoji_font_offered = true
    saveFeats(plugin, f)
    SetupWizard.offerFontInstall(plugin, later("emoji_font"))
    return true
end

--========================================================================--
--  Steps (each: function(plugin, ctx, next_step); self-skips on its probe
--  unless ctx.force). Nothing is written before Next (Save).
--========================================================================--

-- The day of the newest backup on this device; nil when there is none
local function backupDay()
    local ok, backups = pcall(function()
        return require("koassistant.storage.backup_manager"):new():listBackups()
    end)
    for _idx, backup in ipairs(ok and backups or {}) do
        if not backup.is_restore_point then return os.date("%Y-%m-%d", backup.time) end
    end
    return nil
end

--- The first window. An install with no provider yet and a backup on the
--- device (a reinstall, a new device) is offered the backup instead: the
--- wizard ends there, and the backups have windows of their own.
function SetupWizard.stepWelcome(plugin, ctx, next_step)
    if ctx.single or ctx.update then return next_step() end
    local day = (ctx.force or not SetupWizard.probe(plugin, "provider")) and backupDay() or nil
    ask(ctx, {
        title = _("Welcome to KOAssistant"),
        text = { _("A few short questions set it up. You can go back or skip any of them, and change everything later in Settings."),
            day and T(_("There is a backup from %1 on this device."), day) or nil },
        foot = day and {
            { { text = _("Restore the backup…"), run = function()
                leave(ctx)
                plugin:showRestoreBackupDialog()
            end } },
            { { text = _("Set up fresh"), run = next_step } },
        } or { { { text = _("Start"), run = next_step } } },
    })
end

-- The providers with a key now, from the settings and from apikeys.lua
local function keyedNow(plugin)
    local f = feats(plugin)
    local has_oauth = type(f.openai_codex_oauth) == "table" and next(f.openai_codex_oauth) ~= nil
    return SetupWizard.keyedProviders(f.api_keys, readFileApiKeys(), has_oauth,
        require("koassistant.api.base").isPlaceholderKey)
end

-- Puts a provider in use, with the model it starts with (Ollama has none of its own to
-- name). Nothing is written for the one in use already: it keeps its model.
local function useProvider(plugin, id)
    local f = feats(plugin)
    if require("koassistant.core.config_helper").mainProvider(f) == id then return end
    require("koassistant.request.model_lists").putInUse(f, id,
        id ~= "ollama" and plugin:getEffectiveDefaultModel(id) or nil)
    saveFeats(plugin, f)
    plugin:updateConfigFromSettings()
end

-- A key put into apikeys.lua before the first start has picked no provider,
-- as the first key saved in the app does: while the main provider has none,
-- the one with a key takes its place, and the reader says which where the
-- file holds several.
local function pickFromKeysFile(plugin, ctx, next_step)
    local main = require("koassistant.core.config_helper").mainProvider(feats(plugin))
    if plugin:isProviderConfigured(main) then return next_step() end
    local keyed, draft = keyedNow(plugin), {}
    local function use()
        useProvider(plugin, draft.value)
        next_step()
    end
    if #keyed == 0 then return next_step() end
    if #keyed == 1 then
        draft.value = keyed[1]
        return use()
    end
    local items = {}
    for _idx, id in ipairs(keyed) do items[#items + 1] = pick(draft, id, plugin:getProviderDisplayName(id)) end
    question(ctx, {
        title = _("AI provider"),
        text = _("Your apikeys.lua has keys for these. Which one should answer? You can switch at any time."),
        rows = addPairs({}, items),
        note = later("api_keys"),
    }, { skip = next_step, next = use, ready = function() return draft.value ~= nil end })
end

--- The AI provider: the ten common ones, every other one behind "Other
--- providers…", the OpenAI Subscription. The one that answers now is marked; where
--- none is connected nothing is. Next takes what the marked one still needs (its key,
--- the sign-in) and offers to test it.
function SetupWizard.stepProvider(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "provider") then
        return pickFromKeysFile(plugin, ctx, next_step)
    end
    local common, name_of = {}, {}
    for _idx, choice in ipairs(SetupWizard.PROVIDER_CHOICES) do
        common[choice.id], name_of[choice.id] = true, choice.name
    end
    local function nameOf(id) return name_of[id] or plugin:getProviderDisplayName(id) end
    local main = require("koassistant.core.config_helper").mainProvider(feats(plugin))
    local draft = { value = plugin:isProviderConfigured(main) and main or nil }
    local function isOther() return draft.value ~= nil and not common[draft.value] and draft.value ~= "openai_codex" end
    local list, keyBox  -- the providers (drawn below): a cancelled key entry comes back to them

    -- It answers from now on: does it work? words = what was done
    local function connected(id, words)
        useProvider(plugin, id)
        local rows = { { { text = _("Test Model"), stays = true, run = function()
            plugin:testModel(id, plugin:getCurrentModel())
        end } } }
        if id == "ollama" then
            table.insert(rows, 1, { { text = _("Set its address…"), stays = true, run = function() plugin:showOllamaServerManager() end } })
        end
        for _idx, keyed in ipairs(keyedNow(plugin)) do
            if keyed == id and id ~= "openai_codex" then
                rows[#rows + 1] = { { text = _("Change the API key…"), run = function()
                    keyBox(id, function() connected(id, words) end)
                end } }
            end
        end
        question(ctx, {
            title = _("AI provider"),
            text = { words, _("A few small requests show whether it works.") },
            rows = rows,
        }, { back = list, next = next_step })
    end

    -- Its words after Save come here (quiet); with none the key was cleared
    keyBox = function(id, cancel)
        plugin:showApiKeyDialog(id, nameOf(id), false, function(saved)
            if not saved then return list() end
            connected(id, saved)
        end, nil, cancel, true)
    end

    local function connect()
        local id = draft.value
        if id == "ollama" then
            -- no key: where it runs is what it needs
            return connected(id, _("Ollama needs no API key. It is looked for on this device (localhost:11434); for one on a computer in your network, set its address."))
        elseif plugin:isProviderConfigured(id) then
            return connected(id, T(_("%1 is connected."), nameOf(id)))
        elseif id == "openai_codex" then
            -- The sign-in owns the screen from here (its dialog is modal); the chain
            -- goes on once it is done, and comes back to the list when cancelled
            return require("koassistant.api.openai_codex_oauth").startInteractiveConnect(plugin, function(signed_in)
                if signed_in then next_step() else list() end
            end)
        end
        keyBox(id, list)
    end
    local go = { skip = next_step, next = connect, word = _("Next"), ready = function() return draft.value ~= nil end }

    -- Every other provider, the reader's own with them, by display name
    local function showOthers()
        local others, items = {}, {}
        for _idx, id in ipairs(require("koassistant.request.model_lists").getAllProviders()) do
            if not common[id] and id ~= "openai_codex" then others[#others + 1] = { id = id, name = nameOf(id) } end
        end
        for _idx, own in ipairs(plugin:getCustomProviders()) do
            others[#others + 1] = { id = own.id, name = nameOf(own.id) }
        end
        table.sort(others, function(x, y) return x.name:lower() < y.name:lower() end)
        for i, other in ipairs(others) do items[i] = pick(draft, other.id, other.name) end
        question(ctx, {
            title = _("Other providers"),
            text = T(_("One that is not here, or a server of your own, is added in %1."), settingPath("api_keys")),
            rows = addPairs({}, items),
        }, { back = list, skip = go.skip, next = go.next, word = go.word, ready = go.ready })
    end

    list = function()
        local names, items = {}, {}
        for _idx, id in ipairs(keyedNow(plugin)) do names[#names + 1] = plugin:getProviderDisplayName(id) end
        for i, choice in ipairs(SetupWizard.PROVIDER_CHOICES) do items[i] = pick(draft, choice.id, choice.name) end
        local rows = addPairs({}, items)
        rows[#rows + 1] = { {
            text = function() return isOther() and T(_("Other provider: %1"), nameOf(draft.value)) or _("Other providers…") end,
            on = function() if isOther() then return true end end,
            run = showOthers,
        } }
        rows[#rows + 1] = { pick(draft, "openai_codex", _("OpenAI Subscription (no API key)")) }
        question(ctx, {
            title = #names > 0 and _("AI provider") or _("Connect an AI provider"),
            text = #names > 0
                and T(_("Connected: %1. The marked one answers you; the next window asks for its API key if it has none yet."), table.concat(names, ", "))
                or _("Which one should answer you? The next window takes its API key and says where to get it."),
            rows = rows,
            note = later("api_keys"),
        }, go)
    end
    list()
end

-- The three presets of the question model (ruling 10 of 2026-10-14): one
-- value for every kind of data; "Allow everything" includes book text. In an
-- update check the step is also the notice that every kind is on Ask now.
function SetupWizard.stepPrivacy(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "privacy") then
        return next_step()
    end
    local DataAccess = require("koassistant.ui.data_access")
    local f = feats(plugin)
    if ctx.update and f._privacy_notice_pending then
        f._privacy_notice_pending = nil
        saveFeats(plugin, f)
    end
    local now = require("koassistant.request.privacy_gates").presetOf(f)
    local draft, show = { value = now or "custom" }, nil
    local function write()
        if draft.value == "custom" then return next_step() end
        plugin:applyPrivacyPresetQuietly(draft.value)
        if draft.value ~= "minimal" then return next_step() end
        -- what this one's name does not say
        question(ctx, {
            title = _("Everything is blocked"),
            text = {
                T(_("Your question, the text you select and the book information (%1) still go with a request."),
                    require("koassistant.books.book_settings").bookInfoLabel(feats(plugin).book_info_in_chat or "basic")),
                _("Reading position is off too: spoiler protection does not know where you are in a book."),
            },
        }, { back = show, next = next_step })
    end
    show = function()
        local rows = {
            { pick(draft, "default", DataAccess.presetLabel("default")) },
            { pick(draft, "full", DataAccess.presetLabel("full")), pick(draft, "minimal", DataAccess.presetLabel("minimal")) },
        }
        -- (values set one by one match none of the three)
        if not now then
            table.insert(rows, 1, { pick(draft, "custom", T(_("Keep as it is: %1"), DataAccess.presetLabel(now))) })
        end
        question(ctx, {
            title = _("Privacy"),
            text = ctx.update and {
                _("New: KOAssistant asks you the first time an action needs your highlights, notes, notebook, the book's text, your library or reading statistics."),
                _("Your books' own settings and your trusted providers are as they were."),
            } or {
                _("Some actions use more than the words you select: your highlights, notes, notebook, the book's text, your library or reading statistics. May they go to your AI provider?"),
                _("Default (Ask) asks you the first time an action needs one of them."),
            },
            rows = rows,
            note = later("privacy_data"),
        }, { skip = next_step, next = write })
    end
    show()
end

--- The languages the reader uses, as many as they like, KOReader's own ticked where
--- none is set; and which of them the AI answers in. Both are written as Settings →
--- Language writes them.
function SetupWizard.stepLanguage(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "language") then
        return next_step()
    end
    local Languages = require("koassistant.core.languages")
    local own, f = Languages.detectFromKOReader() or "English", feats(plugin)
    local ticked, answer = {}, plugin:getEffectivePrimaryLanguage() or own
    for _idx, id in ipairs(f.interaction_languages or {}) do ticked[#ticked + 1] = id end
    if #ticked == 0 then
        -- (an install from before the list keeps them as one text)
        for name in (f.user_languages or ""):gmatch("[^,]+") do
            local id = name:match("^%s*(.-)%s*$")
            if id ~= "" then ticked[#ticked + 1] = id end
        end
    end
    if #ticked == 0 then ticked[1] = answer end
    local function place(id)
        for i, one in ipairs(ticked) do
            if one == id then return i end
        end
    end

    -- The ones in use first, then KOReader's own and English, then all the others
    local ids, items = {}, {}
    local function add(id)
        if ids[id] then return end
        ids[id] = true
        items[#items + 1] = { text = Languages.getDisplay(id), box = true, stays = true,
            on = function() return place(id) ~= nil end,
            run = function()
                local i = place(id)
                if i then table.remove(ticked, i) else ticked[#ticked + 1] = id end
                if not place(answer) then answer = ticked[1] end
            end }
    end
    for _idx, id in ipairs(ticked) do add(id) end
    add(own)
    add("English")
    for _idx, lang in ipairs(Languages.REGULAR) do add(lang.id) end

    question(ctx, {
        title = _("Language"),
        text = _("Tick every language you use. The AI answers in the one named at the bottom, or in another ticked one when you write in it."),
        rows = addPairs({}, items),
        note = later("ai_language_settings"),
        foot = { { {
            text = function() return T(_("Answer Language: %1"), answer and Languages.getDisplay(answer) or _("not set")) end,
            quiet = true, stays = true,
            enabled = function() return #ticked > 1 end,
            run = function() answer = ticked[place(answer) % #ticked + 1] end,
        } } },
    }, { skip = next_step, ready = function() return #ticked > 0 end, next = function()
        f = feats(plugin)
        f.interaction_languages, f.primary_language = ticked, answer
        f.user_languages = table.concat(ticked, ", ")  -- backward compat
        saveFeats(plugin, f)
        plugin:updateConfigFromSettings()
        next_step()
    end })
end

--- The icons, the last question. "Show icons" is marked from the start, unless the
--- reader has said No (the maintainer, 2026-12-29: "basically we are informing the user
--- that we use these icons, and they can say no"). Next turns them on at once, and brings
--- the font where KOReader has none that draws them.
function SetupWizard.stepIcons(plugin, ctx, next_step)
    local f = feats(plugin)
    local font_state = SetupWizard.readFontState()
    if f._wizard_font_pending_confirm and font_state == "installed" then
        -- after the restart an install asked for
        return showGlyphTest(plugin, ctx, next_step)
    end
    if not ctx.force and SetupWizard.probe(plugin, "icons") then
        return next_step()
    end
    if ctx.update and not f._emoji_font_offered then
        -- The start-time offer (maybeOfferFont) is this step's job now
        f._emoji_font_offered = true
        saveFeats(plugin, f)
    end
    -- (registered since KOReader started, by hand for one: it is drawn from now on)
    if font_state == "restart" and drawIcons() then font_state = "installed" end
    local on, decided = iconsOn(f), (probeRaw(plugin, "icons"))
    -- (icons are off until their font is there; a stored No stays)
    local draft = { value = (on or f._wizard_font_pending_confirm or not decided) and "on" or "off" }
    local function again()
        ctx.force = true
        SetupWizard.stepIcons(plugin, ctx, next_step)
    end
    local function write()
        if draft.value == "off" then
            -- No icons is an answer too (B946): stored, so that no later update check
            -- asks again
            ctx.font_restart = nil
        elseif draft.value == "again" then
            return reinstallFont(plugin, ctx, next_step, again)
        elseif font_state == "missing" then
            return SetupWizard.installFont(plugin, { wizard = ctx, done = next_step, back = again })
        elseif font_state == "restart" then
            -- there, but KOReader has not loaded it yet
            local ff = feats(plugin)
            ff._wizard_font_pending_confirm = true
            saveFeats(plugin, ff)
            return askRestart(plugin, ctx, next_step, again)
        end
        setIcons(plugin, draft.value == "on")
        next_step()
    end
    local text = { _("KOAssistant marks its menus, buttons and panels with small icons like these.") }
    if font_state == "missing" then
        -- (the icons above are drawn from our own file, so nothing here says that they cannot be shown)
        text = on and { _("KOAssistant's icons are on, but in the menus they show as empty boxes: KOReader has no font for them. KOAssistant brings its own (860 KB). Show icons adds it to KOReader.") }
            or { text[1], _("KOAssistant brings its own small font for them (860 KB). Show icons adds it to KOReader.") }
    elseif font_state == "restart" then
        text[2] = _("Their font is installed. KOReader has to restart to use it.")
    end
    local rows = { { pick(draft, "on", _("Show icons")), pick(draft, "off", _("No icons")) } }
    if on and font_state == "installed" then
        rows[#rows + 1] = { pick(draft, "again", _("Empty boxes? Install the font again")) }
    end
    question(ctx, {
        title = _("Icons"),
        sample = iconSample(font_state == "installed"),
        text = text,
        rows = rows,
        note = later("emoji_settings"),
    }, { skip = next_step, next = write })
end

-- The (KOA) mark on KOAssistant's buttons (B511; the maintainer 2026-10-19:
-- "useful if you have many plugins that add buttons"): one answer writes the
-- three per-surface keys. A CONFIGURE step the welcome leaves out
-- (NOT_IN_WELCOME): the topic menu, Run everything, and the update check once
-- for a reader who never touched the boxes.
function SetupWizard.stepMarks(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "marks") then
        return next_step()
    end
    local Constants = require("koassistant.core.constants")
    local now = SetupWizard.marksMode(feats(plugin))
    local draft = { value = now or "mixed" }
    -- what the three settings store for each
    local STORED = { all = true, same_name = Constants.KOA_SAME_NAME, none = false }
    local rows = {
        { pick(draft, "same_name", _("Only names KOReader has too: Translate (KOA)")) },
        { pick(draft, "all", _("Every button: Explain (KOA)")) },
        { pick(draft, "none", _("No mark")) },
    }
    if not now then
        table.insert(rows, 1, { pick(draft, "mixed", T(_("Keep as it is: %1"), SetupWizard.stateOf(plugin, "marks"))) })
    end
    question(ctx, {
        title = _("Button marks"),
        text = {
            _("KOAssistant adds buttons to KOReader's highlight menu, dictionary window and file menu. A (KOA) at the end of a name tells them from KOReader's own."),
            _("On every button, it also tells them from other plugins' buttons."),
        },
        rows = rows,
    }, { skip = next_step, next = function()
        if draft.value ~= "mixed" then
            local f = feats(plugin)
            for _surface, key in pairs(Constants.KOA_SUFFIX_KEYS) do f[key] = STORED[draft.value] end
            saveFeats(plugin, f)
            logger.dbg("KOAssistant wizard: button marks", draft.value)
        end
        next_step()
    end })
end

-- KOAssistant's selection menu in KOReader's own windows (B795; the
-- maintainer, 2026-11-30: off by default, asked once). One answer writes the
-- switch of Menus & Buttons and the stamp its probe reads. A CONFIGURE step
-- the welcome leaves out (NOT_IN_WELCOME): the topic menu, Run everything, and
-- the update check of 0.26.0. The step says what the menu gives and names
-- turning it on as the recommended answer; the default stays off (B826).
function SetupWizard.stepSelection(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "selection") then
        return next_step()
    end
    local f = feats(plugin)
    local draft = { value = f.enhance_text_selection == true or not SetupWizard.probeSelectionF(f) }
    question(ctx, {
        title = topicLabel("selection"),
        text = {
            _("Text you select in a KOAssistant window opens a small menu: Copy, Dictionary, Wikipedia, Translate and your actions."),
            _("KOReader's dictionary window, text viewers and footnotes can have it too. A single word is still looked up."),
        },
        rows = {
            { pick(draft, true, _("In KOReader's windows too (recommended)")) },
            { pick(draft, false, _("Only in KOAssistant's windows")) },
        },
        note = later("window_selection"),
    }, { skip = next_step, next = function()
        f = feats(plugin)
        f.enhance_text_selection = draft.value
        f._selection_menu_decided = true
        saveFeats(plugin, f)
        logger.dbg("KOAssistant wizard: selection menu in KOReader's windows", draft.value and "on" or "off")
        next_step()
    end })
end

-- What a long press on a word brings up (B1009, B1063, B1196), in the names Settings
-- has: KOReader's dictionary in its own window or in the Minimal Popup, or the
-- Dictionary Bypass with its action. One answer writes the two switches it stands for
-- and the stamp its probe reads. A CONFIGURE step: the welcome chain, the topic menu,
-- and the update check of 0.27.0, the chain and the check only where it has something
-- to ask (SetupWizard.applies). KOReader's own way is named as KOReader is set now, and
-- an answer this install cannot have is left out, with a sentence for what it needs.
function SetupWizard.stepDictionary(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "dictionary") then
        return next_step()
    end
    local LongPress = require("koassistant.core.long_press")
    local koreader = LongPress.read(G_reader_settings)
    local stored = feats(plugin).dictionary_bypass_action or "quick_define"
    local draft, show = { value = LongPress.wordPlace(feats(plugin)), action = stored }, nil
    local function write()
        local f = feats(plugin)
        if draft.value == "ai" and draft.action ~= stored then f.dictionary_bypass_action = draft.action end
        local switched = LongPress.setWordPlace(f, draft.value)
        saveFeats(plugin, f)
        plugin:updateConfigFromSettings()
        logger.dbg("KOAssistant wizard: a long-pressed word goes to", draft.value)
        if switched then plugin:syncDictionaryBypass() end
        -- (KOReader's own Long-press action can keep the bypass from running)
        if draft.value == "ai" then return plugin:warnIfLongPressBlocks("dictionary", next_step) end
        next_step()
    end
    -- Every action the bypass can run: a second page of the same question
    local function showActions()
        local items = {}
        for i, action in ipairs(plugin:buildDictionaryBypassActionMenu()) do
            items[i] = { text = action.text, stays = true, on = function() return draft.action == action.action_id end,
                run = function() draft.value, draft.action = "ai", action.action_id end }
        end
        question(ctx, {
            title = _("Dictionary Bypass"),
            text = _("Which action should run on the word?"),
            rows = addPairs({}, items),
        }, { back = show, skip = next_step, next = function()
            draft.value = "ai"
            write()
        end })
    end
    show = function()
        local function choice(place)
            return { pick(draft, place, function() return SetupWizard.wordPlaces(plugin, draft.action)[place] end) }
        end
        local text, rows = {}, { choice("window") }
        if (SetupWizard.dictionariesInUse(plugin) or 0) < 1 then
            text[1] = _("No dictionary is in use in KOReader yet: its Search menu adds one (Settings, then Dictionary settings).")
        elseif LongPress.looksUp(koreader) then
            text[1] = _("KOReader's dictionary sends nothing to an AI.")
            rows[2] = choice("popup")
        else
            text[1] = _("KOReader is set not to look up a word at a long press, so its dictionary is not among the choices.")
        end
        if probeRaw(plugin, "provider") == true then
            text[2] = SetupWizard.sendsSentence(plugin)
                and _("Dictionary Bypass runs an action on the word instead: one request for each word, with its sentence.")
                or _("Dictionary Bypass runs an action on the word instead: one request for each word.")
            rows[#rows + 1] = choice("ai")
            rows[#rows + 1] = { { text = _("Another action for the bypass…"), run = showActions } }
        else
            text[2] = _("Dictionary Bypass runs an action on the word instead. It needs an AI provider first.")
        end
        question(ctx, { title = topicLabel("dictionary"), text = text, rows = rows, note = later("dictionary_settings") },
            { skip = next_step, next = write })
    end
    show()
end

--- The tiles of Quick Settings (B501): since v0.27 it comes with another set. A list
--- the reader had arranged was kept, and this asks which it should be.
function SetupWizard.stepPanels(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "panels") then
        return next_step()
    end
    local PanelStore = require("koassistant.ui.panel_store")
    -- (ctx.tiles: the reader's own, kept while they can still come back to this question)
    local draft = { value = ctx.tiles and "new" or "mine" }
    question(ctx, {
        title = topicLabel("panels"),
        text = {
            _("The panel has a new, shorter set of tiles: what you change while reading. Behind Browse… and More Settings… is the rest. Long-press a tile to move or remove it."),
            _("You had arranged yours, so it is as you left it. The new set would take its place."),
        },
        rows = {
            { pick(draft, "mine", _("Keep mine")) },
            { pick(draft, "new", _("Use the new tiles")) },
        },
    }, { skip = next_step, next = function()
        local f = feats(plugin)
        if draft.value == "new" and not ctx.tiles then
            ctx.tiles = PanelStore.reset(f, "quick_settings")
        elseif draft.value == "mine" and ctx.tiles then
            PanelStore.restore(f, "quick_settings", ctx.tiles)
            ctx.tiles = nil
        end
        f._panels_decided = true
        saveFeats(plugin, f)
        logger.dbg("KOAssistant wizard: Quick Settings keeps", draft.value == "new" and "the new tiles" or "the reader's own")
        next_step()
    end })
end

-- The corner both panels are suggested on
local CORNER = "tap_right_bottom_corner"

--- Open it with a gesture (B489, B1196): the suggested corner for both panels, marked
--- from the start where it is free and neither has a gesture yet, and a row per panel that
--- opens the gesture picker (every KOReader gesture, a taken one replaceable after a
--- confirm). The picker works on a copy of KOReader's gestures: Next takes over what
--- changed in it.
function SetupWizard.stepGestures(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "gestures") then
        return next_step()
    end
    local GesturePicker = require("koassistant.ui.gesture_picker")
    local stored = GesturePicker.access(plugin)
    if not GesturePicker.ready(stored) then
        -- gestures.lua not initialized yet (Gestures plugin never ran?):
        -- don't invent its file shape; point at the manual route.
        question(ctx, {
            title = _("Open it with a gesture"),
            text = T(_("KOAssistant's two panels can open with a gesture. KOReader's gestures are not ready yet: set them later in %1."),
                settingPath("gestures_screen")),
        }, { next = next_step })
        return
    end
    local draft = require("util").tableDeepCopy(stored)
    local on_draft = { ui = { gestures = { settings = { data = draft, flush = function() end } } } }

    -- What the corner is for a panel: "free", "mine" or "taken" (the picker's plan)
    local function corner(data, panel)
        return GesturePicker.plan((data[panel.section_key] or {})[CORNER], panel.id)
    end
    local function both(data, state) return corner(data, PANELS[1]) == state and corner(data, PANELS[2]) == state end
    local function setCorner(on)
        for _idx, panel in ipairs(PANELS) do
            local change = on and GesturePicker.assign or GesturePicker.remove
            change(on_draft, panel.section_key, CORNER, panel.id)
        end
    end
    if both(stored, "free") and not panelGestures(stored, PANELS[1]) and not panelGestures(stored, PANELS[2]) then
        setCorner(true)
    end

    -- Every gesture a panel has in `from` and not in `other`
    local function missing(from, other, panel, change)
        for _idx, b in ipairs(GesturePicker.bindingsFor(from, panel.id)) do
            local entry = (other[b.section] or {})[b.slot]
            if not (type(entry) == "table" and entry[panel.id])
                and change(plugin, b.section, b.slot, panel.id, { wizard = ctx }) == "restart" then
                ctx.restart_needed = true
            end
        end
    end
    local function write()
        for _idx, panel in ipairs(PANELS) do
            missing(stored, draft, panel, GesturePicker.remove)
            missing(draft, stored, panel, GesturePicker.assign)
        end
        next_step()
    end

    local function show()
        local rows = {}
        if corner(stored, PANELS[1]) ~= "taken" and corner(stored, PANELS[2]) ~= "taken" then
            rows[1] = { { text = _("Tap bottom-right corner for both (recommended)"), box = true, stays = true,
                on = function() return both(draft, "mine") end,
                run = function() setCorner(not both(draft, "mine")) end } }
        end
        for _idx, panel in ipairs(PANELS) do
            rows[#rows + 1] = { {
                text = function() return T(_("%1: %2"), panel.label, panelGestures(draft, panel) or _("not set")) end,
                run = function()
                    GesturePicker.show({
                        plugin = on_draft, action_id = panel.id, action_label = panel.label,
                        section_key = panel.section_key, wizard = ctx,
                        on_done = function(slot)
                            -- (a pick takes the place of the corner that was only suggested)
                            if slot and slot ~= CORNER and corner(stored, panel) ~= "mine" then
                                GesturePicker.remove(on_draft, panel.section_key, CORNER, panel.id)
                            end
                            show()
                        end,
                        on_cancel = show,
                    })
                end,
            } }
        end
        question(ctx, {
            title = _("Open it with a gesture"),
            text = {
                _("KOAssistant comes with two panels: Quick Actions while you read, Quick Settings in the file browser. Tap one to pick another gesture."),
                _("With the gear at the top of a panel you rearrange it and make panels of your own, each with its gesture."),
            },
            rows = rows,
            note = later("all_panels"),
        }, { skip = next_step, next = write })
    end
    show()
end

--- The automatic backup (B1128): off until the reader has answered (Weekly is marked for
--- whoever has picked nothing yet). An answer is a pick of the row in Backup, Sync & Reset
--- and does what a pick there does: the first backup is made right away, in the background. A
--- CONFIGURE step: the welcome chain, the topic menu, and the update check of
--- 0.27.0 where nothing was picked yet (applies).
function SetupWizard.stepBackup(plugin, ctx, next_step)
    if not ctx.force and SetupWizard.probe(plugin, "backup") then
        return next_step()
    end
    local now = feats(plugin).auto_backup
    local draft = { value = now or "weekly" }
    question(ctx, {
        title = topicLabel("backup"),
        text = {
            _("KOAssistant can back up your settings, chats, X-Rays, saved results and notebooks automatically, so that you can go back if something goes wrong."),
            _("It keeps the last three backups on this device, without your API keys."),
        },
        rows = {
            { pick(draft, "weekly", _("Weekly (recommended)")) },
            { pick(draft, "daily", _("Daily")), pick(draft, "monthly", _("Monthly")) },
            { pick(draft, "off", _("No automatic backup")) },
        },
        note = later("auto_backup"),
    }, { skip = next_step, next = function()
        if draft.value ~= now then
            local f = feats(plugin)
            f.auto_backup = draft.value
            saveFeats(plugin, f)
            logger.dbg("KOAssistant wizard: automatic backup", draft.value)
            require("koassistant.ui.settings_schema"):getItemById("auto_backup").on_change(draft.value, plugin)
        end
        next_step()
    end })
end

--- The one thing to do first, the last words of a first setup (pure; B1063):
--- an answer about a sentence, on the page or in the next book opened.
function SetupWizard.tryLine(has_provider, in_book)
    if not has_provider then
        return T(_("Nothing answers yet: connect an AI provider under More choices… or in %1."), settingPath("api_keys"))
    end
    if in_book then return _("Try it: select a sentence on the page (long-press and drag) and tap Explain.") end
    return _("Try it: open a book, select a sentence (long-press and drag) and tap Explain.")
end

--- The last window: what every question of this chain stands at now, what to
--- do first, and the stamps.
function SetupWizard.stepFinish(plugin, ctx, next_step)
    if ctx.single then
        if next_step then next_step() end
        return
    end
    -- The stamps: this version's check is done (either face), and the
    -- completion flag the release passes
    local f = feats(plugin)
    f._wizard_version = SetupWizard.baseVersion(SetupWizard.thisVersion())
    f._wizard_new_install = nil
    saveFeats(plugin, f)
    if ctx.mark_complete then
        plugin.settings:saveSetting("setup_wizard_completed", true)
        plugin.settings:flush()
    end

    local facts, after = {}, {}
    for _idx, key in ipairs(ctx.topics or {}) do
        for _j, fact in ipairs(topicFacts(plugin, key)) do facts[#facts + 1] = fact end
    end
    -- (an update check's reader knows where the plugin is)
    if not ctx.update then
        after[1] = SetupWizard.tryLine(probeRaw(plugin, "provider") == true,
            plugin.ui ~= nil and plugin.ui.document ~= nil)
        after[2] = _("Quick Settings has more tiles than you may need. Long-press one to move or remove it.")
    end
    if ctx.restart_needed or ctx.font_restart then after[#after + 1] = _("Restart KOReader to finish.") end
    question(ctx, {
        title = ctx.update and _("Update check complete") or _("Setup complete"),
        facts = facts,
        after = after,
        note = _("Settings → Setup Wizard changes any of this later."),
        rows = {
            -- Everything the wizard can set, what it did not ask too
            { { text = _("More choices…"), run = function()
                leave(ctx)
                SetupWizard.showTopicMenu(plugin)
            end } },
            -- The panel where everything just set up is changed later (the
            -- maintainer, 2026-12-02; it offered a general chat, which is
            -- not what a reader came to set the plugin up for)
            { { text = _("Open Quick Settings"), run = function()
                leave(ctx)
                plugin:onKOAssistantAISettings()
            end } },
        },
    }, { next = function() leave(ctx) end, word = _("Done") })
end

--========================================================================--
--  Runners
--========================================================================--

-- The icons come last: a KOReader that has no room for their font while it runs has
-- to restart, which then ends the setup instead of cutting it (B1063).
local CHAIN = {
    { key = "welcome",  fn = function(...) return SetupWizard.stepWelcome(...) end },
    { key = "provider", fn = function(...) return SetupWizard.stepProvider(...) end },
    { key = "privacy",  fn = function(...) return SetupWizard.stepPrivacy(...) end },
    { key = "language", fn = function(...) return SetupWizard.stepLanguage(...) end },
    { key = "dictionary", fn = function(...) return SetupWizard.stepDictionary(...) end },
    { key = "selection", fn = function(...) return SetupWizard.stepSelection(...) end },
    { key = "marks",    fn = function(...) return SetupWizard.stepMarks(...) end },
    { key = "panels",   fn = function(...) return SetupWizard.stepPanels(...) end },
    { key = "gestures", fn = function(...) return SetupWizard.stepGestures(...) end },
    { key = "backup",   fn = function(...) return SetupWizard.stepBackup(...) end },
    { key = "icons",    fn = function(...) return SetupWizard.stepIcons(...) end },
    { key = "finish",   fn = function(...) return SetupWizard.stepFinish(...) end },
}

-- The steps that ask something: the topics
local PROBED = { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true,
    dictionary = true, panels = true, gestures = true, backup = true }

-- opts: force (run every step), mark_complete (write the completion flag at
-- the finish step: the first interaction passes this; dev runs never do),
-- update (the update check: the steps in opts.steps, forced, plus whatever
-- is not set up yet; SetupWizard.shouldRun), steps (the update check's step
-- keys, SetupWizard.updateStepsFor read BEFORE the stamp is written: the
-- caller hands them over, and a chain cut by a restart keeps them), from (the
-- step to resume at after that restart), topics, seen and tiles (the chain's own
-- records of before it, below).
-- The questions stand on a plain page (ctx.page) until the last window closes.
function SetupWizard.runChain(plugin, opts)
    opts = opts or {}
    local only
    if opts.update then
        only = {}
        for _idx, k in ipairs(opts.steps or {}) do only[k] = true end
    end
    -- What the steps work with: force (this step asks although it is set), all (every
    -- step does), step (how far along: this question's number and how many there are,
    -- counted anew at each one, since an answer can add or spare one), back (opens the
    -- question before; nil at the first one), topics (the steps gone through, for the last
    -- window), seen (those that showed a window: `ask`)
    local ctx = {
        force = opts.force or false,
        all = opts.force or false,
        update = opts.update or false,
        mark_complete = opts.mark_complete or false,
        steps = opts.steps,
        topics = opts.topics or {},
        seen = opts.seen or {},
        tiles = opts.tiles,
        restart_needed = false,
        page = require("koassistant.ui.question_window").page(_("KOAssistant Setup Wizard")),
    }
    require("ui/uimanager"):show(ctx.page)
    -- Whether a step runs, whether forced, and whether it asks: a step whose
    -- question is answered already passes by itself, but for one that was asked in this
    -- chain, which comes again when the reader goes back and forth. provider_to_come: the
    -- question about the provider is still open, and most answer it.
    local function decide(step, provider_to_come)
        if ctx.seen[step.key] then return true, true, true end
        local topic = PROBED[step.key]
        local configured = topic and SetupWizard.probe(plugin, step.key) or false
        local run, forced = SetupWizard.shouldRun(step.key, { update = ctx.update, only = only, force = opts.force }, configured)
        if run and not SetupWizard.applies(plugin, step.key, ctx.update, provider_to_come) then run = false end
        return run, forced, run and topic and (forced or not configured) or false
    end
    local function open(i)
        local step = CHAIN[i]
        if not step then return leave(ctx) end
        local run, forced, asks = decide(step)
        local function next_step() open(i + 1) end
        logger.dbg("KOAssistant wizard: step", step.key, run and (forced and "run, forced" or "run") or "skip")
        if not run then return next_step() end
        local at, left, listed = asks and 1 or 0, 0, not PROBED[step.key]
        ctx.back = nil
        for j, other in ipairs(CHAIN) do
            if j < i and ctx.seen[other.key] then
                at = at + 1
                ctx.back = function() open(j) end
            elseif j > i and select(3, decide(other, step.key == "welcome" or step.key == "provider")) then
                left = left + 1
            end
        end
        for _idx, key in ipairs(ctx.topics) do listed = listed or key == step.key end
        if not listed then ctx.topics[#ctx.topics + 1] = step.key end
        ctx.step = { at = at, of = at + left }
        ctx.key, ctx.force = PROBED[step.key] and step.key, forced
        local ok, err = pcall(step.fn, plugin, ctx, next_step)
        if not ok then
            logger.warn("KOAssistant wizard: step", step.key, "failed:", err)
            next_step()
        end
    end
    local first = 1
    for i, step in ipairs(CHAIN) do
        if step.key == opts.from then first = i end
    end
    open(first)
end

--- At start, before the face (main.lua checkSetupWizard): a chain cut by
--- the font install's Restart now resumes at the icons step (the look at the
--- icons, then the last window); a font installed with Restart later gets that
--- look alone once KOReader has loaded the font. True when it took the start.
function SetupWizard.resumePending(plugin)
    local UIManager = require("ui/uimanager")
    local f = feats(plugin)
    local resume = f._wizard_resume
    if type(resume) == "table" then
        f._wizard_resume = nil
        saveFeats(plugin, f)
        logger.dbg("KOAssistant wizard: resuming the chain at icons", resume.update and "(update)" or "(fresh)")
        local function list(value) return type(value) == "table" and value or nil end
        UIManager:nextTick(function()
            SetupWizard.runChain(plugin, { update = resume.update == true,
                mark_complete = resume.mark_complete == true, force = resume.force == true, from = "icons",
                steps = list(resume.steps), topics = list(resume.topics), seen = list(resume.seen), tiles = list(resume.tiles) })
        end)
        return true
    end
    if f._wizard_font_pending_confirm and SetupWizard.readFontState() == "installed" then
        logger.dbg("KOAssistant wizard: the look at the icons after the font's restart")
        UIManager:nextTick(function()
            SetupWizard.stepIcons(plugin, { force = true, single = true }, refreshPanel)
        end)
        return true
    end
    return false
end

-- What a topic is set to, short enough for its row in the topic menu
local function rowState(plugin, key)
    -- (each panel's gestures are too long for it)
    if key == "gestures" then return (select(2, probeRaw(plugin, key))) end
    if key ~= "dictionary" then return SetupWizard.stateOf(plugin, key) end
    local LongPress = require("koassistant.core.long_press")
    local place = LongPress.wordPlace(feats(plugin))
    if place == "popup" then return _("Minimal Popup") end
    if place == "ai" then return _("Dictionary Bypass") end
    return LongPress.looksUp(LongPress.read(G_reader_settings)) and _("Dictionary Window") or _("As set in KOReader")
end

--- Every topic with what it is set to; a tap asks its question again.
function SetupWizard.showTopicMenu(plugin)
    local rows = {}
    for _idx, step in ipairs(CHAIN) do
        -- (the question about a kept list is there for whoever has one)
        if PROBED[step.key] and (step.key ~= "panels" or SetupWizard.applies(plugin, "panels", true)) then
            local state = rowState(plugin, step.key)
            if (probeRaw(plugin, step.key)) then
                state = T(_("✓ %1"), state)
            elseif step.key ~= "panels" and not (step.key == "icons" and feats(plugin)._wizard_font_pending_confirm) then
                -- (a panel always holds some tiles: its row says whose they are)
                state = _("not set")
            end
            rows[#rows + 1] = { {
                text = topicLabel(step.key) .. ": " .. state,
                align = "left", quiet = true,
                run = function()
                    step.fn(plugin, { force = true, single = true }, function()
                        refreshPanel()
                        SetupWizard.showTopicMenu(plugin)
                    end)
                end,
            } }
        end
    end
    rows[#rows + 1] = { { text = _("Run everything"), quiet = true, run = function() SetupWizard.runChain(plugin, { force = true }) end } }
    rows[#rows + 1] = { { text = _("Close"), quiet = true } }
    ask(nil, { title = _("Setup Wizard"), text = _("Tap a topic to set it up again."), rows = rows })
end

--- The CONFIGURE steps an update check asks about beyond the ones its
--- releases list: those this install has not set, in the chain's order, by
--- the chain's own rule (shouldRun). keys = the listed steps
--- (SetupWizard.updateStepsFor). The update note names them (B946).
function SetupWizard.unsetSteps(plugin, keys)
    local only = {}
    for _idx, k in ipairs(keys or {}) do only[k] = true end
    local out = {}
    for _idx, step in ipairs(CHAIN) do
        if PROBED[step.key] and not only[step.key] and SetupWizard.applies(plugin, step.key, true) then
            local configured = SetupWizard.probe(plugin, step.key) and true or false
            if SetupWizard.shouldRun(step.key, { update = true, only = only }, configured) then
                out[#out + 1] = step.key
            end
        end
    end
    return out
end

--- The update check's opening note (the second face): what changed since
--- this install's last check (the steps of every release in between,
--- SetupWizard.updateStepsFor) and what Check now asks besides (the steps
--- not set), Check now or Later. Both write the stamp (once per release,
--- never nagging) and clear the privacy notice, which the note carries.
function SetupWizard.runUpdate(plugin)
    local version = SetupWizard.baseVersion(SetupWizard.thisVersion())
    -- read before the stamp is written: afterwards nothing is due any more
    local keys = SetupWizard.updateStepsFor(feats(plugin)._wizard_version, version, SetupWizard.UPDATE_STEPS,
        function(key) return SetupWizard.applies(plugin, key, true) end)
    local NOTES = {
        privacy = _("the first action that needs your data asks you first"),
        icons = _("small icons in KOAssistant's menus, with the font they need"),
        gestures = _("any KOReader gesture can open the two panels"),
        selection = _("KOAssistant's menu in KOReader's own windows too"),
        dictionary = _("KOReader's dictionary in the Minimal Popup, beside the word"),
        panels = _("a new, shorter set of tiles; yours was kept"),
        backup = _("KOAssistant can back up your data once a week"),
    }
    local facts = {}
    for _idx, key in ipairs(keys) do
        if NOTES[key] then facts[#facts + 1] = { topicLabel(key), NOTES[key] } end
    end
    for _idx, key in ipairs(SetupWizard.unsetSteps(plugin, keys)) do
        facts[#facts + 1] = { topicLabel(key), _("not set") }
    end
    local function stamp()
        local f = feats(plugin)
        f._wizard_version = version
        f._privacy_notice_pending = nil
        saveFeats(plugin, f)
        logger.dbg("KOAssistant wizard: update check stamped", version)
    end
    ask(nil, {
        title = T(_("KOAssistant was updated to v%1"), version),
        text = _("A few things are new or changed since your last setup. Check them now?"),
        facts = facts,
        note = _("Later: Settings → Setup Wizard."),
        foot = { {
            { text = _("Later"), quiet = true, run = stamp },
            { text = _("Check now"), run = function()
                stamp()
                SetupWizard.runChain(plugin, { update = true, mark_complete = true, steps = keys })
            end },
        } },
        back = stamp,
    })
end

--========================================================================--
--  Dev menu (Settings ▸ Advanced, debug-gated: the probes and the stamps)
--========================================================================--

function SetupWizard.showDevMenu(plugin)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local InfoMessage = require("ui/widget/infomessage")

    local f = feats(plugin)
    local pretend = f._wizard_pretend_unconfigured == true

    local dialog
    local buttons = {
        {
            {
                text = _("Run setup chain"),
                callback = function()
                    UIManager:close(dialog)
                    SetupWizard.runChain(plugin)
                end,
            },
            {
                text = _("Run all steps (force)"),
                callback = function()
                    UIManager:close(dialog)
                    SetupWizard.runChain(plugin, { force = true })
                end,
            },
        },
        {
            {
                text = _("Topic menu (completer)"),
                callback = function()
                    UIManager:close(dialog)
                    SetupWizard.showTopicMenu(plugin)
                end,
            },
        },
        {
            {
                text = _("Probe inspector"),
                callback = function()
                    UIManager:close(dialog)
                    local lines = { _("Wizard probes (raw state):"), "" }
                    for _idx, name in ipairs({ "provider", "privacy", "language", "dictionary", "selection", "marks", "gestures", "backup", "icons" }) do
                        local configured, detail = probeRaw(plugin, name)
                        local state = configured and "✓" or "✗"
                        table.insert(lines, string.format("%s %s%s", state, name,
                            detail and (": " .. detail) or ""))
                    end
                    local ff = feats(plugin)
                    table.insert(lines, "")
                    table.insert(lines, "setup_wizard_completed: "
                        .. tostring(plugin.settings:readSetting("setup_wizard_completed") or false))
                    table.insert(lines, "_wizard_version: " .. tostring(ff._wizard_version) .. " (this: "
                        .. SetupWizard.baseVersion(SetupWizard.thisVersion()) .. ")")
                    table.insert(lines, "font pending confirm: "
                        .. tostring(ff._wizard_font_pending_confirm or false))
                    table.insert(lines, "pretend unconfigured: "
                        .. tostring(ff._wizard_pretend_unconfigured or false))
                    UIManager:show(InfoMessage:new{ text = table.concat(lines, "\n") })
                end,
            },
        },
        {
            {
                text = pretend and _("Pretend unconfigured: ON")
                    or _("Pretend unconfigured: off"),
                callback = function()
                    UIManager:close(dialog)
                    local ff = feats(plugin)
                    ff._wizard_pretend_unconfigured = not pretend or nil
                    saveFeats(plugin, ff)
                    SetupWizard.showDevMenu(plugin)
                end,
            },
            {
                text = _("Clear completion flag"),
                callback = function()
                    UIManager:close(dialog)
                    plugin.settings:delSetting("setup_wizard_completed")
                    plugin.settings:flush()
                    UIManager:show(InfoMessage:new{
                        text = _("Completion flag cleared: with no provider set up, the welcome chain fires on the next first interaction."),
                        timeout = 3,
                    })
                end,
            },
        },
        {
            {
                text = _("Clear the version stamp (the update check fires again)"),
                callback = function()
                    UIManager:close(dialog)
                    local ff = feats(plugin)
                    ff._wizard_version = nil
                    saveFeats(plugin, ff)
                    UIManager:show(InfoMessage:new{
                        text = T(_("Stamp cleared: face now \"%1\"."), SetupWizard.face(plugin)),
                        timeout = 3,
                    })
                end,
            },
            {
                text = _("Run the update check"),
                callback = function()
                    UIManager:close(dialog)
                    SetupWizard.runUpdate(plugin)
                end,
            },
        },
    }
    dialog = ButtonDialog:new{
        title = _("Setup Wizard (dev tools)") .. "\n" ..
            T(_("Face now: %1"), SetupWizard.face(plugin)),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

return SetupWizard
