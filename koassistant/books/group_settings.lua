--[[--
Group settings (G1, docs/group_hub_plan.md §2.1, 2026-09-07, ref #90).

A group can hold values for the SAME per-book settings a book can (the same
sidecar keys, the same values, the same pickers). Members follow the group
through a marker stored in the book's own setting (`BookStore.marker`, see
koassistant/storage/book_store.lua: readSetting dereferences it, readRaw shows it, any
own write replaces it = "latest set wins"). Setting a value here APPLIES it:
the markers are written into every member behind a confirm naming the
member count and how many had their own value. Followers read the group's
value live; clearing a group value turns its markers into follow-global.
A book that joined by itself (a group that follows a folder, B105) is given
the markers without a question: only where it has nothing of its own, and an
Automatic X-Ray only where it asks before its first request (joinQuietly).
A member whose own pick replaced the marker is OUT OF SYNC: listed on the
screen with "Re-apply to all". Leaving a group (or deleting it) turns that
group's markers on the book into follow-global. Joining a group that has
settings asks once per add (offerJoin).

Wave 1 = what the texts are (the Type, B973), domain, Background, spoiler
protection, the image style (#132), automatic X-Ray, the categories and depth of
new X-Rays, where carried entries are listed (#116), Read Pages as Images
(B1039: a shelf of scans), the three per-book
languages, the five privacy values a book can hold (B316, B395 slice 4: a
group's Never keeps that kind of every member from every provider, as a book's
own does), and whether its books are synced with the reader's other devices (B1129)
(the chat dials stay per book for now, Q-E in the plan). Nothing new
is defined: every row opens the shared BookSettings picker on a GROUP FACADE
(`GroupSettings.facade`) — an object with the doc_settings surface the
pickers already speak, backed by the group's values, whose writes run the
apply step.

A FOLDER holds the same settings on the same screen (B108:
`GroupSettings.show{ folder = path }`), on a facade of its own
(koassistant/books/folder_settings.lua). Nothing is applied there: its books
read it by where they lie, after their own values and their group's. A book
that joins a group by itself keeps what its folder gives it (joinQuietly).

The Type took the place of two older settings (Research Mode, the type of new
X-Rays), which a group may still hold and its books still follow: for every
question here (does a book follow, has it a value of its own) the three count as
one (sameThing), and a Type set at the group brings along the books that followed
it for one of the older two (takeOver).
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

local GroupSettings = {}

local function groups() return require("koassistant.books.book_groups") end
local function folders() return require("koassistant.books.folder_settings") end
local function bookStore() return require("koassistant.storage.book_store") end
local function bookSettings() return require("koassistant.books.book_settings") end
local function displayName(group)
    return require("koassistant.books.book_groups_ui").displayName(group)
end
local WorkType = require("koassistant.books.work_type")

-- ---------------------------------------------------------------- keys + labels
--- Wave-1 keys in screen order.
function GroupSettings.keys()
    local BS = bookSettings()
    return {
        BS.KEY_TYPE, BS.KEY_DOMAIN, BS.KEY_BACKGROUND, BS.KEY_SPOILER_FREE, BS.KEY_IMAGE_STYLE,
        BS.KEY_IMAGE_LAYOUT, BS.KEY_TEXT_ALONG, BS.KEY_PAGE_HOLD,
        BS.KEY_XRAY_AUTO, BS.KEY_XRAY_CATEGORIES, BS.KEY_XRAY_STATUS, BS.KEY_XRAY_DEPTH,
        BS.KEY_XRAY_INSTRUCTIONS, BS.KEY_XRAY_SPACING, BS.KEY_XRAY_CARRIED,
        -- (set before a text had a Type, and counting until one is picked)
        BS.KEY_RESEARCH, BS.KEY_XRAY_TYPE,
        BS.KEY_RESPONSE_LANG, BS.KEY_TRANSLATION_LANG, BS.KEY_DICTIONARY_LANG, BS.KEY_TEXT_LANG,
        BS.KEY_TEXT_EXTRACTION, BS.KEY_HIGHLIGHTS_SHARING, BS.KEY_ANNOTATIONS_SHARING,
        BS.KEY_NOTEBOOK_SHARING, BS.KEY_NEARBY_TEXT, BS.KEY_SYNC,
    }
end

-- The privacy kinds a group can hold a value for, in screen order.
local PRIVACY_KINDS = { "book_text", "highlights", "annotations", "notebook", "nearby_text" }

--- Plain name of a setting, for confirms and toasts.
--- @param host table|nil { plugin } (it names an action of the reader's own)
function GroupSettings.keyLabel(key, host)
    local BS = bookSettings()
    local labels = {
        [BS.KEY_TYPE] = _("Type"),
        [BS.KEY_DOMAIN] = _("Domain"),
        [BS.KEY_BACKGROUND] = _("Background"),
        [BS.KEY_SPOILER_FREE] = _("Spoiler protection"),
        [BS.KEY_IMAGE_STYLE] = _("Image style"),
        [BS.KEY_IMAGE_LAYOUT] = _("Image layout"),
        [BS.KEY_TEXT_ALONG] = _("Send with every request"),
        [BS.KEY_PAGE_HOLD] = _("Read pages as images"),
        [BS.KEY_RESEARCH] = _("Type"),
        [BS.KEY_XRAY_AUTO] = _("Automatic X-Ray"),
        [BS.KEY_XRAY_CATEGORIES] = _("New X-Ray categories"),
        [BS.KEY_XRAY_STATUS] = _("New X-Ray Current State"),
        [BS.KEY_XRAY_DEPTH] = _("New X-Ray depth"),
        [BS.KEY_XRAY_TYPE] = _("New X-Ray type"),
        [BS.KEY_XRAY_INSTRUCTIONS] = _("X-Ray instructions"),
        [BS.KEY_XRAY_CARRIED] = _("Entries from other books"),
        [BS.KEY_XRAY_SPACING] = _("Checkpoint spacing"),
        [BS.KEY_RESPONSE_LANG] = _("AI response language"),
        [BS.KEY_TRANSLATION_LANG] = _("Translation language"),
        [BS.KEY_DICTIONARY_LANG] = _("Dictionary language"),
        [BS.KEY_TEXT_LANG] = _("Book text language"),
        [BS.KEY_TEXT_EXTRACTION] = _("Book text"),
        [BS.KEY_HIGHLIGHTS_SHARING] = _("Highlights"),
        [BS.KEY_ANNOTATIONS_SHARING] = _("Notes"),
        [BS.KEY_NOTEBOOK_SHARING] = _("Notebook"),
        [BS.KEY_NEARBY_TEXT] = _("Text around what you tap"),
        [BS.KEY_SYNC] = _("Sync between devices"),
    }
    if labels[key] then return labels[key] end
    local action_name = require("koassistant.ui.kept_source").nameOfKey(key, host and host.plugin)
    return action_name and T(_("Source of %1"), action_name) or key
end

-- The saved features, for the value labels that name a domain.
local function hostFeatures(host)
    local plugin = host and host.plugin
    return plugin and plugin.settings and plugin.settings:readSetting("features") or nil
end

-- Whether a key is one of the privacy values.
local function isPrivacyKey(key)
    for _idx, k in pairs(bookSettings().PRIVACY_KEY_OF_KIND) do
        if k == key then return true end
    end
    return false
end

local function domainName(id, features)
    if id == "_none" then return _("None") end
    local DomainLoader = require("koassistant.prompts.domain_loader")
    for _i, d in ipairs(DomainLoader.getSortedDomains(features.custom_domains or {})) do
        if d.id == id then return d.name or d.display_name or id end
    end
    return id
end

--- Short label of a group VALUE for one key ("not set" when nil).
function GroupSettings.valueLabel(key, v, features, facade)
    local BS = bookSettings()
    if key == BS.KEY_BACKGROUND then
        return BS.backgroundRowLabel(facade)
    end
    if key == BS.KEY_XRAY_INSTRUCTIONS then return BS.xrayInstructionsRowLabel(facade) end
    -- an older stored style may stand for a layout (BookSettings.getImageLayout)
    if key == BS.KEY_IMAGE_STYLE and facade then v = BS.getImageStyle(facade) end
    if key == BS.KEY_IMAGE_LAYOUT and facade then v = BS.getImageLayout(facade) end
    if v == nil then return _("not set") end
    if key == BS.KEY_TYPE then return WorkType.label(v) end
    -- (what it stands for: BookSettings.pickedType)
    if key == BS.KEY_RESEARCH then return WorkType.label(v and "paper" or WorkType.AUTO) end
    if key == BS.KEY_DOMAIN then return domainName(v, features or {}) end
    if key == BS.KEY_SPOILER_FREE or key == BS.KEY_SYNC then return v and _("On") or _("Off") end
    if key == BS.KEY_IMAGE_STYLE then return BS.imageStyleLabel(v, features) end
    if key == BS.KEY_IMAGE_LAYOUT then return BS.imageLayoutLabel(v) end
    if key == BS.KEY_TEXT_ALONG then return BS.textAlongLabel(v) end
    if key == BS.KEY_PAGE_HOLD then return BS.pageHoldLabel(v) end
    if key == BS.KEY_XRAY_AUTO then return v == "on" and _("On") or _("Off") end
    if key == BS.KEY_XRAY_CATEGORIES then
        return BS.xrayCategoriesLabel(v ~= "full" and v or nil)
    end
    if key == BS.KEY_XRAY_STATUS then return v == "off" and _("Off") or _("On") end
    if key == BS.KEY_XRAY_DEPTH then return BS.xrayDepthLabel(v) end
    if key == BS.KEY_XRAY_TYPE then return BS.xrayTypeLabel(v) end
    if key == BS.KEY_XRAY_CARRIED then return BS.xrayCarriedLabel(v) end
    if key == BS.KEY_XRAY_SPACING then return BS.xraySpacingLabel(v) end
    if key == BS.KEY_RESPONSE_LANG or key == BS.KEY_TRANSLATION_LANG
        or key == BS.KEY_DICTIONARY_LANG then
        return require("koassistant.core.languages").getDisplay(v)
    end
    if key == BS.KEY_TEXT_LANG then return BS.textLanguageLabel(v) end
    if isPrivacyKey(key) then return v and _("Allow") or _("Never") end
    local KeptSource = require("koassistant.ui.kept_source")
    if KeptSource.nameOfKey(key) then return KeptSource.label(v) end
    return tostring(v)
end

-- ---------------------------------------------------------------- stores
local function storeFor(path)
    return bookStore().settings(path, nil, { no_migrate = true })
end

local function members(group_id)
    local group = groups().byId(group_id)
    return group and group.books or {}
end

local function isOwnMarker(raw, group_id)
    local BookStore = bookStore()
    return BookStore.isMarker(raw) and raw[BookStore.MARKER_FIELD] == group_id
end

-- The keys that speak of the same thing as this one, itself among them
local function sameThing(key)
    local type_keys = bookSettings().TYPE_KEYS
    for _idx, k in ipairs(type_keys) do
        if k == key then return type_keys end
    end
    return { key }
end

-- Whether a book follows the group for a key, with nothing of its own in its place
local function follows(st, key, group_id)
    if not isOwnMarker(st:readRaw(key), group_id) then return false end
    for _idx, k in ipairs(sameThing(key)) do
        local raw = st:readRaw(k)
        if raw ~= nil and not isOwnMarker(raw, group_id) then return false end
    end
    return true
end

-- Whether a book is off the sync between devices by itself, or by another group it follows,
-- while this group is on: then it stays off. Only the reader turns a book on that they had
-- turned off, and by that very book (B1129)
local function staysOff(st, group_id, key)
    if key ~= bookSettings().KEY_SYNC or groups().getSetting(group_id, key) ~= true
        or isOwnMarker(st:readRaw(key), group_id) then return false end
    local value, layer = st:lookup(key)
    return value == false and layer ~= "folder"
end

-- What a question that writes the group's values into some books adds for the sync: what one
-- that is taken out of it loses in the cloud folder, and that one that is off keeps its own
local function syncNote(group_id, paths)
    local BS = bookSettings()
    local value = groups().getSetting(group_id, BS.KEY_SYNC)
    for _idx, path in ipairs(value ~= nil and paths or {}) do
        local st = storeFor(path)
        if st and value and staysOff(st, group_id, BS.KEY_SYNC) then
            return "\n" .. _("Books that have Sync between devices turned off themselves stay off.")
        elseif st and not value and BS.syncChange(st, value) and require("koassistant.storage.cloud_sync").folder() then
            return "\n\n" .. _("They are no longer synced then: what was synced stays on your devices and is deleted in the cloud folder at the next sync.")
        end
    end
    return ""
end

--- Number of values the group sets.
function GroupSettings.setCount(group_id)
    local n = 0
    for _k in pairs(groups().settingsOf(group_id)) do n = n + 1 end
    return n
end

--- Members that do not follow the group for at least one of its set keys. A
--- book whose file is away (its card is out) is not one of them: what it
--- follows cannot be read now. Nor is one that stays off the sync by itself.
--- @return table { { file, keys = { key, ... } }, ... }
function GroupSettings.outOfSync(group_id)
    local out = {}
    local settings = groups().settingsOf(group_id)
    if next(settings) == nil then return out end
    for _idx, path in ipairs(members(group_id)) do
        local st = groups().fileExists(path) and storeFor(path)
        if st then
            local keys = {}
            for key in pairs(settings) do
                if not follows(st, key, group_id) and not staysOff(st, group_id, key) then keys[#keys + 1] = key end
            end
            if #keys > 0 then
                table.sort(keys)
                out[#out + 1] = { file = path, keys = keys }
            end
        end
    end
    return out
end

--- What the pickers' own hooks do after a write for a book, after one for a
--- group or a folder. host = { plugin }
--- @param keys table those that were written
--- @param paths table|nil the books a value was picked for, as the group's
--- @param folder string|nil the folder it was picked for
local function afterApply(host, keys, paths, folder)
    local BS = bookSettings()
    for _idx, key in ipairs(keys) do
        if key == BS.KEY_SYNC and (paths or folder) then require("koassistant.storage.sync_choice").changed(paths, folder) end
    end
    local plugin = host and host.plugin
    if not plugin then return end
    if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    for _idx, key in ipairs(keys) do
        if (key == BS.KEY_SPOILER_FREE or key == BS.KEY_TYPE or key == BS.KEY_RESEARCH)
            and plugin._scheduleXrayLadderPromotion then
            plugin:_scheduleXrayLadderPromotion()
        elseif key == BS.KEY_XRAY_AUTO and plugin._refreshXrayAutoState then
            plugin:_refreshXrayAutoState()
        end
    end
end

GroupSettings.afterApply = afterApply

--- Those of the keys that a folder holds a value for.
function GroupSettings.keysOfFolder(folder)
    local held = {}
    for _idx, key in ipairs(GroupSettings.keys()) do
        if folders().get(folder, key) ~= nil then held[#held + 1] = key end
    end
    return held
end

-- The group's marker for `keys` into each of `paths`, a book's file written
-- once; what a book holds under a key that one of them takes the place of goes.
-- takes(st, path, key): whether this book gets this one (nil = always).
-- @return integer books, integer markers written
local function writeMarkers(group_id, keys, paths, takes)
    local BookStore = bookStore()
    local takes_place_of = bookSettings().TAKES_PLACE_OF
    local books, markers = 0, 0
    BookStore.suppress_marker_hook = true
    for _idx, path in ipairs(paths) do
        local st = storeFor(path)
        if st then
            local values = {}
            for _k, key in ipairs(keys) do
                if not takes or takes(st, path, key) then
                    values[key] = BookStore.marker(group_id)
                    markers = markers + 1
                end
            end
            if next(values) then
                st:saveSettings(values)
                books = books + 1
            end
            for key in pairs(values) do
                for _k, older in ipairs(takes_place_of[key] or {}) do
                    if values[older] == nil then st:delSetting(older) end
                end
            end
        end
    end
    BookStore.suppress_marker_hook = false
    return books, markers
end

-- A key is set at the group in place of older ones: the books that followed the
-- group for one of these follow it for the new one, and the older values go. A
-- book's own value under any of them stays (the Apply question is about it).
local function takeOver(group_id, key, older)
    local BookStore = bookStore()
    BookStore.suppress_marker_hook = true
    for _idx, path in ipairs(members(group_id)) do
        local st = storeFor(path)
        local followed = false
        for _k, k in ipairs(older) do
            if st and isOwnMarker(st:readRaw(k), group_id) then
                followed = true
                st:delSetting(k)
            end
        end
        if followed and st:readRaw(key) == nil then st:saveSetting(key, BookStore.marker(group_id)) end
    end
    BookStore.suppress_marker_hook = false
    for _idx, k in ipairs(older) do groups().setSetting(group_id, k, nil) end
end

--- Write the group's marker for `keys` into `paths` (nil = every member). (A book that
--- stays off the sync by itself keeps its own: staysOff.)
--- @return integer books written
function GroupSettings.apply(group_id, keys, paths, host)
    paths = paths or members(group_id)
    local written = writeMarkers(group_id, keys, paths, function(st, _path, key) return not staysOff(st, group_id, key) end)
    logger.info("KOAssistant GroupSettings: applied", #keys, "setting(s) of", group_id, "to", written, "book(s)")
    afterApply(host, keys, paths)
    return written
end

-- An Automatic X-Ray that is on asks in the book before its first request
-- (main.lua, _fireXrayAutoCheckpoints), but goes on without a word where the
-- book has an X-Ray: the same test as there.
local function hasXray(path)
    local ActionCache = require("koassistant.artifacts.action_cache")
    return require("koassistant.xray.xray_auto").planAutoWork({
        entry = ActionCache.get(path, "xray"), ladder = ActionCache.getXrayLadder(path),
    }).has_any == true
end

--- Books that joined by themselves (koassistant/books/group_sync.lua) take the
--- group's settings. Nobody is there to ask, so nothing the book had is
--- replaced: a value set for it (a Never for its text above all), another
--- group's marker and what its folder gives it all stay. And nothing is spent by
--- it: Automatic X-Ray comes along only where the book has no X-Ray yet, since
--- there it asks first.
--- @return integer markers written
function GroupSettings.joinQuietly(group_id, paths, host)
    local settings = groups().settingsOf(group_id)
    local keys = {}
    for key in pairs(settings) do keys[#keys + 1] = key end
    if #keys == 0 or #(paths or {}) == 0 then return 0 end
    table.sort(keys)
    local auto = bookSettings().KEY_XRAY_AUTO
    local _books, written = writeMarkers(group_id, keys, paths, function(st, path, key)
        for _idx, k in ipairs(sameThing(key)) do
            if st:readRaw(k) ~= nil or st:folderValue(k) ~= nil then return false end
        end
        return key ~= auto or settings[auto] ~= "on" or not hasXray(path)
    end)
    if written > 0 then
        logger.info("KOAssistant GroupSettings:", #paths, "book(s) joined", group_id, "by themselves and took",
            written, "setting(s)")
        afterApply(host, keys, paths)
    end
    return written
end

--- What a group's settings mean for the books that join it by themselves, in
--- words for the reader ("" when there is nothing to say): what may be sent
--- comes along, and an Automatic X-Ray that asks.
function GroupSettings.joinNote(group_id)
    local group = groups().byId(group_id)
    if not group or type(group.follow) ~= "table" or group.follow.settings == false then return "" end
    local settings = groups().settingsOf(group_id)
    local lines = {}
    for key, value in pairs(settings) do
        if value == true and (isPrivacyKey(key) or key == bookSettings().KEY_SYNC) then
            lines[1] = _("New books also take what this group allows to be sent.")
            break
        end
    end
    if settings[bookSettings().KEY_XRAY_AUTO] == "on" then
        lines[#lines + 1] = _("Automatic X-Ray asks in each new book before it builds anything.")
    end
    return table.concat(lines, " ")
end

--- Turn this group's markers into follow-global on `paths` (nil = every
--- member), for `keys` (those whose value the reader took from the group; nil = every
--- per-book key, of a book that left it).
function GroupSettings.clearMarkers(group_id, paths, keys, host)
    local BookStore = bookStore()
    paths = paths or members(group_id)
    local cleared, which, had, followers = 0, {}, {}, {}
    BookStore.suppress_marker_hook = true
    for _idx, path in ipairs(paths) do
        local st, before = storeFor(path), cleared
        if st then
            for _k, key in ipairs(keys or bookSettings().perBookKeys(st)) do
                if isOwnMarker(st:readRaw(key), group_id) then
                    st:delSetting(key)
                    cleared = cleared + 1
                    if not had[key] then had[key], which[#which + 1] = true, key end
                end
            end
            if cleared > before then followers[#followers + 1] = path end
        end
    end
    BookStore.suppress_marker_hook = false
    if cleared > 0 then
        logger.info("KOAssistant GroupSettings: cleared", cleared, "marker(s) of", group_id)
        afterApply(host, which, keys and followers)
    end
    return cleared
end

--- A book left the group: its markers for that group become follow-global.
function GroupSettings.onLeave(group_id, path)
    GroupSettings.clearMarkers(group_id, { path })
end

--- The group is gone: every former member's markers for it become follow-global.
function GroupSettings.onRemoved(group_id, books)
    GroupSettings.clearMarkers(group_id, books)
end

--- The toast text when a book's own pick replaces a follow-group marker;
--- nil when the group no longer exists (a stale marker: nothing to say).
function GroupSettings.replacedNotice(key, group_id, host)
    local group = groups().byId(group_id)
    if not group then return nil end
    return T(_("%1: this book no longer follows the group %2."), GroupSettings.keyLabel(key, host), displayName(group))
end

-- ---------------------------------------------------------------- apply confirm
-- A value was set at the group: offer to write the marker into every member.
-- Deferred a tick so it lands ABOVE the surface the picker reopens.
-- `key` is one key, or several set together (an X-Ray preset: one confirm
-- under `label`, never one per key).
local function offerApply(group_id, key, host, label)
    local paths = members(group_id)
    if #paths == 0 then return end
    local keys = type(key) == "table" and key or { key }
    -- Books with a value of their own, and those whose folder gives another one
    local own, from_folder = 0, 0
    for _idx, path in ipairs(paths) do
        local st = storeFor(path)
        local has_own, has_folder = false, false
        for _k, k in ipairs(keys) do
            local holds = false
            for _s, same in ipairs(sameThing(k)) do
                local raw = st and st:readRaw(same)
                holds = holds or raw ~= nil
                has_own = has_own or raw ~= nil and not isOwnMarker(raw, group_id)
            end
            if not holds then
                local v
                if k == bookSettings().KEY_TYPE then
                    v = st and bookSettings().folderType(st)
                else
                    v = st and st:folderValue(k)
                end
                has_folder = has_folder or (v ~= nil and v ~= groups().getSetting(group_id, k))
            end
        end
        if has_own then own = own + 1 elseif has_folder then from_folder = from_folder + 1 end
    end
    local group = groups().byId(group_id)
    local name = group and displayName(group) or ""
    -- One key: the setting with its value ("Book text: Never", B316)
    if not label and #keys == 1 then
        label = T(_("%1: %2"), GroupSettings.keyLabel(keys[1], host),
            GroupSettings.valueLabel(keys[1], groups().getSetting(group_id, keys[1]), hostFeatures(host),
                GroupSettings.facade(group_id, host)))
    end
    local text = T(_("Apply %1 to all %2 books in %3?"), label or GroupSettings.keyLabel(keys[1], host), #paths, name)
    if own > 0 then
        text = text .. "\n" .. T(_("%1 of them have their own value, which this replaces."), own)
    end
    if from_folder > 0 then
        text = text .. "\n" .. T(_("%1 of them have another value from their folder. The group's then counts for them."), from_folder)
    end
    -- A group that follows a folder: what it means for the books to come
    local follow = group and group.follow
    if type(follow) == "table" and follow.settings ~= false then
        if keys[1] == bookSettings().KEY_XRAY_AUTO and groups().getSetting(group_id, keys[1]) == "on" then
            text = text .. "\n" .. _("Books that join by themselves later take it too, and ask before anything is built.")
        else
            text = text .. "\n" .. _("Books that join by themselves later take it too.")
        end
    end
    UIManager:nextTick(function()
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = text,
            ok_text = _("Apply"),
            cancel_text = _("Not now"),
            ok_callback = function()
                local n = GroupSettings.apply(group_id, keys, nil, host)
                UIManager:show(require("koassistant.ui.notice"):new{
                    text = T(_("Applied to %1 book(s)."), n),
                })
                if host and host.refresh then host.refresh() end
            end,
        })
    end)
end

--- What a group says of the sync between devices, for all its books (B1129). The question
--- comes before anything is saved, since the books that follow the group have its answer at
--- once. A book that is off by itself stays off when its group is turned on; a group that is
--- turned off takes every book along.
--- @param value boolean
--- @param host table { plugin, refresh = runs after the reader's yes }
--- @return boolean whether it is done, with nothing to ask
function GroupSettings.setSync(group_id, value, host)
    local group = groups().byId(group_id)
    if not group then return true end
    local key, other = bookSettings().KEY_SYNC, not value
    local CloudSync = require("koassistant.storage.cloud_sync")
    local all = require("koassistant.storage.sync_choice").picked("mode") ~= "chosen"
    local synced, own, by_folder = 0, 0, 0
    for _idx, path in ipairs(members(group_id)) do
        local st = storeFor(path)
        if st then
            local said, layer = st:lookup(key)
            if said == true or said == nil and all then synced = synced + 1 end
            if said == other and layer == "folder" then
                by_folder = by_folder + 1
            elseif said == other and not isOwnMarker(st:readRaw(key), group_id) then
                own = own + 1
            end
        end
    end
    local lines = {}
    if own > 0 then
        lines[1] = value and T(_("Books that are off by their own setting, and stay off: %1."), own)
            or T(_("Books with their own setting (On), which this replaces: %1."), own)
    end
    if value and by_folder > 0 then
        lines[#lines + 1] = T(_("Books in a folder that is off: %1. The group's setting comes first, so they are synced."), by_folder)
    end
    if type(group.follow) == "table" and group.follow.settings ~= false then
        lines[#lines + 1] = _("Books that join by themselves later take it too.")
    end
    local function go()
        groups().setSetting(group_id, key, value)
        local n = GroupSettings.apply(group_id, { key }, nil, host)
        if n > 0 then UIManager:show(require("koassistant.ui.notice"):new{ text = T(_("Applied to %1 book(s)."), n) }) end
    end
    if not CloudSync.folder() or value and #lines == 0 or not value and synced == 0 then
        go()
        return true
    end
    -- (a tick later: above the screen that the picker opens again)
    UIManager:nextTick(function()
        local more = table.concat(lines, "\n")
        local function yes()
            go()
            if host and host.refresh then host.refresh() end
        end
        if not value then
            return CloudSync.askOff(T(_("Stop syncing the books in the group %1?"), displayName(group)), yes, { more = more })
        end
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = T(_("Sync the books in the group %1?"), displayName(group)) .. "\n\n"
                .. T(_("These are uploaded to your cloud folder at the next sync: %1."), CloudSync.namesOf(true))
                .. " " .. _("This applies to all your devices.") .. "\n\n" .. more,
            ok_text = _("Sync"), ok_callback = yes,
        })
    end)
    return false
end

-- For the question before all settings of a group or a folder are cleared: what follows for the
-- sync between devices, "" where nothing does
local function clearSyncNote(place)
    local BS, CloudSync = bookSettings(), require("koassistant.storage.cloud_sync")
    if not CloudSync.folder() or not place:has(BS.KEY_SYNC) then return "" end
    local was, will = BS.syncChange(place, nil)
    if was == will then return "" end
    if was then return CloudSync.offNote() end
    return "\n\n" .. T(_("Sync between devices is off for its books now. Without this setting, these are uploaded to your cloud folder at the next sync: %1."), CloudSync.namesOf(true))
        .. " " .. _("This applies to all your devices.")
end

--- The doc_settings-shaped object the shared pickers edit for a GROUP.
--- host = { plugin, ui, refresh } (refresh = re-read the host screen after an apply).
function GroupSettings.facade(group_id, host)
    local f = { _koa_group_facade = true, group_id = group_id }
    -- (a group has no layers: BookStore's Store:lookup)
    function f:lookup(key)
        local v = groups().getSetting(group_id, key)
        if v == nil then return nil end
        return v, "own"
    end
    function f:readSetting(key, default)
        local v = groups().getSetting(group_id, key)
        if v == nil then return default end
        return v
    end
    f.readRaw = f.readSetting
    function f:has(key) return groups().getSetting(group_id, key) ~= nil end
    function f:saveSetting(key, value)
        if value == nil then return self:delSetting(key) end
        if key == bookSettings().KEY_SYNC then
            GroupSettings.setSync(group_id, value, host)
            return self
        end
        groups().setSetting(group_id, key, value)
        logger.dbg("KOAssistant GroupSettings: set", group_id, key)
        offerApply(group_id, key, host)
        return self
    end
    --- Several values set together (an X-Ray preset): one apply confirm.
    --- @param values table { key = value }
    --- @param label string what the confirm calls them
    --- @param replaced table|nil the older keys the one value takes the place of
    function f:saveSettings(values, label, replaced)
        local keys = {}
        for key, value in pairs(values) do
            groups().setSetting(group_id, key, value)
            keys[#keys + 1] = key
        end
        table.sort(keys)
        if replaced then takeOver(group_id, keys[1], replaced) end
        logger.dbg("KOAssistant GroupSettings: set", group_id, #keys, "keys together")
        offerApply(group_id, keys, host, label)
        return self
    end
    function f:delSetting(key)
        groups().setSetting(group_id, key, nil)
        -- Followers of a cleared value are follow-global now: say so on the
        -- book side too, instead of leaving a marker that reads as nothing
        GroupSettings.clearMarkers(group_id, nil, { key }, host)
        return self
    end
    function f:flush() return self end
    function f:isTrue(key) return self:readSetting(key) == true end
    function f:isFalse(key) return self:readSetting(key) == false end
    function f:nilOrTrue(key) local v = self:readSetting(key); return v == nil or v == true end
    function f:nilOrFalse(key) local v = self:readSetting(key); return v == nil or v == false end
    return f
end

function GroupSettings.isFacade(obj)
    return type(obj) == "table" and obj._koa_group_facade == true
end

-- ---------------------------------------------------------------- join ask
--- Books were added to a group that sets values: ask once for the batch.
--- done() runs either way.
function GroupSettings.offerJoin(group_id, paths, host, done)
    local settings = groups().settingsOf(group_id)
    if #paths == 0 or next(settings) == nil then
        if done then done() end
        return
    end
    local keys, labels = {}, {}
    for key in pairs(settings) do keys[#keys + 1] = key end
    table.sort(keys)
    local facade = GroupSettings.facade(group_id, host)
    for _idx, key in ipairs(keys) do
        labels[#labels + 1] = T(_("%1 (%2)"), GroupSettings.keyLabel(key, host),
            GroupSettings.valueLabel(key, settings[key], hostFeatures(host), facade))
    end
    local group = groups().byId(group_id)
    local name = group and displayName(group) or ""
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = T(_("The group %1 sets: %2.\nApply these to the %3 added book(s)? Their own values for these settings would be replaced."),
            name, table.concat(labels, ", "), #paths) .. syncNote(group_id, paths),
        ok_text = _("Apply"),
        cancel_text = _("Keep their own"),
        ok_callback = function()
            GroupSettings.apply(group_id, keys, paths, host)
            if done then done() end
        end,
        cancel_callback = function() if done then done() end end,
    })
end

-- ---------------------------------------------------------------- the screen
-- The Group Settings screen on screen now. There is ONE at a time (B852): a
-- value's Apply question refreshes through the screen the picker was opened
-- FROM, whose own dialog is long closed, while the picker's close has already
-- shown the screen again. Without this the refresh put a third screen on top
-- of that second one: Close took two taps, and the copy underneath was stale.
local shown_dialog

--- opts: { group_id, or folder (its path as the file system spells it), plugin,
--- ui, on_close }
function GroupSettings.show(opts)
    opts = opts or {}
    local group_id, folder = opts.group_id, opts.folder
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    if not group and not folder then
        if opts.on_close then opts.on_close() end
        return
    end
    local scope = folder and "folder" or "group"
    local BS = bookSettings()
    local ButtonDialog = require("ui/widget/buttondialog")
    local plugin, ui = opts.plugin, opts.ui
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    local dialog
    local function closeDialog()
        if dialog then
            UIManager:close(dialog)
            if shown_dialog == dialog then shown_dialog = nil end
            dialog = nil
        end
    end
    local function reopen()
        closeDialog()
        GroupSettings.show(opts)
    end
    local host = { plugin = plugin, ui = ui, refresh = reopen }
    local facade
    if folder then
        facade = folders().facade(folder, { on_write = function(keys) afterApply(host, keys, nil, folder) end })
    else
        facade = GroupSettings.facade(group_id, host)
    end
    local function picker(show_fn, extra)
        return function()
            closeDialog()
            local popts = {
                plugin = plugin, ui = ui, doc_settings = facade, scope = scope,
                target_override = "book", target = "book", on_close = reopen,
            }
            for k, v in pairs(extra or {}) do popts[k] = v end
            show_fn(popts)
        end
    end
    -- A value in words; in a folder also "Follow folder X (value)" for what a
    -- folder above it gives, and "Follow global" where it passes that one by
    local function followed(key, label)
        return BS.followGroupLabel(facade, key, label) or label
    end
    local function value(key)
        if key == BS.KEY_BACKGROUND then return BS.backgroundRowLabel(facade) end
        if key == BS.KEY_XRAY_INSTRUCTIONS then return BS.xrayInstructionsRowLabel(facade) end
        if bookStore().isGlobalMarker(facade:readRaw(key)) then return _("Follow global") end
        return followed(key, GroupSettings.valueLabel(key, facade:readSetting(key), features, facade))
    end

    local rows = {}
    local function row(text, fn) rows[#rows + 1] = {{ text = text, align = "left", callback = fn }} end
    -- The X-Ray values sit on their own sub-screen (B394 slice 5: with the
    -- preset, the spacing and the carried-entries rows the one flat list ran
    -- past a screen), opened by the "X-Ray ▸" row like Language below. A step
    -- towards the Book Settings shape (Q-H in the group hub plan).
    local XRAY_KEYS = { BS.KEY_XRAY_AUTO, BS.KEY_XRAY_CATEGORIES, BS.KEY_XRAY_STATUS, BS.KEY_XRAY_DEPTH,
        BS.KEY_XRAY_TYPE, BS.KEY_XRAY_INSTRUCTIONS, BS.KEY_XRAY_SPACING, BS.KEY_XRAY_CARRIED }
    local on_xray = opts.section == "xray"
    -- B395 slice 4: the five privacy values, on their own sub-screen too
    local on_privacy = opts.section == "privacy"
    local on_main = not on_xray and not on_privacy
    local function showSection(section)
        closeDialog()
        local o = {}
        for k, v in pairs(opts) do o[k] = v end
        o.section = section
        GroupSettings.show(o)
    end
    -- What the texts are is read over three keys, two of them older (B973)
    local function typeText(is_set, label)
        if is_set then return label(facade, {}) end
        for _idx, key in ipairs(BS.TYPE_KEYS) do
            if bookStore().isGlobalMarker(facade:readRaw(key)) then return _("Follow global") end
        end
        return _("not set")
    end
    if on_main then
    row(T(_("Type: %1"), typeText(BS.pickedType(facade).value ~= nil, BS.typeLabel)), picker(BS.showTypePicker))
    row(T(_("Domain: %1"), value(BS.KEY_DOMAIN)), picker(BS.showDomainPicker))
    row(T(_("Background: %1"), value(BS.KEY_BACKGROUND)), picker(BS.showBackgroundEditor))
    row(BS.spoilerRow(value(BS.KEY_SPOILER_FREE), facade, {}), picker(BS.showSpoilerFree))
    -- #132: one look for the pictures of a series' volumes; side by side as in
    -- Book Settings (a small screen has no room for one row more)
    rows[#rows + 1] = {
        { text = T(_("Image style: %1"), value(BS.KEY_IMAGE_STYLE)), align = "left",
            callback = picker(BS.showImageStylePicker) },
        { text = T(_("Image layout: %1"), value(BS.KEY_IMAGE_LAYOUT)), align = "left",
            callback = picker(BS.showImageLayoutPicker) },
    }
    -- The part of the text that goes along by itself (B1072), and what a tap on
    -- Explain in Context and its like takes of it (B202)
    row(T(_("Send with every request: %1"), value(BS.KEY_TEXT_ALONG)), picker(BS.showTextAlong))
    local KeptSource = require("koassistant.ui.kept_source")
    if plugin and plugin.action_service then
        row(KeptSource.listRowLabel(facade, plugin.action_service), picker(KeptSource.showList))
    end
    -- For a shelf of scans (B1039)
    row(T(_("Read pages as images: %1"), value(BS.KEY_PAGE_HOLD)), picker(BS.showPageHoldPicker))
    local xray_set = 0
    for _idx, key in ipairs(XRAY_KEYS) do
        if facade:has(key) then xray_set = xray_set + 1 end
    end
    row(xray_set > 0 and T(_("X-Ray (%1 set) ▸"), xray_set) or _("X-Ray ▸"),
        function() showSection("xray") end)
    local privacy_set = 0
    for _idx, kind in ipairs(PRIVACY_KINDS) do
        if facade:has(BS.PRIVACY_KEY_OF_KIND[kind]) then privacy_set = privacy_set + 1 end
    end
    if facade:has(BS.KEY_SYNC) then privacy_set = privacy_set + 1 end
    row(privacy_set > 0 and T(_("Privacy & Data (%1 set) ▸"), privacy_set) or _("Privacy & Data ▸"),
        function() showSection("privacy") end)
    elseif on_privacy then
    -- The shared picker on the facade: "For this group" (folder) holds Allow or
    -- Never (Not set = the books follow the value for all books)
    for _idx, kind in ipairs(PRIVACY_KINDS) do
        local key = BS.PRIVACY_KEY_OF_KIND[kind]
        row(T(_("%1: %2"), GroupSettings.keyLabel(key), value(key)),
            picker(BS.showPrivacyPicker, { kind = kind }))
    end
    if BS.showsSync(facade) then
        row(T(_("%1: %2"), GroupSettings.keyLabel(BS.KEY_SYNC), value(BS.KEY_SYNC)), picker(BS.showSyncPicker))
    end
    else
    -- (under the names of X-Ray Settings)
    local function xrayRow(id, text, fn)
        row(T(_("%1: %2"), require("koassistant.books.xray_settings").name(id, true), text), fn)
    end
    xrayRow("xray_auto_update", value(BS.KEY_XRAY_AUTO),
        picker(BS.showXrayAutoPicker, { on_change = reopen, on_cancel = reopen }))
    -- B383: one tap for the three dials below
    local preset, preset_set = BS.resolveXrayPreset(facade, features)
    xrayRow("xray_default_preset_picker",
        preset_set and followed(BS.XRAY_PRESET_KEYS, BS.xrayPresetLabel(preset)) or _("not set"),
        picker(BS.showXrayPresetPicker))
    -- One row for both keys of "What to track": the categories and the
    -- status block (B271), edited in the same picker
    local group_track = value(BS.KEY_XRAY_CATEGORIES)
    if facade:readSetting(BS.KEY_XRAY_STATUS) == "off" then
        group_track = T(_("%1, no Current State"), group_track)
    end
    xrayRow("xray_default_categories_picker", group_track, picker(BS.showXrayCategoriesPicker))
    xrayRow("xray_default_depth_picker", value(BS.KEY_XRAY_DEPTH), picker(BS.showXrayDepthPicker))
    -- The Type decides it: a second door to it
    local _shape, shape_layer = BS.resolveXrayType(facade, {})
    xrayRow("default_type", typeText(shape_layer ~= nil, BS.xrayTypeRowLabel), picker(BS.showTypePicker))
    xrayRow("xray_instructions", value(BS.KEY_XRAY_INSTRUCTIONS), picker(BS.showXrayInstructions))
    -- B394 slice 5: a series is read with one rhythm. The checkpoint spacing
    -- of the group's books (each book still falls back to its own
    -- recommended spacing while this is not set)
    if plugin and plugin._showXraySpacingPicker then
        xrayRow("xray_spacing", value(BS.KEY_XRAY_SPACING), function()
            closeDialog()
            plugin:_showXraySpacingPicker{
                ds = facade,
                title = BS.byPlace(scope, nil, _("Checkpoint spacing for this group's books:"),
                    _("Checkpoint spacing for the books in this folder:")),
                reset_label = _("Not set (each book uses its recommended spacing)"),
                on_pick = function(val)
                    facade:saveSetting(BS.KEY_XRAY_SPACING, val)
                    reopen()
                end,
                on_back = reopen,
            }
        end)
    end
    -- #116 (B393): a series that is one continuous story lists the carried
    -- entries inside the categories for every member
    xrayRow("xray_carried_entries_picker", value(BS.KEY_XRAY_CARRIED), picker(BS.showXrayCarriedPicker))
    end
    if on_main then
    local langs = 0
    for _idx, key in ipairs({ BS.KEY_RESPONSE_LANG, BS.KEY_TRANSLATION_LANG, BS.KEY_DICTIONARY_LANG, BS.KEY_TEXT_LANG }) do
        if facade:has(key) then langs = langs + 1 end
    end
    row(langs > 0 and T(_("Language (%1 set) ▸"), langs) or _("Language ▸"), picker(BS.showLanguageConfig))
    end

    local n_set = folder and folders().count(folder) or GroupSettings.setCount(group_id)
    local out = on_main and group and GroupSettings.outOfSync(group_id) or {}
    if #out > 0 then
        local names = {}
        for i, e in ipairs(out) do
            if i <= 3 then names[#names + 1] = BookGroups.shortName(BookGroups.displayTitle(e.file, ui), 30) end
        end
        local who = table.concat(names, ", ")
        if #out > 3 then who = T(_("%1 +%2"), who, #out - 3) end
        row(T(_("Re-apply to all (%1 not following: %2)"), #out, who), function()
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = T(_("Write every group setting into all %1 books? Their own values for these settings are replaced."), #group.books)
                    .. syncNote(group_id, group.books),
                ok_text = _("Apply"),
                ok_callback = function()
                    local keys = {}
                    for key in pairs(BookGroups.settingsOf(group_id)) do keys[#keys + 1] = key end
                    table.sort(keys)
                    local n = GroupSettings.apply(group_id, keys, nil, host)
                    UIManager:show(require("koassistant.ui.notice"):new{
                        text = T(_("Applied to %1 book(s)."), n),
                    })
                    reopen()
                end,
            })
        end)
    end
    if n_set > 0 and on_main and folder then
        row(_("Clear all folder settings…"), function()
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = _("Clear every setting of this folder? Its books go back to following the global settings.")
                    .. clearSyncNote(facade),
                ok_text = _("Clear"),
                ok_callback = function()
                    local held = GroupSettings.keysOfFolder(folder)
                    folders().clear(folder)
                    afterApply(host, held, nil, folder)
                    reopen()
                end,
            })
        end)
    elseif n_set > 0 and on_main then
        row(_("Clear all group settings…"), function()
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = _("Clear every setting this group sets? Books that follow the group go back to following the global settings.")
                    .. clearSyncNote(facade),
                ok_text = _("Clear"),
                ok_callback = function()
                    local keys = {}
                    for key in pairs(BookGroups.settingsOf(group_id)) do keys[#keys + 1] = key end
                    for _idx, key in ipairs(keys) do BookGroups.setSetting(group_id, key, nil) end
                    GroupSettings.clearMarkers(group_id, nil, keys, host)
                    reopen()
                end,
            })
        end)
    end
    if not on_main then
        rows[#rows + 1] = {{ text = _("Back"), id = "close", callback = function() showSection(nil) end }}
    else
        rows[#rows + 1] = {{ text = _("Close"), id = "close", callback = function()
            closeDialog()
            if opts.on_close then opts.on_close() end
        end }}
    end

    local title
    if folder then
        local name = folders().nameOf(folder)
        title = on_xray and T(_("%1: X-Ray settings of the folder"), name)
            or on_privacy and T(_("%1: privacy values of the folder"), name)
            or T(_("%1: folder settings"), name)
        title = title .. "\n" .. _("For every book in this folder and its subfolders, the ones you add later too. A book's own setting and its group's count first.")
        if on_privacy then
            title = title .. " " .. _("Kept on this device: the same folder on another one does not have them.")
            if BS.showsSync(facade) then title = title .. " " .. _("Only Sync between devices applies to all your devices.") end
        end
    else
        title = on_xray and T(_("%1: X-Ray settings of the group"), displayName(group))
            or on_privacy and T(_("%1: privacy values of the group"), displayName(group))
            or T(_("%1: group settings"), displayName(group))
        title = title .. "\n" .. (#group.books == 0
            and _("No books in the group yet. Values set here apply to books as they join.")
            or T(_("Applies to the %1 books in the group. A book that picks its own value stops following the group for that setting."), #group.books))
    end
    dialog = ButtonDialog:new{
        title = title,
        buttons = rows,
        -- A tap outside is Back on the sub-screen, Close on the main one (B360)
        tap_close_callback = function()
            if shown_dialog == dialog then shown_dialog = nil end
            dialog = nil
            if not on_main then showSection(nil) elseif opts.on_close then opts.on_close() end
        end,
    }
    -- the screen shown by somebody else's refresh goes first (B852)
    if shown_dialog then UIManager:close(shown_dialog) end
    shown_dialog = dialog
    UIManager:show(dialog)
end

--- Hub row text: "Group Settings" with the set count and the sync state.
function GroupSettings.rowLabel(group_id)
    local n = GroupSettings.setCount(group_id)
    if n == 0 then return _("Group Settings") end
    local out = #GroupSettings.outOfSync(group_id)
    if out > 0 then return T(_("Group Settings (%1 set, %2 books not following)"), n, out) end
    return T(_("Group Settings (%1 set)"), n)
end

return GroupSettings
