--[[--
X-Ray Settings (B1080): the one window for all that can be set about X-Rays, the same from
every door (AskGPT:showFeaturePanel("xray_settings_menu")): the X-Ray button's popup and its
long press, the X-Ray browser's ☰ menu, an entry page's gear, a card's menu, Book Settings.

First what the book's X-Ray does now (X-Ray Shows, Spoiler Protection, Automatic X-Ray),
then the pages of Settings → X-Ray, each a short window of its own with Back at its foot.
The pages and their rows ARE the Settings menu's, in its order and under its names
(settings_order.lua, settings_schema.lua): nothing is named twice. What a book alone has
stands among them (BOOK_ROWS).

A row says what holds, and whose it is where that is not the value for all books: "Card
Shows: Whole entry (book) ▾". A tap opens the list of its values, with the tabs For this
book | Global where a book can have its own; where it cannot, the title says "(all books)".
A row that stands for two settings (Underline Names: whether, and how often) is one list
for a book too. With no book at hand the window has the values for all books.

@module koassistant.books.xray_settings
]]

local BookSettings = require("koassistant.books.book_settings")
local BookStore = require("koassistant.storage.book_store")
local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local XraySettings = {}

--- The page of the Settings menu whose rows these are
XraySettings.PAGE = "xray_settings_menu"

-- The rows of the first window, above the doors to the pages
local TOP = { "xray_shows", "spoiler_free_chat", "xray_auto_update" }

-- What a book alone has, by the row of the page it stands before or after
local BOOK_ROWS = {
    xray_ladder_chapter_snap = { before = "xray_spacing", after = "xray_goal" },
    default_type = { after = "xray_instructions" },
}

-- The page of the names has a sentence and a last row of its own
local NAMES_PAGE = "xray_marks_and_cards"

-- Rows of the Settings menu alone: nobody needs them beside a book
local SETTINGS_ALONE = { xray_auto_cooldown = true }

-- The rows that are a value of the schema's a book can have its own of: under which key it
-- keeps each setting the row stands for (a group and a folder hold none of these)
local KEYS = {
    passive_marking = {
        xray_marking = BookSettings.KEY_XRAY_MARKING, xray_marking_density = BookSettings.KEY_XRAY_MARKING_DENSITY,
    },
    xray_marking_families = { xray_marking_families = BookSettings.KEY_XRAY_MARKING_FAMILIES },
    xray_marking_tap = { xray_marking_tap = BookSettings.KEY_XRAY_MARKING_TAP },
    xray_selection_intercept = { xray_selection_intercept = BookSettings.KEY_XRAY_INTERCEPT },
    upcoming_entities = {
        xray_show_ahead_entities = BookSettings.KEY_XRAY_AHEAD, xray_ahead_card = BookSettings.KEY_XRAY_AHEAD_CARD,
    },
    -- (one word for both with a book: the card's shape, or "full" = no card)
    exact_hits = { xray_card_landing = BookSettings.KEY_XRAY_CARD, xray_card_style = BookSettings.KEY_XRAY_CARD },
    xray_card_length = { xray_card_length = BookSettings.KEY_XRAY_CARD_LENGTH },
}

local function schema() return require("koassistant.ui.settings_schema") end
local function rowOf(id) return schema():getItemById(id) end
local function menuItem(plugin, item)
    return require("koassistant.ui.settings_manager"):createMenuItem(plugin, item, schema())
end

-- What the rows are asked with: the settings as they are now, and the book's
-- @param file string|nil default: the open book (none: the values for all books)
local function current(plugin, file)
    local doc = plugin.ui and plugin.ui.document
    file = file or (doc and doc.file)
    return {
        plugin = plugin, ui = plugin.ui, file = file,
        ds = file and require("koassistant.storage.doc_settings").resolve(file, plugin.ui) or nil,
        features = plugin.settings:readSetting("features") or {},
    }
end

local function withPlace(o, label, keys)
    return o.ds and BookSettings.withPlace(label, o.ds, keys) or label
end

-- ── The rows that are values of the schema's ───────────────────────────────

-- A row's choices: the words, whole and for the row, and what each puts its settings on
local function choicesOf(item)
    if item.type == "toggle" then
        return { { label = _("On"), set = { [item.id] = true } }, { label = _("Off"), set = { [item.id] = false } } }
    end
    local choices = {}
    for i, option in ipairs(item.options) do
        choices[i] = { label = option.label or option.text, short = option.short,
            set = option.set or { [item.id] = option.value } }
    end
    return choices
end

local function field(setting) return (rowOf(setting).path:gsub("^features%.", "")) end

local function forAll(features, setting)
    local value = features[field(setting)]
    if value == nil then return rowOf(setting).default end
    return value
end

-- What a book has of its own for a row: { [setting] = value }
local function heldBy(ds, id)
    local held = {}
    if id == "exact_hits" then
        local word = ds:readSetting(BookSettings.KEY_XRAY_CARD)
        if word == nil then return held end
        return word == "full" and { xray_card_landing = false } or { xray_card_landing = true, xray_card_style = word }
    end
    for setting, key in pairs(KEYS[id]) do held[setting] = ds:readSetting(key) end
    return held
end

-- The keys a row has with a book: all, or those its choice stands on
local function keysOf(id, choice)
    local keys = {}
    for setting, key in pairs(KEYS[id]) do
        if not choice or choice.set[setting] ~= nil then keys[#keys + 1] = key end
    end
    return keys
end

-- The choice that holds: what the book has of its own, over the values for all books
local function choiceIn(choices, features, held)
    for i, choice in ipairs(choices) do
        local fits = true
        for setting, value in pairs(choice.set) do
            local is = held and held[setting]
            if is == nil then is = forAll(features, setting) end
            fits = fits and is == value
        end
        if fits then return i end
    end
end

-- A row of the schema as BookSettings.showLayeredPicker's spec; a value of its list is the
-- number of the choice
local function specOf(plugin, id)
    local item = rowOf(id)
    local name, choices = schema().nameOf(item, plugin), choicesOf(item)
    local options, told = {}, {}
    for i, choice in ipairs(choices) do options[i] = { value = i, label = choice.label } end
    local spec = {
        title = function(ctx) return ctx.doc_settings and name or T(_("%1 (all books)"), name) end,
        about = require("koassistant.xray.xray_card").firstSentence(item.help_text),
        field = id, options = options,
        value_label = function(i) return choices[i] and (choices[i].short or choices[i].label) or "?" end,
        global = function(features) return choiceIn(choices, features) end,
        set_global = function(features, i)
            for setting, value in pairs(choices[i].set) do
                if forAll(features, setting) ~= value then told[#told + 1] = { setting, value } end
                features[field(setting)] = value
            end
        end,
        -- who has to know of a setting is the schema's to say
        on_commit = function()
            for _idx, one in ipairs(told) do
                local row = rowOf(one[1])
                if row.on_change then row.on_change(one[2], plugin) end
            end
            told = {}
        end,
    }
    if item.foot_rows then
        spec.bottom_rows = function(ctx)
            local rows = {}
            for i, foot in ipairs(item.foot_rows) do
                local menu_item = menuItem(plugin, foot)
                rows[i] = {{ text = menu_item.text_func() .. " ▾", callback = function()
                    menu_item.callback({ updateItems = function() ctx.reopen() end })
                end }}
            end
            return rows
        end
    end
    if not KEYS[id] then return spec end

    spec.keys = keysOf(id)
    spec.key = spec.keys[1]
    -- (a choice that stands on nothing of the book's own is the one for all books: Off for
    -- all, in a book that says only how often)
    spec.read_book = function(ds)
        local i = choiceIn(choices, plugin.settings:readSetting("features") or {}, heldBy(ds, id))
        return i and BookSettings.layerOf(ds, keysOf(id, choices[i])) and i or nil
    end
    spec.layer_of = function(ds)
        local i = spec.read_book(ds)
        if not i then return nil end
        return BookSettings.layerOf(ds, keysOf(id, choices[i]))
    end
    spec.set_book = function(ds, i)
        for setting in pairs(KEYS[id]) do told[#told + 1] = { setting } end
        if i == nil or BookStore.isMarker(i) then
            for _idx, key in ipairs(spec.keys) do ds:delSetting(key) end
        elseif id == "exact_hits" then
            local set = choices[i].set
            ds:saveSetting(BookSettings.KEY_XRAY_CARD, set.xray_card_landing and set.xray_card_style or "full")
        else
            for setting, value in pairs(choices[i].set) do ds:saveSetting(KEYS[id][setting], value) end
        end
    end
    return spec
end

-- ── The rows with a list of their own ──────────────────────────────────────

-- A book's value that has no list of the two-layer kind, stored
local function save(o, key, value)
    o.ds:saveSetting(key, value)
    o.ds:flush()
    o.plugin:updateConfigFromSettings()
end

-- How far a book's X-Ray is built by itself, a share of the book; nil = all of it
local function goalOf(ds)
    local goal = tonumber(ds:readSetting(BookSettings.KEY_XRAY_GOAL))
    return goal and goal > 0.01 and goal < 0.995 and goal or nil
end

local function pickGoal(o, opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin, ui, back = o.plugin, o.ui, opts.on_close
    local goal, picker = goalOf(o.ds), nil
    -- (a section is picked in the open book alone)
    local open_here = ui and ui.document and ui.document.file
        and require("koassistant.storage.doc_settings").samePath(ui.document.file, o.file)
    local function dot(active) return active and "● " or "○ " end
    local function set(value)
        save(o, BookSettings.KEY_XRAY_GOAL, value)
        back()
    end
    local rows = { {{ text = dot(not goal) .. _("Whole book (default)"), callback = function()
        UIManager:close(picker)
        set(nil)
    end }} }
    if open_here then
        local ContextExtractor = require("koassistant.request.context_extractor")
        local by_heading = #ContextExtractor.contents(ui) > 0
        local now = goal and math.floor(goal * 100 + 0.5)
        rows[2] = {{
            text = dot(goal ~= nil) .. (by_heading
                and (now and T(_("To the end of a section… (now %1%)"), now) or _("To the end of a section…"))
                or (now and T(_("Up to a page… (now %1%)"), now) or _("Up to a page…"))),
            callback = function()
                UIManager:close(picker)
                plugin:_showSectionPicker(nil, {
                    title = _("Build the X-Ray up to the end of…"),
                    end_only = true,
                    on_cancel = back,
                    on_select = function(entry)
                        -- (as the form's own pick of an end: hidden pages do not count, B335)
                        local ratio = ContextExtractor.flowFraction(ui.document, entry.end_page or 0)
                        if ratio >= 0.995 then set(nil) elseif ratio > 0.01 then set(ratio) else back() end
                    end,
                })
            end,
        }}
    end
    rows[#rows + 1] = {{ text = _("Close"), id = "close", callback = function()
        UIManager:close(picker)
        back()
    end }}
    picker = ButtonDialog:new{
        title = _("Build Up To (this book)") .. "\n"
            .. _("The limit for automatic building: checkpoints stop here until you raise it. A section you pick as the end when you build or update the X-Ray is kept here. Whole book = no limit.")
            .. (open_here and "" or "\n" .. _("Open the book to pick a section.")),
        buttons = rows,
        tap_close_callback = back,
    }
    UIManager:show(picker)
end

local function list(name)
    return function(_o, opts) BookSettings[name](opts) end
end

-- value(o) = what holds, in words; pick(o, opts) = its list, opts as showLayeredPicker's;
-- book = a book's alone; for_book = in this way for a book, for all books as the schema has it
local ROWS = {
    xray_shows = {
        name = _("X-Ray Shows"), book = true,
        value = function(o) return BookSettings.xrayUpdatesLabel(o.ds, o.features) end,
        pick = list("showXrayUpdatesPicker"),
    },
    spoiler_free_chat = {
        value = function(o) return BookSettings.spoilerValue(o.ds, o.features) end,
        pick = list("showSpoilerFree"),
    },
    xray_auto_update = {
        for_book = true,
        value = function(o)
            local label = BookSettings.resolveXrayAuto(o.ds, o.features) and _("On") or _("Off")
            if BookSettings.xrayAutoOverride(o.ds, o.features) == nil then return label end
            return withPlace(o, label, BookSettings.KEY_XRAY_AUTO)
        end,
        pick = function(o, opts)
            BookSettings.showXrayAutoPicker({
                plugin = o.plugin, ui = o.ui, document_path = o.file, on_cancel = opts.on_close,
                on_change = function()
                    o.plugin:updateConfigFromSettings()
                    o.plugin:_refreshXrayAutoState()
                    opts.on_close()
                end,
            })
        end,
    },
    xray_default_preset_picker = {
        value = function(o)
            local preset = BookSettings.resolveXrayPreset(o.ds, o.features)
            return withPlace(o, BookSettings.xrayPresetLabel(preset), BookSettings.XRAY_PRESET_KEYS)
        end,
        pick = list("showXrayPresetPicker"),
    },
    xray_default_categories_picker = {
        value = function(o)
            local categories = BookSettings.resolveXrayCategories(o.ds, o.features)
            local status = BookSettings.resolveXrayStatus(o.ds, o.features)
            -- (three words or more are counted where Current State is named too)
            return withPlace(o, BookSettings.xrayTrackLabel(categories, status, status == "off"),
                BookSettings.XRAY_TRACK_KEYS)
        end,
        pick = function(_o, opts)
            opts.target = opts.target_override == "global" and "global" or nil
            BookSettings.showXrayCategoriesPicker(opts)
        end,
    },
    xray_default_depth_picker = {
        value = function(o)
            local depth = BookSettings.resolveXrayDepth(o.ds, o.features)
            return withPlace(o, BookSettings.xrayDepthLabel(depth), BookSettings.KEY_XRAY_DEPTH)
        end,
        pick = list("showXrayDepthPicker"),
    },
    default_type = {
        value = function(o)
            return withPlace(o, BookSettings.xrayFormTypeLabel(o.ds, o.features), BookSettings.TYPE_KEYS)
        end,
        pick = list("showTypePicker"),
    },
    xray_instructions = {
        name = _("Instructions"), book = true,
        value = function(o) return BookSettings.xrayInstructionsRowLabel(o.ds) end,
        pick = list("showXrayInstructions"),
    },
    xray_carried_entries_picker = {
        value = function(o)
            local carried = BookSettings.resolveXrayCarried(o.ds, o.features)
            return withPlace(o, BookSettings.xrayCarriedLabel(carried), BookSettings.KEY_XRAY_CARRIED)
        end,
        pick = list("showXrayCarriedPicker"),
    },
    xray_spacing = {
        name = _("Checkpoint Spacing"), book = true,
        value = function(o)
            local spacing = BookSettings.xraySpacingOverride(o.ds)
            if not spacing then return _("Recommended") end
            return withPlace(o, BookSettings.xraySpacingLabel(spacing), BookSettings.KEY_XRAY_SPACING)
        end,
        pick = function(o, opts)
            o.plugin:_showXraySpacingPicker{
                ds = o.ds, path = o.file, title = _("Checkpoint Spacing (this book)"), on_back = opts.on_close,
                on_pick = function(value)
                    save(o, BookSettings.KEY_XRAY_SPACING, value)
                    opts.on_close()
                end,
            }
        end,
    },
    xray_goal = {
        name = _("Build Up To"), book = true,
        value = function(o)
            local goal = goalOf(o.ds)
            return goal and T(_("%1%"), math.floor(goal * 100 + 0.5)) or _("Whole book")
        end,
        pick = pickGoal,
    },
}

local function own(o, id)
    local row = ROWS[id]
    if row and (o.ds or not row.for_book) then return row end
end

--- What a row is called: the Settings menu's word, or the one of what a book alone has.
function XraySettings.name(id, of_book)
    if ROWS[id] and ROWS[id].name then return ROWS[id].name end
    local item = rowOf(id)
    return of_book and item.book_text or schema().nameOf(item)
end

-- What holds, in words, with the place it comes from
local function valueOf(o, id)
    local row, item = own(o, id), rowOf(id)
    if row then return row.value(o) end
    -- (a number, a page's buttons counted: the Settings row's own words)
    if not item.options and item.type ~= "toggle" then
        return menuItem(o.plugin, item).text_func():match("^.-: (.+)$")
    end
    local choices = choicesOf(item)
    local held = o.ds and KEYS[id] and heldBy(o.ds, id) or nil
    local i = choiceIn(choices, o.features, held)
    -- (stored, and in no list: who reads such a value takes the one for all books)
    if not i then held, i = nil, choiceIn(choices, o.features) end
    if not i then return "?" end
    local label = choices[i].short or choices[i].label
    return held and withPlace(o, label, keysOf(id, choices[i])) or label
end

local function wordsOf(o, id)
    local name = own(o, id) and XraySettings.name(id, o.ds ~= nil) or schema().nameOf(rowOf(id), o.plugin)
    return T(_("%1: %2"), name, valueOf(o, id))
end

local function pick(o, id, opts)
    opts.plugin, opts.ui, opts.document_path = o.plugin, o.ui, o.file
    local row = own(o, id)
    if row then return row.pick(o, opts) end
    BookSettings.showLayeredPicker(specOf(o.plugin, id), opts)
end

--- The value for all books in words, for the Settings menu's own row.
function XraySettings.valueForAll(plugin, id)
    return valueOf({ plugin = plugin, features = plugin.settings:readSetting("features") or {} }, id)
end

--- One of these settings as a row of a menu elsewhere (a card's, the browser's).
-- @param file string|nil the book (default: the open one)
-- @return table { text = "Name: value ▾", pick = function(opts) } opts = what the list is
--   opened with (BookSettings.showLayeredPicker: on_pick, on_close, target_override)
function XraySettings.row(plugin, id, file)
    local o = current(plugin, file)
    return { text = wordsOf(o, id) .. " ▾", pick = function(opts) pick(o, id, opts) end }
end

-- ── The windows ────────────────────────────────────────────────────────────

-- A setting as a button of a window (HoldWindow's `win`); held, it says what the Settings
-- row's help says
local function button(o, id, win)
    local item = rowOf(id)
    local number, leads = item and item.type == "spinner", item and item.type == "action" and not own(o, id)
    return {
        text = wordsOf(o, id) .. (leads and "…" or " ▾"),
        callback = function()
            if number then
                -- (its box stands over the window)
                local for_all = {}
                for k, v in pairs(item) do for_all[k] = v end
                for_all.title = T(_("%1 (all books)"), item.text)
                menuItem(o.plugin, for_all).callback({ updateItems = win.redraw })
                return
            end
            win.close()
            if leads then return o.plugin[item.callback](o.plugin, { updateItems = win.redraw }) end
            pick(o, id, { on_close = win.redraw, target_override = o.ds and "book" or "global" })
        end,
        hold_callback = item and item.help_text and function()
            UIManager:show(require("ui/widget/infomessage"):new{ text = item.help_text })
        end or nil,
    }
end

-- Which X-Rays the names on the page come from (B329): a book whose names come from its
-- section X-Rays or from its group's books is no mystery
local function sourcesLine(file)
    if not file then return nil end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local sources = {}
    local live = ActionCache.getXrayCache(file)
    if live and live.result and live.source_mode ~= "ai_knowledge"
            and require("koassistant.xray.xray_parser").isJSON(live.result) then
        sources[1] = _("this book's X-Ray")
    end
    local sections = ActionCache.getSectionXrayCount(file)
    if sections == 1 then
        sources[#sources + 1] = _("1 section X-Ray")
    elseif sections > 1 then
        sources[#sources + 1] = T(_("%1 section X-Rays"), sections)
    end
    local ok, others = pcall(ActionCache.groupXrays, file)
    others = ok and type(others) == "table" and #others or 0
    if others == 1 then
        sources[#sources + 1] = _("1 other book in its group")
    elseif others > 1 then
        sources[#sources + 1] = T(_("%1 other books in its group"), others)
    end
    return #sources > 0 and T(_("The names come from: %1"), table.concat(sources, ", ")) or nil
end

-- The names page's last row: the book's own values go, all of them, while it has any
local function followRow(o, win)
    local held = {}
    for id in pairs(KEYS) do
        for _idx, key in ipairs(o.ds and keysOf(id) or {}) do
            if BookSettings.held(o.ds, key) ~= nil then held[#held + 1] = key end
        end
    end
    if #held == 0 then return nil end
    return {{ text = _("Follow global for all of these"), callback = function()
        for _idx, key in ipairs(held) do o.ds:delSetting(key) end
        o.ds:flush()
        o.plugin:syncXrayMarks()
        o.plugin:syncDictionaryBypass()
        o.plugin:syncHighlightBypass()
        win.redraw()
    end }}
end

--- The rows of one of the pages: ids, with false for a double line.
-- @param page table the Settings menu's page
-- @param of_book boolean with what a book alone has
function XraySettings.rowsOf(page, of_book)
    local ids = {}
    for _idx, item in ipairs(page.items) do
        local beside = of_book and BOOK_ROWS[item.id] or {}
        ids[#ids + 1] = beside.before
        if not SETTINGS_ALONE[item.id] then ids[#ids + 1] = item.id end
        ids[#ids + 1] = beside.after
        if item.separator then ids[#ids + 1] = false end
    end
    return ids
end

local function showPage(plugin, file, page, back)
    local names = page.id == NAMES_PAGE
    require("koassistant.ui.hold_window").show{
        plugin = plugin, name = schema().nameOf(page, plugin), closes = _("Back"), on_close = back,
        about = names and function() return sourcesLine(current(plugin, file).file) end or nil,
        rows = function(win)
            local o, rows = current(plugin, file), {}
            for i, id in ipairs(XraySettings.rowsOf(page, o.ds ~= nil)) do
                rows[i] = id and { button(o, id, win) } or {}
            end
            local follow = names and followRow(o, win)
            if follow then
                rows[#rows + 1] = {}
                rows[#rows + 1] = follow
            end
            return rows
        end,
    }
end

--- Show the window (koassistant/ui/quick_panel.lua: a Settings page's `window`).
-- @param opts table|nil { file = the book (default: the open one), on_close, on_settings,
--   back } as QuickPanel.show has them
-- @return table the dialog, shown
function XraySettings.show(plugin, opts)
    opts = opts or {}
    return require("koassistant.ui.hold_window").show{
        plugin = plugin, name = _("X-Ray Settings"),
        rows = function(win)
            local o, rows = current(plugin, opts.file), {}
            for _idx, id in ipairs(TOP) do
                if o.ds or not ROWS[id].book then rows[#rows + 1] = { button(o, id, win) } end
            end
            rows[#rows + 1] = {}
            for _idx, item in ipairs(rowOf(XraySettings.PAGE).items) do
                if item.items then
                    rows[#rows + 1] = {{ text = schema().nameOf(item, plugin) .. "…", callback = function()
                        win.close()
                        showPage(plugin, opts.file, item, win.redraw)
                    end }}
                end
            end
            return rows
        end,
        settings = XraySettings.PAGE, leave = opts.on_settings, back = opts.back,
        on_close = opts.on_close and function() opts.on_close() end,
    }
end

return XraySettings
