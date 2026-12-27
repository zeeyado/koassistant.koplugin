--[[--
What a tap on a passage's action takes of the book, kept by the reader (B202):
"Always run like this" in the scope and source popup, Source in the action's
long-press menu, Source for each action in the settings of a book, a group and a
folder. While a pick is kept, the tap runs with it and no popup opens.

One per-book key for each action (BookSettings.SOURCE_PREFIX and the action's
key), so a book, the group it follows, its folder and all books are told apart by
the rule of every per-book setting (Store:lookup), and the picker is the shared
one. For all books: features.action_sources = { [action's key] = value }.

A value is a source, with a scope only where the reader picked another one than
the popup starts on: "smart_retrieval" and "full_text", either also with "/full"
or "/read_so_far"; "summary"; "ai_knowledge". "ask" asks every time, where a wider
place keeps a pick. Without a scope each run takes the popup's own: up to the
reader's place while spoiler protection holds, the whole text otherwise.

Whether a tap asks, or runs with what is kept, is one decision for every door:
KeptSource.step.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local KeptSource = {}

KeptSource.ASK = "ask"

local SOURCES = { smart_retrieval = true, full_text = true, summary = true, ai_knowledge = true }
-- (a summary is the whole work's, and AI knowledge takes nothing of the text)
local TAKES_SCOPE = { smart_retrieval = true, full_text = true }
local SCOPES = { full = true, read_so_far = true }

local function bookSettings() return require("koassistant.books.book_settings") end

-- ── What is stored ───────────────────────────────────────────────────────────

--- Whether a pick can be kept for an action: one about a passage, with the popup
--- and something to pick there.
function KeptSource.applies(action)
    return require("koassistant.prompts.action_service").picksSource(action)
        and require("koassistant.core.constants").contextIncludes(action.original_context or action.context, "highlight")
end

--- The name an action's pick is stored under: its id, or its name where the id is
--- only a place in custom_actions.lua.
function KeptSource.keyOf(action)
    if action.id == nil or require("koassistant.prompts.action_service").isFilePlace(action.id) then
        return "name:" .. tostring(action.text)
    end
    return action.id
end

--- The per-book key of an action's pick.
function KeptSource.bookKey(action)
    return bookSettings().SOURCE_PREFIX .. KeptSource.keyOf(action)
end

--- A stored value taken apart.
--- @return string|nil source  nil = nothing to run with ("ask", nothing, or a
---   value this version does not know)
--- @return string|nil scope "full" | "read_so_far"; nil = the popup's own rule
function KeptSource.parse(value)
    if type(value) ~= "string" then return nil end
    local source, scope = value:match("^([%w_]+)/([%w_]+)$")
    source = source or value
    if not SOURCES[source] then return nil end
    if scope and not (TAKES_SCOPE[source] and SCOPES[scope]) then return nil end
    return source, scope
end

--- The popup's pick as a value to store.
--- @param pick table { source, scope }
--- @param rule_scope string|nil the scope a value needs not name (startOn)
--- @return string|nil nil = it cannot be kept (a picked part of the book)
function KeptSource.valueOf(pick, rule_scope)
    if not SOURCES[pick.source] or not SCOPES[pick.scope] then return nil end
    if not TAKES_SCOPE[pick.source] or pick.scope == rule_scope then return pick.source end
    return pick.source .. "/" .. pick.scope
end

local function savedFeatures(plugin)
    return plugin and plugin.settings and plugin.settings:readSetting("features") or {}
end

--- What is kept for all books (nil = ask).
function KeptSource.forAll(features, action)
    local all = features and features.action_sources
    return type(all) == "table" and all[KeptSource.keyOf(action)] or nil
end

-- (a new table each time, and never none: a key that is gone from the saved
-- settings would stay in the running configuration)
local function setForAll(features, action, value)
    local all = {}
    if type(features.action_sources) == "table" then
        for k, v in pairs(features.action_sources) do all[k] = v end
    end
    all[KeptSource.keyOf(action)] = KeptSource.parse(value) and value or nil
    features.action_sources = all
end

--- What is kept for an action here, and which place says so.
--- @param features table the SAVED features (a window's copy can be older)
--- @param doc_settings table|nil the open book's settings
--- @return string|nil value nil = the popup asks
--- @return string|nil layer "own" | "group" | "folder" | "global"
function KeptSource.resolve(action, features, doc_settings)
    local value, layer
    if doc_settings then
        local key = KeptSource.bookKey(action)
        value = require("koassistant.storage.book_store").wrap(doc_settings):readSetting(key)
        if value ~= nil then layer = bookSettings().layerOf(doc_settings, key) end
    end
    if value == nil then
        value = KeptSource.forAll(features, action)
        layer = "global"
    end
    if not KeptSource.parse(value) then return nil end
    return value, layer
end

-- ── Its words ────────────────────────────────────────────────────────────────

--- A value in words, as the popup's rows say it.
function KeptSource.label(value)
    local source, scope = KeptSource.parse(value)
    if not source then return _("Ask every time") end
    local words = _("AI knowledge only")
    if source == "smart_retrieval" then words = _("Search the text")
    elseif source == "full_text" then words = _("Send the text")
    elseif source == "summary" then words = _("Use the summary") end
    if scope == "full" then return T(_("%1 (full document)"), words) end
    if scope == "read_so_far" then return T(_("%1 (up to your position)"), words) end
    return words
end

--- The action's name behind a per-book key of a pick, for a list or a question.
--- @param plugin table|nil the plugin's instance (it knows the reader's own actions)
--- @return string|nil nil = the key is another setting's
function KeptSource.nameOfKey(book_key, plugin)
    local prefix = bookSettings().SOURCE_PREFIX
    if type(book_key) ~= "string" or book_key:sub(1, #prefix) ~= prefix then return nil end
    local id = book_key:sub(#prefix + 1)
    local name = id:match("^name:(.*)$")
    if name then return name end
    local service = plugin and plugin.action_service
    local action = service and service.getAction and service:getAction("highlight", id)
        or require("koassistant.prompts.actions").highlight[id]
    return action and action.text or id
end

-- ── Before a run ─────────────────────────────────────────────────────────────

-- What is kept, as the pick a run started now takes; nil where it cannot run, and
-- then whether only the summary is missing (the popup opens on making one)
local function pickFor(spec, value, ds, session)
    local action, ui = spec.action, spec.ui
    local file = ui.document.file
    local source, scope = KeptSource.parse(value)
    local Dialogs = require("koassistant.ui.dialogs")
    local Gates = require("koassistant.request.privacy_gates")
    local ActionService = require("koassistant.prompts.action_service")
    local target = Dialogs.runTarget(action, spec.config, spec)
    local gate = Gates.context(target.features, target.provider, { path = file, ui = ui })
    if source == "smart_retrieval" then
        if not ActionService.offersBookSearch(action) or not require("koassistant.tools.book_tool_runner")
                .smartRetrievalAllowed(target.config, ui, { offer = true }) then
            return nil
        end
    elseif source == "full_text" then
        if not ActionService.textSources(action).text or not Gates.usable("book_text", gate) then return nil end
    elseif ActionService.requiresBookText(action) then
        return nil
    elseif source == "summary" then
        if not ActionService.textSources(action).summary then return nil end
        local summary = require("koassistant.artifacts.action_cache").getSummaryCache(file)
        if not (summary and summary.result and summary.result ~= "") then
            return nil, Gates.usable("book_text", gate)
        end
        for _idx, kind in ipairs(Gates.stampedList(summary)) do
            if not Gates.usable(kind, gate) then return nil end
        end
    end
    if not TAKES_SCOPE[source] then return { source = source, scope = "full" } end
    if not scope then
        -- The popup's own start: up to the reader's place while protection holds
        scope = require("koassistant.request.scope_resolver").takesWholeText(action.prompt)
            and bookSettings().notesStopAtPlace(ds, target.features, { session = session, context = "highlight" })
            and "read_so_far" or "full"
    end
    if scope == "read_so_far" and not Dialogs.rangeToPlace(ui) then return nil end
    return { source = source, scope = scope }
end

--- What a tap on a passage's action does about its source. THE one decision of both
--- doors: the input window, and Dialogs.executeDirectAction for every other one.
--- @param spec table Dialogs.runWithSource's
--- @param session boolean|nil the chat's Spoiler chip for this run
--- @return string "default" = there is nothing to pick (Dialogs.runDefaultSource);
---   "run" = at once, with what is kept (Dialogs.runWithSource); "ask" = the popup
--- @return table|nil the pick { source, scope }, or the popup's opts.kept
function KeptSource.step(spec, session)
    local plugin, action, ui = spec.plugin, spec.action, spec.ui
    if not (plugin and plugin._showUnifiedActionPopup) or not require("koassistant.ui.dialogs")
            .opensSourcePicker(action, spec.config and spec.config.features, ui) then
        return "default"
    end
    if not KeptSource.applies(action) then return "ask" end
    local ds = require("koassistant.storage.doc_settings").resolve(ui.document.file, ui)
    local value, layer = KeptSource.resolve(action, savedFeatures(plugin), ds)
    local kept = { plugin = plugin, action = action, doc_settings = ds, value = value, layer = layer }
    if value then
        local pick, to_make = pickFor(spec, value, ds, session)
        -- (Scope and source… in the long-press menu asks for the popup)
        if pick and not (type(spec.run_variant) == "table" and spec.run_variant.pick_source) then
            return "run", pick
        end
        if not pick then kept.cant = to_make and "no_summary" or "cant" end
        if pick or to_make then
            local source, scope = KeptSource.parse(value)
            kept.start = { source = source, scope = scope }
        end
    end
    return "ask", kept
end

--- The source a tap takes with no question, for the marks after an action's name.
--- @return string|nil nil = the popup asks, or there is nothing to pick
function KeptSource.tapSource(spec, session)
    local step, pick = KeptSource.step(spec, session)
    return step == "run" and pick.source or nil
end

-- ── The popup ────────────────────────────────────────────────────────────────
-- `kept` = what the popup knows of the pick (its opts.kept, made by step above):
-- { plugin, action, doc_settings, value, layer = what is in force here, start = the
-- pick to start on, cant = it cannot run now ("no_summary" = there is none yet),
-- start_scope, rule_scope (startOn), picked = nil | "no" | "book" | "all" = what the
-- reader set the row to }

--- The popup opens: on what is kept, where that can run.
--- @param state table the popup's { source, scope }, as it starts by itself
--- @param o table { so_far = it offers "Up to current position", protected = spoiler
---   protection holds by the standing settings, with no chat's chip }
function KeptSource.startOn(kept, state, o)
    -- What a value without a scope means here. One is stored so only where the
    -- standing settings start on the same: it goes on meaning what the screen said
    kept.start_scope = state.scope
    kept.rule_scope = state.scope == (o.so_far and o.protected and "read_so_far" or "full")
        and state.scope or nil
    local start = kept.start
    if not start then return end
    state.source = start.source
    if start.source == "summary" or start.scope == "full" then
        state.scope = "full"
    elseif start.scope == "read_so_far" and o.so_far then
        state.scope = "read_so_far"
    end
end

local function sameAsKept(kept, pick)
    local source, scope = KeptSource.parse(kept.value)
    return source ~= nil and source == pick.source
        and (not TAKES_SCOPE[source] or (scope or kept.start_scope) == pick.scope)
end

--- What the popup's row says: where the pick on the screen is kept.
--- @return string "no" | "book" | "group" | "folder" | "all"
function KeptSource.place(kept, pick)
    if kept.picked then return kept.picked end
    if not sameAsKept(kept, pick) then return "no" end
    if kept.layer == "own" then return "book" end
    if kept.layer == "global" then return "all" end
    return kept.layer
end

local function placeWords(place)
    if place == "book" then return _("In this book") end
    if place == "group" then return _("In this group") end
    if place == "folder" then return _("In this folder") end
    if place == "all" then return _("In all books") end
    return _("No")
end

--- The popup's row above Run, as a ButtonTable's button.
--- @param pick table the popup's state { source, scope }
--- @param o table { anchor = function() the button's place, rebuild = function()
---   draws the popup again }
function KeptSource.popupButton(kept, pick, o)
    local place = KeptSource.place(kept, pick)
    -- (a part that was picked by hand is this one run's)
    local can = KeptSource.valueOf(pick, kept.rule_scope) ~= nil
    if not can then place = "no" end
    return {
        id = "kept_source",
        text = T(_("Always run like this: %1 ▾"), placeWords(place)),
        font_size = 16, font_bold = false,
        enabled = can,
        callback = function()
            local items = {}
            for _idx, id in ipairs({ "no", "book", "all" }) do
                items[#items + 1] = {
                    text = placeWords(id),
                    checked_func = function() return place == id end,
                    opens_dialog = true, -- (the popup is drawn again: this list goes first)
                    callback = function()
                        if place == id then return end
                        kept.picked = id
                        -- ("No" takes a kept pick away; on another pick it only
                        -- takes back what was set here a moment ago)
                        if id == "no" and not sameAsKept(kept, pick) then kept.picked = nil end
                        o.rebuild()
                    end,
                }
            end
            kept.plugin:showQuickSettingsPopup(_("A tap then runs at once, like this. To change it, long-press the action."),
                items, true, nil, o.anchor)
        end,
    }
end

--- The popup's grey line about a pick that is kept and cannot run now.
function KeptSource.cantLine(kept)
    if not kept.cant then return nil end
    return T(kept.cant == "no_summary" and _("Kept for this action: %1. This text has no summary yet.")
        or _("Kept for this action: %1. It can't run here."), KeptSource.label(kept.value))
end

--- Run was tapped, and all it asks is answered: what the row was set to is stored.
function KeptSource.store(kept, pick)
    if not kept.picked then return end
    local value = KeptSource.valueOf(pick, kept.rule_scope)
    local plugin, action = kept.plugin, kept.action
    local ds = kept.doc_settings and require("koassistant.storage.book_store").wrap(kept.doc_settings)
    local key = KeptSource.bookKey(action)
    local features = savedFeatures(plugin)
    local function forAllBooks(v)
        setForAll(features, action, v)
        plugin.settings:saveSetting("features", features)
        plugin.settings:flush()
    end
    if kept.picked == "no" then
        -- The next tap asks again
        if kept.layer == "global" then forAllBooks(nil) end
        if ds then
            if kept.layer == "own" then ds:saveSetting(key, nil) end
            if KeptSource.resolve(action, features, ds) then ds:saveSetting(key, KeptSource.ASK) end
        end
    elseif not value then
        return
    elseif kept.picked == "book" then
        if ds then ds:saveSetting(key, value) end
    elseif kept.picked == "all" then
        forAllBooks(value)
        -- (what the book has of its own, or its folder gives, would go on counting here)
        if ds then ds:saveSetting(key, bookSettings().globalPick(ds, key)) end
    end
end

-- ── The pickers ──────────────────────────────────────────────────────────────

-- The choices for an action. A scope kept from the popup has no row of its own
-- until it is the one in force: `in_use` = the values stored now
local function optionsFor(action, in_use)
    local ActionService = require("koassistant.prompts.action_service")
    local values, sources = { KeptSource.ASK }, ActionService.textSources(action)
    if ActionService.offersBookSearch(action) then values[#values + 1] = "smart_retrieval" end
    if sources.text then values[#values + 1] = "full_text" end
    if not ActionService.requiresBookText(action) then
        if sources.summary then values[#values + 1] = "summary" end
        values[#values + 1] = "ai_knowledge"
    end
    for _idx, value in ipairs(in_use) do
        local source, scope = KeptSource.parse(value)
        for i, v in ipairs(scope and values or {}) do
            if v == value then break end
            if v == source then
                table.insert(values, i + 1, value)
                break
            end
        end
    end
    local options = {}
    for _idx, value in ipairs(values) do
        options[#options + 1] = { value = value, label = KeptSource.label(value) }
    end
    return options
end

--- What a tap on one action takes: for this book (a group, a folder) or for all.
--- @param opts table BookSettings.showLayeredPicker's, and `action`
function KeptSource.showPicker(opts)
    local action = opts.action
    local BookSettings = bookSettings()
    local key = KeptSource.bookKey(action)
    local ds = opts.doc_settings
        or require("koassistant.storage.doc_settings").resolve(opts.document_path, opts.ui)
    local in_use = { KeptSource.forAll(savedFeatures(opts.plugin), action) }
    local held = ds and BookSettings.held(ds, key)
    if type(held) == "string" then in_use[#in_use + 1] = held end
    BookSettings.showLayeredPicker({
        title = T(_("Source of %1"), action.text or action.id) .. "\n"
            .. _("What a tap takes of the text: up to your position while spoiler protection is on, otherwise all of it."),
        key = key,
        options = optionsFor(action, in_use),
        global = function(f) return KeptSource.forAll(f, action) or KeptSource.ASK end,
        set_global = function(f, value) setForAll(f, action, value) end,
        value_label = KeptSource.label,
    }, opts)
end

--- The actions a pick can be kept for, by name.
function KeptSource.actions(service)
    local out = {}
    for _idx, action in ipairs(service and service:getAllActions("highlight") or {}) do
        if KeptSource.applies(action) then out[#out + 1] = action end
    end
    return out
end

--- Source for each action: all of them on one list, for a book, a group or a
--- folder, and for all books.
--- @param opts table BookSettings.showLayeredPicker's
function KeptSource.showList(opts)
    local BookSettings = bookSettings()
    BookSettings.showLayeredPicker({
        title = _("Source for each action"),
        rows = function(ctx)
            local rows = {}
            for _idx, action in ipairs(KeptSource.actions(opts.plugin and opts.plugin.action_service)) do
                local label = KeptSource.label(KeptSource.forAll(ctx.features, action))
                if ctx.is_book_target then
                    local key = KeptSource.bookKey(action)
                    local value = ctx.doc_settings:readSetting(key)
                    if value ~= nil then
                        label = BookSettings.followGroupLabel(ctx.doc_settings, key, KeptSource.label(value))
                            or KeptSource.label(value)
                    elseif opts.scope == "group" or opts.scope == "folder" then
                        label = _("not set")
                    else
                        label = T(_("Follow global (%1)"), label)
                    end
                end
                rows[#rows + 1] = {{
                    text = T(_("%1: %2"), action.text or action.id, label),
                    callback = function()
                        ctx.closeDialog()
                        local o = {}
                        for k, v in pairs(opts) do o[k] = v end
                        o.action, o.on_close = action, ctx.reopen
                        o.target_override = ctx.is_book_target and "book" or "global"
                        KeptSource.showPicker(o)
                    end,
                }}
            end
            return rows
        end,
    }, opts)
end

--- The row that opens the list, with how many this place sets itself.
function KeptSource.listRowLabel(doc_settings, service)
    local keys = {}
    for _idx, action in ipairs(KeptSource.actions(service)) do keys[#keys + 1] = KeptSource.bookKey(action) end
    local n = bookSettings().countCustomized(doc_settings, keys)
    if n > 0 then return T(_("%1 (%2) ▸"), _("Source for each action"), n) end
    return T(_("%1 ▸"), _("Source for each action"))
end

-- ── The long-press menu ──────────────────────────────────────────────────────

-- What is kept for an action in the open book, or for all books with none open
local function valueHere(plugin, action)
    local ui = plugin.ui
    return KeptSource.resolve(action, savedFeatures(plugin), require("koassistant.storage.doc_settings").resolve(
        ui and ui.document and ui.document.file, ui))
end

--- The same in words (the action's page), and whether a pick is kept.
function KeptSource.labelHere(plugin, action)
    local value = valueHere(plugin, action)
    return KeptSource.label(value), value ~= nil
end

--- An action's rows in its long-press menu (ActionHold.show): `once` = the popup
--- for this one run, while a pick is kept (nil otherwise); `always` = what a tap
--- takes, in the open book or, with none open, in all books (its callback takes a
--- function(), what its picker comes back to). nil for an action without the popup.
--- @param opts table ActionHold.show's
function KeptSource.holdRows(plugin, action, opts)
    if not KeptSource.applies(action) then return nil end
    local ui = plugin.ui
    local file = ui and ui.document and ui.document.file
    local value = valueHere(plugin, action)
    return {
        once = value and file and opts.run and {
            text = _("Scope and source…"),
            callback = function() opts.run({ pick_source = true }) end,
        } or nil,
        always = {
            text = T(_("Source: %1 ▾"), KeptSource.label(value)),
            callback = function(done)
                KeptSource.showPicker({ plugin = plugin, ui = ui, document_path = file, action = action,
                    on_close = done })
            end,
        },
    }
end

return KeptSource
