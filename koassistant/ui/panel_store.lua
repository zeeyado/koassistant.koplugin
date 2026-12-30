--[[--
What stands on which panel, and in which order: THE reader and the writer of
`features.panels` (B501). Pure on the settings' `features` table: it draws
nothing (koassistant/ui/panels.lua does) and knows no tile
(koassistant/ui/panel_tiles.lua does).

What is kept is a list of records, one for each panel the reader has arranged
or made:

    { id = "quick_settings", left = false, tiles = { ... }, seen = { ... } }
    { id = "own_<time>_<number>", name = "Evening", tiles = { ... } }

    name    a panel of the reader's own has one; Quick Settings and Quick
            Actions have none here

    tiles   the panel's tiles, in the reader's order. A tile is its id, a
            string, or a table with that `id` where more has to be kept: an
            action that custom_actions.lua gives no id of its own is only a
            place there ("config_3") and keeps its `name` beside it; one of
            KOReader's own functions keeps what it is run with, its `run`
    seen    the shipped tiles this list knew when it was last arranged. A
            shipped tile that is in neither came with an update: it stands
            beside the one it ships next to. One that is only here was taken off
    left    the words of its tiles at the left (true) or in the middle

One of the two with no record, or one without `tiles`, shows what it ships
with, also after an update changes that. One of the reader's own holds what
they put there and nothing else: an update never adds to it. Its id is never
used again, so a gesture that still names a deleted panel opens no other one.

The ids of tiles:

    web_search          a tile of ours (panel_tiles.lua)
    action:<id>         an action about the open book
    action:general:<id> a general action
    setting:<id>        a row of the Settings menu
    panel:<id>          a panel of the reader's own (Quick Settings and Quick
                        Actions are tiles of ours)
    koreader:<id>=<value>  one of KOReader's own functions, or another plugin's,
                        with the value it is run with (koreader_functions.lua)
    line:<n>            a separator between tiles (<n>: only to tell two apart)

@module koassistant.ui.panel_store
]]

local _ = require("koassistant.core.gettext")

local PanelStore = {}

local ACTION, GENERAL, SETTING, LINE = "action:", "action:general:", "setting:", "line:"
local PANEL, OWN, KOREADER = "panel:", "own_", "koreader:"

-- ── The ids of tiles ────────────────────────────────────────────────────────

--- The id of an action's tile. `general`: a general action
function PanelStore.actionId(action_id, general)
    return (general and GENERAL or ACTION) .. action_id
end

--- @return string|nil the action an id is about, boolean whether it is a general one
function PanelStore.actionOf(tile_id)
    local general = tile_id:match("^" .. GENERAL .. "(.+)$")
    if general then return general, true end
    return tile_id:match("^" .. ACTION .. "(.+)$"), false
end

--- The id of the tile of a row of the Settings menu
function PanelStore.settingId(item_id) return SETTING .. item_id end

--- @return string|nil the Settings row an id is about
function PanelStore.settingOf(tile_id) return tile_id:match("^" .. SETTING .. "(.+)$") end

--- The id of the tile that opens a panel of the reader's own
function PanelStore.panelId(panel_id) return PANEL .. panel_id end

--- @return string|nil the panel of the reader's own an id is about
function PanelStore.panelOf(tile_id) return tile_id:match("^" .. PANEL .. "(.+)$") end

--- What a panel keeps for one of KOReader's own functions. The same one with
--- another value is another tile.
-- @param value what it is run with (true where it takes none)
function PanelStore.functionEntry(function_id, value)
    local words = type(value) == "table" and table.concat(value, "/") or tostring(value)
    return { id = KOREADER .. function_id .. "=" .. words, run = { [function_id] = value } }
end

function PanelStore.isFunction(tile_id) return tile_id:sub(1, #KOREADER) == KOREADER end

function PanelStore.isLine(tile_id) return tile_id:sub(1, #LINE) == LINE end

--- A tile's id, however it is kept
function PanelStore.idOf(entry) return type(entry) == "table" and entry.id or entry end

-- ── What a panel ships with ─────────────────────────────────────────────────

-- What is changed while reading has a tile of its own, with more of them than one
-- reader needs: taking one off is a long press. What is set once, and the lists of
-- what was saved, share one
local QUICK_SETTINGS = {
    "model", "extended_thinking",
    "behavior", "domain",
    "web_search", "book_tools",
    "quick_answer", "spoiler",
    "minimal_popup", "languages",
    "dictionary_language", "translation_language",
    "d_bypass", "h_bypass",
    "long_press", "text_extraction",
    "line:1",
    "general_chat", "continue_last_chat",
    "library_actions", "browse",
    "background_tasks",
    "quick_actions", "more_settings",
}

-- Until v0.27 (`adoptOldLists`): never changed again
local QUICK_SETTINGS_BEFORE = {
    "provider", "model", "behavior", "domain",
    "extended_thinking", "web_search",
    "book_tools", "quick_answer", "spoiler",
    "minimal_popup",
    "h_bypass", "d_bypass",
    "language", "translation_language", "dictionary_language",
    "text_extraction",
    "chat_history", "browse_notebooks", "browse_artifacts", "background_tasks", "book_groups",
    "library_actions",
    "general_chat", "continue_last_chat",
    "manage_actions", "quick_actions",
    "more_settings",
}

-- A shipped tile that took the place of others, with one of those: it is nothing
-- new to a list that was arranged while those came with the panel
local IN_PLACE_OF = {
    long_press = "h_bypass", languages = "language", browse = "chat_history",
    book_last_chat = "continue_last_chat",
}

-- A tile that was made one with another: a panel that keeps it shows that one
local NOW = { language = "languages" }

-- (after the actions)
local QUICK_ACTIONS = {
    "translate_page", "select_from_page",
    "line:1",
    "new_book_chat", "book_last_chat", "general_chat", "book_chats",
    "notebook", "view_caches", "background_tasks", "book_group", "book_overview",
    "book_settings", "ai_quick_settings",
}

-- Until v0.27 (`adoptOldLists`): never changed again
local QUICK_ACTIONS_BEFORE = {
    "translate_page", "new_book_chat", "continue_last_chat", "general_chat", "book_chats",
    "notebook", "view_caches", "background_tasks", "book_group", "book_overview",
    "book_settings", "ai_quick_settings",
}

-- `left`: how the words of its tiles stand as shipped
local SHIPPED = {
    { id = "quick_settings", name = _("Quick Settings"), left = true,
        tiles = function() return QUICK_SETTINGS end },
    { id = "quick_actions", name = _("Quick Actions"), left = false,
        -- the built-in actions with `in_quick_actions = <n>`, by that number
        tiles = function()
            local actions = {}
            for _idx, action in pairs(require("koassistant.prompts.actions").book or {}) do
                if action.in_quick_actions then actions[#actions + 1] = action end
            end
            table.sort(actions, function(a, b) return a.in_quick_actions < b.in_quick_actions end)
            local ids = {}
            for i, action in ipairs(actions) do ids[i] = PanelStore.actionId(action.id) end
            for _idx, id in ipairs(QUICK_ACTIONS) do ids[#ids + 1] = id end
            return ids
        end },
}
local BY_ID = {}
for _idx, panel in ipairs(SHIPPED) do BY_ID[panel.id] = panel end

--- The tiles a panel ships with, a list of its own
function PanelStore.shipped(id)
    local ids = {}
    for i, tile_id in ipairs(BY_ID[id] and BY_ID[id].tiles() or {}) do ids[i] = tile_id end
    return ids
end

-- ── Reading ─────────────────────────────────────────────────────────────────

local function recordsOf(features)
    return type(features.panels) == "table" and features.panels or {}
end

local function recordOf(features, id)
    for i, record in ipairs(recordsOf(features)) do
        if type(record) == "table" and record.id == id then return record, i end
    end
end

-- A panel of the reader's own, by its record
local function ownName(record)
    return type(record) == "table" and not BY_ID[record.id] and type(record.name) == "string" and record.name or nil
end

local function setOf(...)
    local set = {}
    for _idx, list in ipairs({ ... }) do
        for _j, entry in ipairs(list) do set[PanelStore.idOf(entry)] = true end
    end
    return set
end

local function placeOf(entries, tile_id)
    for i, entry in ipairs(entries) do
        if PanelStore.idOf(entry) == tile_id then return i end
    end
end

-- The shipped tiles `known` does not name, each beside the one it ships next
-- to: after the nearest before it that is there, else before the nearest after
-- it, else at the end
local function withNew(entries, shipped, known)
    for i, tile_id in ipairs(shipped) do
        if not (known[tile_id] or known[IN_PLACE_OF[tile_id]] or PanelStore.isLine(tile_id)) then
            local at
            for j = i - 1, 1, -1 do
                local before = placeOf(entries, shipped[j])
                if before then at = before + 1 break end
            end
            if not at then
                for j = i + 1, #shipped do
                    at = placeOf(entries, shipped[j])
                    if at then break end
                end
            end
            table.insert(entries, at or #entries + 1, tile_id)
        end
    end
    return entries
end

--- The panels there are: the two that come with the plugin, then the reader's own
--- in the order they were made: { { id, name, own = true or nil }, ... }
function PanelStore.all(features)
    local out = {}
    for i, panel in ipairs(SHIPPED) do out[i] = { id = panel.id, name = panel.name } end
    for _idx, record in ipairs(recordsOf(features)) do
        if ownName(record) then out[#out + 1] = { id = record.id, name = record.name, own = true } end
    end
    return out
end

--- A panel's name, nil where there is no such panel (any more)
function PanelStore.name(features, id)
    if BY_ID[id] then return BY_ID[id].name end
    return ownName(recordOf(features, id))
end

--- Whether the panel is one of the reader's own
function PanelStore.isOwn(features, id) return ownName(recordOf(features, id)) ~= nil end

--- Whether the reader has arranged the panel (it keeps a list of its own)
function PanelStore.isArranged(features, id)
    local record = recordOf(features, id)
    return record ~= nil and type(record.tiles) == "table"
end

--- A panel's tiles as they are kept (ids, or tables with an `id`), in its
--- order, whether they can show now or not. A list of its own; nothing is
--- written.
function PanelStore.tiles(features, id)
    local record = recordOf(features, id)
    if not (record and type(record.tiles) == "table") then return PanelStore.shipped(id) end
    local entries, have = {}, setOf(record.tiles)
    for _idx, entry in ipairs(record.tiles) do
        local now = NOW[entry]
        -- (where that one stands on it too, once)
        if not (now and have[now]) then entries[#entries + 1] = now or entry end
    end
    return withNew(entries, PanelStore.shipped(id), setOf(entries, record.seen or {}))
end

--- Whether the tile is on the panel
function PanelStore.holds(features, id, tile_id)
    return placeOf(PanelStore.tiles(features, id), tile_id) ~= nil
end

--- Whether the words of its tiles stand at the left
function PanelStore.isLeft(features, id)
    local record = recordOf(features, id)
    if record and record.left ~= nil then return record.left == true end
    return BY_ID[id] ~= nil and BY_ID[id].left
end

--- An id for one more line on the panel
function PanelStore.newLine(features, id)
    local entries, n = PanelStore.tiles(features, id), 1
    while placeOf(entries, LINE .. n) do n = n + 1 end
    return LINE .. n
end

-- ── Changing ────────────────────────────────────────────────────────────────

--- Changes the panels and saves them.
-- @param settings the plugin's settings
-- @param change function(features): what it answers is given back
function PanelStore.change(settings, change)
    local features = settings:readSetting("features") or {}
    local answer = change(features)
    settings:saveSetting("features", features)
    settings:flush()
    return answer
end

local function ownRecord(features, id)
    local record = recordOf(features, id)
    if record then return record end
    if type(features.panels) ~= "table" then features.panels = {} end
    record = { id = id }
    features.panels[#features.panels + 1] = record
    return record
end

--- Keeps a list of tiles as the panel's own
function PanelStore.setTiles(features, id, entries)
    local record = ownRecord(features, id)
    local seen, have = {}, {}
    for _idx, list in ipairs({ record.seen or {}, PanelStore.shipped(id) }) do
        for _j, tile_id in ipairs(list) do
            if not have[tile_id] and not PanelStore.isLine(tile_id) then
                have[tile_id] = true
                seen[#seen + 1] = tile_id
            end
        end
    end
    record.tiles, record.seen = entries, BY_ID[id] and seen or nil
end

--- The panel's tiles in the order a screen shows them now, those it took out
--- left out.
-- @param entries list of tiles, or of their ids alone (a tile that is on the
--   panel stays as it is kept)
-- @param unseen function(entry) -> true for a tile that screen did not show (an
--   action that is turned off): it stays, behind the tile it stood behind
function PanelStore.arrange(features, id, entries, unseen)
    local before, kept, now = PanelStore.tiles(features, id), {}, {}
    for _idx, entry in ipairs(before) do kept[PanelStore.idOf(entry)] = entry end
    for i, entry in ipairs(entries) do now[i] = kept[PanelStore.idOf(entry)] or entry end
    local last = 0
    for _idx, entry in ipairs(before) do
        local at = placeOf(now, PanelStore.idOf(entry))
        if not at and unseen(entry) then
            at = last + 1
            table.insert(now, at, entry)
        end
        last = at or last
    end
    PanelStore.setTiles(features, id, now)
end

--- Puts a tile on the panel, last, unless it is there.
function PanelStore.put(features, id, entry)
    local entries = PanelStore.tiles(features, id)
    if placeOf(entries, PanelStore.idOf(entry)) then return end
    entries[#entries + 1] = entry
    PanelStore.setTiles(features, id, entries)
end

--- Puts a tile in the place of another one: a function of KOReader's with another
--- value. Where the new one is on the panel already, the old one just goes.
function PanelStore.swap(features, id, tile_id, entry)
    local entries = PanelStore.tiles(features, id)
    local at = placeOf(entries, tile_id)
    if not at or tile_id == PanelStore.idOf(entry) then return end
    if placeOf(entries, PanelStore.idOf(entry)) then table.remove(entries, at) else entries[at] = entry end
    PanelStore.setTiles(features, id, entries)
end

--- Takes a tile off the panel.
function PanelStore.take(features, id, tile_id)
    local entries = PanelStore.tiles(features, id)
    local at = placeOf(entries, tile_id)
    if not at then return end
    table.remove(entries, at)
    PanelStore.setTiles(features, id, entries)
end

--- Moves a tile to the place of another (or puts it there, where it is not on
--- the panel yet): it stands then where that one stood on the screen. Without
--- another: at the end. A line goes in front of the other one.
-- @param entry the tile, or its id
function PanelStore.moveTo(features, id, entry, target_id)
    local tile_id = PanelStore.idOf(entry)
    if tile_id == target_id then return end
    local entries = PanelStore.tiles(features, id)
    local from, to = placeOf(entries, tile_id), target_id and placeOf(entries, target_id)
    -- One that stood before the other, with no line between them, gets its place
    -- by going behind it: what stands between them moves up by one
    local behind = from ~= nil and to ~= nil and from < to and not PanelStore.isLine(tile_id)
    if behind then
        for i = from, to do
            if PanelStore.isLine(PanelStore.idOf(entries[i])) then behind = false end
        end
    end
    if from then entry = table.remove(entries, from) end
    local at = to and placeOf(entries, target_id)
    table.insert(entries, at and (behind and at + 1 or at) or #entries + 1, entry)
    PanelStore.setTiles(features, id, entries)
end

-- ── The reader's own panels ─────────────────────────────────────────────────

--- Makes a panel with no tiles.
-- @return string its id
function PanelStore.create(features, name)
    local id
    repeat
        id = string.format("%s%d_%d", OWN, os.time(), math.random(1000, 9999))
    until not recordOf(features, id)
    local record = ownRecord(features, id)
    record.name, record.tiles = name, {}
    return id
end

function PanelStore.rename(features, id, name)
    local record = recordOf(features, id)
    if ownName(record) then record.name = name end
end

--- Deletes a panel of the reader's own, and the tiles that open it on others.
-- @return boolean whether there was one
function PanelStore.delete(features, id)
    local record, at = recordOf(features, id)
    if not ownName(record) then return false end
    table.remove(features.panels, at)
    PanelStore.forget(features, PanelStore.panelId(id))
    return true
end

--- Turns the words of its tiles to the left or to the middle
function PanelStore.setLeft(features, id, left) ownRecord(features, id).left = left end

--- Back to what the panel ships with (how its words stand is not touched)
-- @return table|nil what the reader had on it, for `restore`
function PanelStore.reset(features, id)
    local record = recordOf(features, id)
    local was = record and record.tiles and { tiles = record.tiles, seen = record.seen }
    if record then record.tiles, record.seen = nil, nil end
    return was
end

--- What a reset took off it, put back
function PanelStore.restore(features, id, was)
    local record = ownRecord(features, id)
    record.tiles, record.seen = was.tiles, was.seen
end

--- The same for every panel that ships with the plugin.
function PanelStore.resetShipped(features)
    for _idx, panel in ipairs(SHIPPED) do PanelStore.reset(features, panel.id) end
end

--- Takes a tile off every panel: what it stood for is gone for good (a deleted
--- action).
-- @return boolean whether one had it
function PanelStore.forget(features, tile_id)
    local changed = false
    for _idx, record in ipairs(recordsOf(features)) do
        local at = type(record.tiles) == "table" and placeOf(record.tiles, tile_id)
        if at then
            table.remove(record.tiles, at)
            changed = true
        end
    end
    return changed
end

--- One tile takes the place of another on every panel the reader has arranged
--- (an action that became part of another one). Where the new one is there
--- already, the old one just goes.
-- @return boolean whether a panel had it
function PanelStore.replace(features, from, to)
    local changed = false
    for _idx, record in ipairs(recordsOf(features)) do
        local at = type(record.tiles) == "table" and placeOf(record.tiles, from)
        if at then
            if placeOf(record.tiles, to) then table.remove(record.tiles, at) else record.tiles[at] = to end
            changed = true
        end
    end
    return changed
end

-- ── The lists of before v0.27 ───────────────────────────────────────────────

--- Until v0.27 Quick Actions had two lists, its actions and its "utilities",
--- Quick Settings one, and each tile but an action a switch of its own that hid
--- it. Their one move into the panels' lists: what a reader has on a panel stays
--- on it, in its order, and what they had taken off stays off. A panel that is as
--- it shipped then stays unarranged, so it shows what it ships with now. The old
--- keys are left as they are, unread (whoever goes back a version finds them).
--- Main.lua's initSettings runs it once.
-- @param settings the plugin's settings (some of the lists are keys of their own there)
-- @param features the stored features
function PanelStore.adoptOldLists(settings, features)
    -- what a list held, then what is missing in it, without what was taken off, then what
    -- the panel comes with since
    -- @param shipped the tiles the panel came with then
    local function adopt(id, shipped, stored, off)
        local have, entries = {}, {}
        local ships = setOf(shipped)
        for _idx, tile_id in ipairs(stored) do
            -- (a tile of before that is none any more is dropped; an action may be the reader's own)
            if not have[tile_id] and not off[tile_id] and (ships[tile_id] or PanelStore.actionOf(tile_id)) then
                have[tile_id] = true
                entries[#entries + 1] = tile_id
            end
        end
        for tile_id in pairs(off) do have[tile_id] = true end
        withNew(entries, shipped, have)
        local same = #entries == #shipped
        for i, tile_id in ipairs(shipped) do same = same and entries[i] == tile_id end
        if not same then
            for _idx, tile_id in ipairs(shipped) do have[tile_id] = true end
            withNew(entries, PanelStore.shipped(id), have)
            -- (it knew these too: one of them that ships again some day is nothing new)
            ownRecord(features, id).seen = shipped
            PanelStore.setTiles(features, id, entries)
        end
    end
    local function listAt(key)
        local list = settings:readSetting(key)
        return type(list) == "table" and list or nil
    end

    -- Quick Settings
    local off = {}
    for _idx, tile_id in ipairs(QUICK_SETTINGS_BEFORE) do
        if features["qs_show_" .. tile_id] == false then off[tile_id] = true end
    end
    adopt("quick_settings", QUICK_SETTINGS_BEFORE, listAt("qs_items_order") or QUICK_SETTINGS_BEFORE, off)
    if features.qs_left_align == false then PanelStore.setLeft(features, "quick_settings", false) end

    -- Quick Actions: the actions, then the rest. What this panel called
    -- chat_history are the open book's chats: a tile of its own beside the other
    -- panel's, which is every book's
    local names = { chat_history = "book_chats" }
    -- (the actions it came with then: today's, and About after Recap)
    local actions_before = {}
    for _idx, tile_id in ipairs(PanelStore.shipped("quick_actions")) do
        if PanelStore.actionOf(tile_id) then actions_before[#actions_before + 1] = tile_id end
        if tile_id == PanelStore.actionId("recap") then
            actions_before[#actions_before + 1] = PanelStore.actionId("book_info")
        end
    end
    local stored, actions = {}, listAt("quick_actions_list")
    off = {}
    for _idx, action_id in ipairs(listAt("_dismissed_quick_actions") or {}) do off[PanelStore.actionId(action_id)] = true end
    if actions then
        for _idx, action_id in ipairs(actions) do
            stored[#stored + 1] = PanelStore.actionId(action_id)
            off[PanelStore.actionId(action_id)] = nil
        end
    else
        for _idx, tile_id in ipairs(actions_before) do stored[#stored + 1] = tile_id end
    end
    for _idx, tile_id in ipairs(QUICK_ACTIONS_BEFORE) do
        local old = tile_id == names.chat_history and "chat_history" or tile_id
        if features["qa_show_" .. old] == false then off[tile_id] = true end
    end
    for _idx, old in ipairs(listAt("qa_utilities_order") or QUICK_ACTIONS_BEFORE) do stored[#stored + 1] = names[old] or old end
    local shipped = {}
    for _idx, list in ipairs({ actions_before, QUICK_ACTIONS_BEFORE }) do
        for _j, tile_id in ipairs(list) do shipped[#shipped + 1] = tile_id end
    end
    adopt("quick_actions", shipped, stored, off)
    if features.qa_left_align == true then PanelStore.setLeft(features, "quick_actions", true) end
end

--- Whether Quick Settings still is a list the reader had arranged before v0.27, which
--- was kept when the panel got another set of tiles (the Setup Wizard asks about it).
-- @param settings, features as adoptOldLists takes them
function PanelStore.keepsOldQuickSettings(settings, features)
    if not PanelStore.isArranged(features, "quick_settings") then return false end
    if type(settings:readSetting("qs_items_order")) == "table" then return true end
    for _idx, tile_id in ipairs(QUICK_SETTINGS_BEFORE) do
        if features["qs_show_" .. tile_id] == false then return true end
    end
    return false
end

return PanelStore
