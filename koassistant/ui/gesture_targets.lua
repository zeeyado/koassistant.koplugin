--[[--
What of ours a gesture can open, run or turn over, and how one is given (B501).

Each such thing is a target: its name in KOReader's own list of actions (its
Dispatcher, which gestures, profiles and hotkeys pick from), its words, and
where it works:

    fixed     our chats and pages, Quick Settings and Quick Actions, the two
              bypasses, Sync Now: always in that list
    panel     every panel of the reader's own: always there too
    action    those ticked on an action's page (In menus) or by
              `in_gesture_menu`, and every one that has a gesture
    tile      whatever else can stand on a panel, while it has a gesture (all of
              them would fill KOReader's list)

A target:

    id      its name in KOReader's list. It never changes: the reader's gestures
            and profiles are kept under it
    also    names it had before, whose gestures still count
    kind    its group on the Gestures page: "panel", "page", "setting", "action"
    title   its words, "KOAssistant: " before them in KOReader's list
    event, arg    what KOReader sends for it: AskGPT:on<event>(arg)
    book    true where it works only while a book is open
    tick    function(plugin)|nil: what else is kept once it has a gesture

`registerAll` runs at every start; one that gets its first gesture is
registered on the spot, so it works without a restart. `show` is THE window in
which a thing gets a gesture or loses one, whatever it was opened from: the
Gestures page, a panel's gear, a long press on a tile, an action's page.

@module koassistant.ui.gesture_targets
]]

local Constants = require("koassistant.core.constants")
local GesturePicker = require("koassistant.ui.gesture_picker")
local PanelStore = require("koassistant.ui.panel_store")
local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local GestureTargets = {}

-- ── The fixed ones ──────────────────────────────────────────────────────────

-- In the order of KOReader's list; `line`: a line under it there
local FIXED = {
    { id = "koassistant_chat_history", kind = "page", title = _("Chat History"),
        event = "KOAssistantChatHistory" },
    { id = "koassistant_continue_last", kind = "page", title = _("Continue Last Saved Chat"),
        event = "KOAssistantContinueLast" },
    { id = "koassistant_continue_last_opened", kind = "page", title = _("Continue Last Chat"),
        event = "KOAssistantContinueLastOpened", line = true },
    { id = "koassistant_settings", kind = "page", title = _("Settings"),
        event = "KOAssistantSettings" },
    { id = "koassistant_general_chat", kind = "page", title = _("General Chat/Action"),
        event = "KOAssistantGeneralChat" },
    { id = "koassistant_book_chat", kind = "page", title = _("Book Chat/Action"),
        event = "KOAssistantBookChat", book = true },
    { id = "koassistant_book_overview", kind = "page", title = _("Book Hub"),
        event = "KOAssistantBookOverview", book = true },
    { id = "koassistant_ai_settings", kind = "panel", title = _("Quick Settings"),
        event = "KOAssistantAISettings" },
    { id = "koassistant_quick_actions", kind = "panel", title = _("Quick Actions"),
        event = "KOAssistantQuickActions", book = true, line = true },
    { id = "koassistant_library_actions", kind = "page", title = _("Library Chat/Action"),
        event = "KOAssistantLibraryActions" },
    { id = "koassistant_toggle_dictionary_bypass", kind = "setting", title = _("Toggle Dictionary Bypass"),
        event = "KOAssistantToggleDictionaryBypass" },
    { id = "koassistant_toggle_highlight_bypass", kind = "setting", title = _("Toggle Highlight Bypass"),
        event = "KOAssistantToggleHighlightBypass", line = true },
    { id = "koassistant_select_from_page", kind = "page", title = _("Select from Page Image"),
        event = "KOAssistantSelectFromPage", book = true },
    { id = "koassistant_translate_page", kind = "page", title = _("Translate Page"),
        event = "KOAssistantTranslatePage", book = true, line = true },
    -- (a tile's name, which it had before it stood here: its gestures count)
    { id = "koassistant_tile_sync_now", kind = "page", title = _("Sync Now"),
        event = "KOAssistantTile", arg = "sync_now", line = true },
}
GestureTargets.FIXED = FIXED
local FIXED_BY_ID = {}
for _idx, target in ipairs(FIXED) do FIXED_BY_ID[target.id] = target end

local PANELS = { quick_settings = "koassistant_ai_settings", quick_actions = "koassistant_quick_actions" }
local OWN_PANEL, ACTION, TILE = "koassistant_panel_", "koassistant_action_", "koassistant_tile_"

-- ── What a thing's target is ────────────────────────────────────────────────

local function featuresOf(plugin) return plugin.settings:readSetting("features") or {} end

--- A panel's target.
function GestureTargets.forPanel(plugin, panel_id)
    if PANELS[panel_id] then return FIXED_BY_ID[PANELS[panel_id]] end
    return {
        id = OWN_PANEL .. panel_id, kind = "panel", title = PanelStore.name(featuresOf(plugin), panel_id),
        event = "KOAssistantPanel", arg = panel_id,
    }
end

-- An action in one of the places it is listed under
local function actionTarget(context, action)
    return {
        id = ACTION .. context .. "_" .. action.id, kind = "action", title = action.text or action.id,
        context = context, action_id = action.id,
        book = not Constants.contextIncludes(context, "general"),
    }
end

--- An action's target, or nil for one that no gesture can run (it needs a
--- selected passage, or books that are picked first).
function GestureTargets.forAction(plugin, action)
    local manager = require("koassistant.ui.prompts_manager"):new(plugin)
    if not action.id or not manager:isGestureCompatibleContext(action.context) then return nil end
    local target = actionTarget(action.context, action)
    local contexts = Constants.expandContext(action.context)
    if #contexts > 1 then
        target.also = {}
        for i, context in ipairs(contexts) do target.also[i] = ACTION .. context .. "_" .. action.id end
    end
    -- (its page says that it is in KOReader's list, and there it is)
    target.tick = function() manager:setGestureEnabled(action, true) end
    return target
end

--- A tile's target (koassistant/ui/panel_tiles.lua): its gesture does what a tap
--- on it does. Nil for a line, for an action no gesture can run, and for one of
--- KOReader's own functions: KOReader's Gesture manager gives those theirs.
function GestureTargets.forTile(plugin, tile)
    if tile.kind == "line" or tile.kind == "koreader" then return nil end
    if tile.gesture then return FIXED_BY_ID[tile.gesture] end
    if tile.panel_id then return GestureTargets.forPanel(plugin, tile.panel_id) end
    if tile.action then return GestureTargets.forAction(plugin, tile.action) end
    return {
        id = TILE .. tile.id, kind = tile.kind, title = tile.title or tile.name,
        event = "KOAssistantTile", arg = tile.id, book = tile.needs == "book",
    }
end

-- ── KOReader's list ─────────────────────────────────────────────────────────

--- Puts a target into KOReader's list, unless it is there.
function GestureTargets.register(plugin, target)
    require("dispatcher"):registerAction(target.id, {
        category = "none",
        event = target.event or plugin:actionGestureEvent(target.context, target.action_id),
        arg = target.arg,
        title = T(_("KOAssistant: %1"), target.title),
        general = not target.book,
        reader = target.book or target.context == "book+general" or nil,
        separator = target.line,
    })
end

--- The same for one whose words have changed.
function GestureTargets.registerAgain(plugin, target)
    require("dispatcher"):removeAction(target.id)
    GestureTargets.register(plugin, target)
end

--- One that is gone for good: its gestures are free again.
-- @return number how many it had
function GestureTargets.forget(plugin, target)
    require("dispatcher"):removeAction(target.id)
    return (GesturePicker.forget(plugin, target.id))
end

-- The actions that are targets now: the ticked ones, unless the reader wants none
-- in KOReader's list (Show Actions in KOReader's Gesture List), and each that has a gesture,
-- which would do nothing otherwise
local function actionTargets(plugin, data)
    local service, targets, have = plugin.action_service, {}, {}
    if not service then return targets end
    local function add(context, action_id)
        local target_id = context and ACTION .. context .. "_" .. action_id
        if not target_id or have[target_id] then return end
        have[target_id] = true
        local action = service:getAction(context, action_id)
        if action then targets[#targets + 1] = actionTarget(context, action) end
    end
    if featuresOf(plugin).show_in_gesture_menu ~= false then
        for key in pairs(service:getGestureActions() or {}) do add(key:match("^([^:]+):(.+)$")) end
    end
    for _idx, id in ipairs(GesturePicker.boundIds(data, ACTION)) do
        local context, action_id = id:match("^" .. ACTION .. "(book%+general)_(.+)$")
        if not context then context, action_id = id:match("^" .. ACTION .. "(%a+)_(.+)$") end
        add(context, action_id)
    end
    table.sort(targets, function(a, b)
        if a.title ~= b.title then return a.title < b.title end
        return a.id < b.id
    end)
    return targets
end

local function panelTargets(plugin)
    local targets = {}
    for _idx, panel in ipairs(PanelStore.all(featuresOf(plugin))) do
        if panel.own then targets[#targets + 1] = GestureTargets.forPanel(plugin, panel.id) end
    end
    return targets
end

-- The tiles that have a gesture, but the one that is always there
local function tileTargets(plugin, data)
    local targets = {}
    for _idx, id in ipairs(GesturePicker.boundIds(data, TILE)) do
        local tile = not FIXED_BY_ID[id] and require("koassistant.ui.panel_tiles").get(plugin, id:sub(#TILE + 1))
        if tile then targets[#targets + 1] = GestureTargets.forTile(plugin, tile) end
    end
    return targets
end

--- Every target there is, in KOReader's list from now on (at a start). Plugins
--- start in the order of their paths, so KOReader's own for gestures may still be
--- to come (ours in the reader's own folder, its in the app's): the gestures are
--- then read from its file.
function GestureTargets.registerAll(plugin)
    local data = (GesturePicker.access(plugin))
    for _idx, targets in ipairs({
        function() return FIXED end,
        function() return actionTargets(plugin, data) end,
        function() return panelTargets(plugin) end,
        function() return tileTargets(plugin, data) end,
    }) do
        -- (a broken action or tile must not cost the reader the plugin's start)
        local ok, err = pcall(function()
            for _j, target in ipairs(targets()) do GestureTargets.register(plugin, target) end
        end)
        if not ok then logger.warn("KOAssistant: could not register gestures:", err) end
    end
end

-- ── Giving one ──────────────────────────────────────────────────────────────

--- Whether gestures can be given on this device (KOReader has them on a touch
--- screen alone).
function GestureTargets.offered() return require("device"):isTouchDevice() == true end

local function namesOf(target)
    local ids = { target.id }
    for _idx, id in ipairs(target.also or {}) do ids[#ids + 1] = id end
    return ids
end

-- Its gestures: { { section, slot, id }, ... }
local function bindingsOf(plugin, target)
    local data, all = (GesturePicker.access(plugin)), {}
    for _idx, id in ipairs(namesOf(target)) do
        for _j, b in ipairs(GesturePicker.bindingsFor(data, id)) do
            all[#all + 1] = { section = b.section, slot = b.slot, id = id }
        end
    end
    return all
end

local function gestureWords(b)
    return T(_("%1 (%2)"), GesturePicker.slotLabel(b.slot), GesturePicker.modeLabel(b.section))
end

--- A target's gestures in words, or nil where it has none.
function GestureTargets.words(plugin, target)
    local parts = {}
    for i, b in ipairs(bindingsOf(plugin, target)) do parts[i] = gestureWords(b) end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

local function notify(text)
    UIManager:show(require("ui/widget/notification"):new{ text = text, timeout = 2 })
end

-- Where a gesture for it can work, the place the reader is in first
local function placesOf(plugin, target)
    if target.gone then return {} end
    if target.book then return { "gesture_reader" } end
    if plugin.ui and plugin.ui.document then return { "gesture_reader", "gesture_fm" } end
    return { "gesture_fm", "gesture_reader" }
end

--- The picker of a gesture for it, which then works at once.
-- @param section_key string|nil "gesture_reader" | "gesture_fm"; nil: the place
--   the reader is in
-- @param on_done function(slot|nil) runs after a pick
-- @param on_cancel function runs when the reader picks none
function GestureTargets.pick(plugin, target, section_key, on_done, on_cancel)
    GesturePicker.show({
        plugin = plugin, action_id = target.id, action_label = target.title,
        section_key = section_key or placesOf(plugin, target)[1],
        on_done = function(slot, how)
            if slot then
                GestureTargets.register(plugin, target)
                if target.tick then target.tick() end
                notify(T(how == "live" and _("Gesture assigned: %1") or _("Gesture assigned: %1 (after a restart)"),
                    GesturePicker.slotLabel(slot)))
            end
            on_done(slot)
        end,
        on_cancel = on_cancel,
    })
end

--- The gestures of one thing: a row for each it has, which takes that one away,
--- and one for each place it works in, which leads to the picker.
-- @param back function runs at the end, whatever was done
function GestureTargets.show(plugin, target, back)
    local dialog
    local function leave()
        UIManager:close(dialog)
        back()
    end
    local rows = {}
    for i, b in ipairs(bindingsOf(plugin, target)) do
        rows[i] = { { text = T(_("Remove: %1"), gestureWords(b)), callback = function()
            local how = GesturePicker.remove(plugin, b.section, b.slot, b.id)
            leave()
            notify(how == "live" and _("Gesture removed.") or _("Gesture removed (after a restart)."))
        end } }
    end
    for _idx, section_key in ipairs(placesOf(plugin, target)) do
        rows[#rows + 1] = { { text = T(_("Add a gesture (%1)…"), GesturePicker.modeLabel(section_key)), callback = function()
            UIManager:close(dialog)
            GestureTargets.pick(plugin, target, section_key, back,
                function() GestureTargets.show(plugin, target, back) end)
        end } }
    end
    rows[#rows + 1] = { { text = _("Back"), id = "close", callback = leave } }
    dialog = require("ui/widget/buttondialog"):new{
        title = T(_("Gestures for: %1"), target.title),
        buttons = rows,
        tap_close_callback = back,
    }
    UIManager:show(dialog)
end

-- ── The Gestures page ───────────────────────────────────────────────────────

local GROUPS = {
    { kind = "panel", name = _("Panels") },
    { kind = "page", name = _("KOAssistant's Functions") },
    { kind = "setting", name = _("Settings") },
    { kind = "action", name = _("Actions") },
    { kind = "gone", name = _("No Longer There") },
}

-- What the page lists: the fixed ones, and what registerAll puts beside them. A
-- gesture that still names something of ours that is gone comes last, to be taken
-- off (KOReader's own list says "Unknown item" there)
local function pageTargets(plugin, data)
    local by_kind, known = {}, {}
    for _idx, group in ipairs(GROUPS) do by_kind[group.kind] = {} end
    local function add(target)
        for _idx, id in ipairs(namesOf(target)) do known[id] = true end
        table.insert(by_kind[target.kind], target)
    end
    for _idx, targets in ipairs({ FIXED, panelTargets(plugin), tileTargets(plugin, data), actionTargets(plugin, data) }) do
        for _j, target in ipairs(targets) do add(target) end
    end
    for _idx, id in ipairs(GesturePicker.boundIds(data, "koassistant_", known)) do
        add({ id = id, kind = "gone", gone = true, title = _("Something that no longer exists") })
    end
    return by_kind
end

--- Everything of ours that can have a gesture, with the gestures it has: Settings
--- → Gestures. A tap opens the window that gives one or takes one away.
-- @param on_close function|nil runs when the reader closes it
function GestureTargets.showPage(plugin, on_close)
    local menu
    local draw
    local function items()
        local data = (GesturePicker.access(plugin))
        local by_kind, rows = pageTargets(plugin, data), {}
        for _idx, group in ipairs(GROUPS) do
            if #by_kind[group.kind] > 0 then
                rows[#rows + 1] = { text = group.name, list_row = { heading = true }, callback = function() end }
            end
            for _j, target in ipairs(by_kind[group.kind]) do
                rows[#rows + 1] = {
                    text = target.title,
                    list_row = { detail = GestureTargets.words(plugin, target) or _("No gesture") },
                    callback = function() GestureTargets.show(plugin, target, draw) end,
                }
            end
        end
        return rows
    end
    draw = function() menu:switchItemTable(nil, items(), -1) end
    local _data, live = GesturePicker.access(plugin)
    menu = require("koassistant.ui.list_rows").page{
        title = _("Gestures"), subtitle = _("Tap = give a gesture or remove one"), items = items(),
        plugin = plugin, on_close = on_close,
        on_hold = function(item) item.callback() end,
        rows = function()
            return { { text = _("All Panels…"), callback = function()
                require("koassistant.ui.panel_editor").showPanels(plugin, draw)
            end } }
        end,
    }
    if not live then
        require("koassistant.ui.full_page").describe(menu,
            _("KOReader's gesture plugin is not loaded here, so a change takes effect after a restart."))
    end
end

return GestureTargets
