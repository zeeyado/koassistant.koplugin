--[[--
How the settings a backup holds become this device's (a restore: restore.lua).
Pure: tables in, new tables out, no file and no screen.

A restore has two modes. After REPLACE, what the reader picked is what the
backup says, and what the backup does not have is gone. After MERGE both sides'
things are there, and where both have the same one the backup's counts. What
fits one device alone (its folders, its text sizes) and what is asked only once
have rules of their own, the same in both modes. Which key is what, and how
Merge joins it, says the registry (Registry.kindOf, Registry.JOIN).

Before that, `names`: until v0.27 each device counted the ids of the reader's
own domains, behaviors, actions and groups itself, so "custom_2" of another
device can be something else than "custom_2" here. A backup's things get the
ids they have here first, wherever they are named, and only then are the two
sides joined.

@module koassistant.storage.settings_join
]]

local Constants = require("koassistant.core.constants")
local Registry = require("koassistant.storage.storage_registry")

local SettingsJoin = {}

local function copyOf(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

local function listOf(v) return type(v) == "table" and v or {} end

-- ── Which of the backup's things is which here ───────────────────────────────

-- An id a device counted up: "custom_3", "ui_5", "g2". One of Constants.newId's
-- has the time and a number, and stands for one thing everywhere
local function isCounted(id)
    return type(id) == "string" and id:match("^%a+_?%d+$") ~= nil
end

local function sameText(a, b)
    return type(a) == "string" and a ~= "" and a == b
end

-- By kind: how a new id begins, and what tells that two things are one, which is
-- their name, or their words under another name
local THINGS = {
    domains = { prefix = "custom_", same = function(a, b)
        return sameText(a.name, b.name) or sameText(a.context, b.context)
    end },
    behaviors = { prefix = "custom_", same = function(a, b)
        return sameText(a.name, b.name) or sameText(a.text, b.text)
    end },
    actions = { prefix = "ui_", same = function(a, b)
        return a.context == b.context and (sameText(a.text, b.text) or sameText(a.prompt, b.prompt))
    end },
    groups = { prefix = "g", same = function(a, b)
        if sameText(a.name, b.name) then return true end
        -- (renamed since: one holds every book of the other)
        local held, both = {}, 0
        for _idx, path in ipairs(listOf(a.books)) do held[path] = true end
        for _idx, path in ipairs(listOf(b.books)) do
            if held[path] then both = both + 1 end
        end
        return both > 1 and both == math.min(#a.books, #b.books)
    end },
}

local function withIds(list)
    local out = {}
    for _idx, item in ipairs(listOf(list)) do
        if type(item) == "table" and item.id ~= nil then out[#out + 1] = item end
    end
    return out
end

--- The ids of another device's things that are other ones here.
--- @param kind string "domains" | "behaviors" | "actions" | "groups"
--- @param mine table|nil this device's list
--- @param theirs table|nil the backup's
--- @return table { [its id there] = the id it has, or gets, here }
function SettingsJoin.names(kind, mine, theirs)
    local spec, map = THINGS[kind], {}
    local here, taken, settled, open = {}, {}, {}, {}
    mine, theirs = withIds(mine), withIds(theirs)
    for _idx, item in ipairs(mine) do
        here[item.id], taken[item.id] = item, true
    end
    for _idx, item in ipairs(theirs) do
        taken[item.id] = true
        if isCounted(item.id) then
            if here[item.id] and spec.same(here[item.id], item) then
                settled[item.id] = true
            else
                open[#open + 1] = item
            end
        end
    end
    for _idx, item in ipairs(open) do
        local id
        for _idx2, other in ipairs(mine) do
            if not settled[other.id] and spec.same(other, item) then
                id = other.id
                settled[id] = true
                break
            end
        end
        if not id and here[item.id] then
            id = Constants.newId(spec.prefix, taken)
            taken[id] = true
        end
        if id and id ~= item.id then map[item.id] = id end
    end
    return map
end

--- The names of what a backup leaves out, for `names` on the device it comes to: a book's
--- domain "custom_2" is another one there. Only of things whose id a device counted up.
--- @param settings table this device's
--- @param groups table|nil its groups
--- @param kinds table the kinds the backup has: they are in it themselves
--- @return table { domains, behaviors, actions, groups }, each a list as `names` takes it
function SettingsJoin.namesIn(settings, groups, kinds)
    local features, out = listOf(settings.features), {}
    for name, from in pairs({
        domains = { kinds.content, features.custom_domains }, behaviors = { kinds.content, features.custom_behaviors },
        actions = { kinds.actions, settings.custom_actions }, groups = { kinds.books, groups },
    }) do
        local list = {}
        for _idx, item in ipairs(from[1] and {} or withIds(from[2])) do
            if isCounted(item.id) then
                list[#list + 1] = { id = item.id, name = item.name, text = name == "actions" and item.text or nil,
                    context = name == "actions" and item.context or nil }
            end
        end
        out[name] = list
    end
    return out
end

-- The fields that name a domain, a behavior or a group. An action's id also stands
-- in lists and as the end of longer ids ("highlight:ui_3", "action:ui_3", a
-- book's key for its source), so it is looked for in every short text
local NAMED_BY = {
    domain = "domains", selected_domain = "domains", koassistant_book_domain = "domains",
    behavior_variant = "behaviors", selected_behavior = "behaviors",
    follow_group = "groups",
}

--- A value with every such id as it is here (a copy, or the value itself where
--- there is nothing to change).
--- @param maps table { domains, behaviors, actions, groups } of `names`
function SettingsJoin.rename(value, maps)
    local any = false
    for _kind, map in pairs(maps) do any = any or next(map) ~= nil end
    if not any then return value end
    local function text(s, key)
        local map = maps[NAMED_BY[key]]
        if map then return map[s] or s end
        local id = #s < 256 and not s:find("/", 1, true) and s:match("ui_%d+$")
        local new = id and maps.actions and maps.actions[id]
        if not new then return s end
        local before = s:sub(1, -#id - 1)
        return (before == "" or before:find("[:_]$")) and before .. new or s
    end
    local function walk(v, key)
        if type(v) == "string" then return text(v, key) end
        if type(v) ~= "table" then return v end
        local out = {}
        for k, x in pairs(v) do
            out[type(k) == "string" and text(k) or k] = walk(x, k)
        end
        -- (a chat keeps the group it was started from: { id, name })
        if key == "group_launch" and maps.groups then out.id = maps.groups[out.id] or out.id end
        return out
    end
    return walk(value)
end

--- A list of things with their own ids changed.
function SettingsJoin.renameList(list, map)
    if type(list) ~= "table" or next(map or {}) == nil then return list end
    local out = {}
    for i, item in ipairs(list) do
        out[i] = item
        if type(item) == "table" and map[item.id] then
            out[i] = copyOf(item)
            out[i].id = map[item.id]
        end
    end
    return out
end

-- ── One setting both sides hold ──────────────────────────────────────────────

-- What tells one entry of a list from another: its id, a server's address, a model by its
-- provider
local function keyOf(entry)
    if type(entry) ~= "table" then return entry end
    if entry.id ~= nil then return entry.id end
    if entry.url ~= nil then return entry.url end
    return tostring(entry.provider) .. "\0" .. tostring(entry.model)
end

local function keysOf(list)
    local keys = {}
    for _idx, entry in ipairs(listOf(list)) do keys[keyOf(entry)] = true end
    return keys
end

local Join = {}

-- The device's order, the backup's version where both have it, then the backup's others
function Join.things(mine, theirs)
    local new, placed, out = {}, {}, {}
    for _idx, item in ipairs(theirs) do new[keyOf(item)] = item end
    for i, item in ipairs(mine) do
        local key = keyOf(item)
        out[i], placed[key] = new[key] or item, true
    end
    for _idx, item in ipairs(theirs) do
        if not placed[keyOf(item)] then out[#out + 1] = item end
    end
    return out
end

function Join.each(mine, theirs)
    local out = copyOf(mine)
    for k, v in pairs(theirs) do out[k] = v end
    return out
end

-- The backup's order, then what only this device has (`off`: the reader took it out there)
function Join.list(mine, theirs, off)
    local out, gone = {}, keysOf(off)
    local have = keysOf(theirs)
    for i, entry in ipairs(theirs) do out[i] = entry end
    for _idx, entry in ipairs(mine) do
        local key = keyOf(entry)
        if not have[key] and not gone[key] then
            out[#out + 1], have[key] = entry, true
        end
    end
    return out
end

function Join.lists(mine, theirs)
    local out = copyOf(mine)
    for k, list in pairs(theirs) do
        out[k] = type(out[k]) == "table" and type(list) == "table" and Join.list(out[k], list) or list
    end
    return out
end

-- A provider's keys are one as a string, or a list of strings and { key, alias }
function Join.keys(mine, theirs)
    local out = copyOf(mine)
    for provider, value in pairs(theirs) do
        local list, have = {}, {}
        for _idx, from in ipairs({ value, mine[provider] }) do
            for _idx2, entry in ipairs(type(from) == "table" and from or { from }) do
                local key = type(entry) == "table" and entry.key or entry
                if not have[key] then list[#list + 1], have[key] = entry, true end
            end
        end
        out[provider] = #list == 1 and type(list[1]) == "string" and list[1] or list
    end
    return out
end

-- A panel both have: the backup's tiles, then this device's others. `seen` = the
-- shipped tiles a panel's list knew: one that is not among its tiles was taken off
function Join.panels(mine, theirs)
    local here = {}
    for _idx, record in ipairs(mine) do here[keyOf(record)] = record end
    local out = Join.things(mine, theirs)
    for i, record in ipairs(out) do
        local other = here[keyOf(record)]
        if other and other ~= record and type(other.tiles) == "table" then
            local joined = copyOf(record)
            if type(record.tiles) ~= "table" then
                joined.tiles, joined.seen = other.tiles, other.seen
            else
                joined.tiles = Join.list(other.tiles, record.tiles, record.seen)
                if record.seen or other.seen then
                    joined.seen = Join.list(listOf(other.seen), listOf(record.seen))
                end
            end
            out[i] = joined
        end
    end
    return out
end

-- Several things in one setting, as { active = an address, list = { { url, name } },
-- models = { [url] = model } }: the lists and tables in it are joined
function Join.parts(mine, theirs)
    local out = Join.each(mine, theirs)
    for key, value in pairs(theirs) do
        local here = mine[key]
        if type(value) == "table" and type(here) == "table" then
            local how = (value[1] or here[1]) ~= nil and Join.things or Join.each
            out[key] = how(here, value)
        end
    end
    return out
end

SettingsJoin.things, SettingsJoin.keys = Join.things, Join.keys

-- @param mine, theirs table the two sides' whole tables
local function joined(key, top, mine, theirs)
    local a, b = mine[key], theirs[key]
    if b == nil then return a end
    -- (the lists beside `features` are menus: each a list)
    local how = Registry.JOIN[key] or (top and "list")
    if type(a) ~= "table" or type(b) ~= "table" or not how then return b end
    return Join[how](a, b, theirs["_dismissed_" .. key])
end

-- What stands in a menu again was not taken out of it
local function tidyDismissed(t)
    for key, list in pairs(t) do
        local menu = type(key) == "string" and key:match("^_dismissed_(.+)$")
        if menu and type(list) == "table" and type(t[menu]) == "table" then
            local shown, left = keysOf(t[menu]), {}
            for _idx, entry in ipairs(list) do
                if not shown[keyOf(entry)] then left[#left + 1] = entry end
            end
            t[key] = left
        end
    end
end

-- ── The settings ─────────────────────────────────────────────────────────────

-- Two settings that are one: where something is kept, and the folder when that is
-- one of the reader's own ("custom")
local PLACES = {
    { choice = "notebook_save_location", path = "notebook_custom_path" },
    { choice = "export_save_directory", path = "export_custom_path" },
}

-- What fits one device alone. The device a backup is of gets it back as any other
-- setting; another one takes it only where it has nothing of its own, and a folder
-- only when it is there. Where notebooks are kept never changes under notebooks
-- that are there: they would no longer be found
local function takeDevice(out, mine, theirs, opts)
    local paired = {}
    for _idx, place in ipairs(PLACES) do
        paired[place.choice], paired[place.path] = true, true
        local choice, path = theirs[place.choice], theirs[place.path]
        local take
        if place.choice == "notebook_save_location" and opts.has_notebooks then
            take = false
        elseif opts.same_device then
            take = choice ~= nil or not opts.merge
        else
            take = mine[place.choice] == nil and choice ~= nil and (choice ~= "custom" or opts.exists(path))
            if choice ~= "custom" then path = nil end
        end
        if take then out[place.choice], out[place.path] = choice, path end
    end
    for key, value in pairs(theirs) do
        if Registry.kindOf(key) == "device" and not paired[key] then
            if opts.same_device then
                out[key] = value
            elseif mine[key] == nil then
                if type(value) == "table" then
                    local there = {}
                    for _idx, folder in ipairs(value) do
                        if opts.exists(folder) then there[#there + 1] = folder end
                    end
                    value = #there > 0 and there or nil
                end
                out[key] = value
            end
        end
    end
    if opts.same_device and not opts.merge then
        for key in pairs(mine) do
            if Registry.kindOf(key) == "device" and not paired[key] and theirs[key] == nil then out[key] = nil end
        end
    end
end

-- The setting that says which site a provider's key is for goes with the key.
-- With the settings alone it is taken where there is no key here it could spoil
local function region(key, mine, theirs, opts)
    local provider = Registry.KEY_REGIONS[key]
    local taken
    if opts.kinds.api_keys then
        taken = not opts.merge or theirs[key] ~= nil or listOf(theirs.api_keys)[provider] ~= nil
    else
        taken = opts.kinds.settings and not opts.has_key(provider) and (theirs[key] ~= nil or not opts.merge)
    end
    if taken then return theirs[key] end
    return mine[key]
end

--- The settings from now on.
--- @param mine table this device's, as its file holds them: { features = {...}, ... }
--- @param theirs table the backup's, brought up to this version
---   (Migrations.runAll), every id in them as it is here (`rename`)
--- @param opts table
---   kinds          { settings, actions, content, api_keys = true } what the reader picked
---   merge          what only this device has stays
---   same_device    the backup is of this device
---   exists(path)   whether that folder is there
---   has_notebooks  whether a notebook is kept on this device
---   has_key(id)    whether this device has a key for that provider
--- @return table a new table; what was given is left as it was
function SettingsJoin.take(mine, theirs, opts)
    local kinds = opts.kinds
    local function side(a, b, top)
        local out = {}
        for key, value in pairs(a) do out[key] = value end
        local function decide(key)
            if type(key) ~= "string" or (top and key == "features") then return end
            local kind = Registry.kindOf(key, top)
            if kind == "answer" then
                if a[key] == nil and kinds.settings then out[key] = b[key] end
            elseif kind == "region" then
                out[key] = region(key, a, b, opts)
            elseif kinds[kind] then
                if opts.merge then out[key] = joined(key, top, a, b) else out[key] = b[key] end
            end
        end
        for key in pairs(a) do decide(key) end
        for key in pairs(b) do
            if a[key] == nil then decide(key) end
        end
        if opts.merge then tidyDismissed(out) end
        return out
    end
    local features_here, features_there = listOf(mine.features), listOf(theirs.features)
    local out = side(mine, theirs, true)
    out.features = side(features_here, features_there, false)
    if kinds.settings then takeDevice(out.features, features_here, features_there, opts) end
    return out
end

--- What of the settings a backup of these kinds holds.
--- @param settings table as the file holds them
--- @return table
function SettingsJoin.pick(settings, kinds)
    local function side(from, top)
        local out = {}
        for key, value in pairs(from) do
            local kind = type(key) == "string" and Registry.kindOf(key, top)
            -- (a region goes with the settings too: `region` says when it is taken. The
            -- marks of what this version has already moved go along with everything)
            if kinds[kind] or kind == "stays" or (kind == "region" and (kinds.settings or kinds.api_keys))
                    or ((kind == "device" or kind == "answer") and kinds.settings) then
                out[key] = value
            end
        end
        return out
    end
    local out = side(settings, true)
    out.features = side(listOf(settings.features), false)
    return out
end

-- ── What a book, a folder and a group hold ───────────────────────────────────

--- One book's own settings. What they say of files beside the book is that book's here.
function SettingsJoin.book(mine, theirs, merge)
    local out = {}
    for key, value in pairs(mine) do
        if merge or Registry.BOOK_KEYS_STAY[key] then out[key] = value end
    end
    for key, value in pairs(theirs) do
        if not Registry.BOOK_KEYS_STAY[key] then out[key] = value end
    end
    return out
end

--- The settings folders hold. Another device's folders count where they are here too.
--- @param mine, theirs table { folders = { [path] = values }, asked }
--- @param opts table merge, same_device, exists
--- @return table what is kept from now on, number folders of the backup that are not here
function SettingsJoin.folders(mine, theirs, opts)
    if opts.same_device and not opts.merge then return theirs, 0 end
    local out, missing = { folders = copyOf(mine.folders), asked = mine.asked }, 0
    for folder, values in pairs(theirs.folders) do
        if opts.same_device or opts.exists(folder) then
            out.folders[folder] = opts.merge and mine.folders[folder] and Join.each(mine.folders[folder], values) or values
        else
            missing = missing + 1
        end
    end
    return out, missing
end

local function sourceKey(source)
    return table.concat({ source.kind or "", source.field or "", source.value or "", source.name or "", source.path or "" }, "\0")
end

-- What a group that is on both sides follows after a Merge (book_groups.lua, "What a
-- group follows"): the sources of both, and of the same one the backup's
-- @param known, out table the group here, and the backup's
-- @param books table its books from now on
local function followOfBoth(known, out, books)
    if type(known.follow) ~= "table" and not out.follow then return nil end
    local both, there = { sources = {}, own = {}, out = {}, new = {} }, {}
    both.settings = (out.follow or known.follow).settings
    for _idx, group in ipairs({ out, known }) do
        local follow = type(group.follow) == "table" and group.follow or nil
        for _s, source in ipairs(follow and listOf(follow.sources) or {}) do
            local key = sourceKey(source)
            if not there[key] then
                there[key] = true
                both.sources[#both.sources + 1] = source
            end
        end
        for _n, name in ipairs({ "own", "out", "new" }) do
            for path in pairs(follow and listOf(follow[name]) or {}) do both[name][path] = true end
        end
        -- (where it follows nothing, its books were all added by hand)
        for _b, path in ipairs(follow and {} or listOf(group.books)) do both.own[path] = true end
    end
    -- (taken out on one side, in the group on the other: it is in it)
    for _idx, path in ipairs(books) do both.out[path] = nil end
    for _idx, name in ipairs({ "own", "out", "new" }) do
        if next(both[name]) == nil then both[name] = nil end
    end
    return both
end

--- The book groups.
--- @param mine, theirs table lists of groups; theirs with the ids they have here
--- @param opts table merge, same_device; place(path) -> where that book is here, or
---   nil; holds(source) -> whether a folder or collection a group follows is here
--- @return table
function SettingsJoin.groups(mine, theirs, opts)
    local here = {}
    for _idx, group in ipairs(withIds(mine)) do here[group.id] = group end
    local arrived = {}
    for i, group in ipairs(withIds(theirs)) do
        local known = opts.merge and here[group.id]
        local out = copyOf(group)
        out.books = {}
        for _idx, path in ipairs(listOf(group.books)) do
            -- (a book that is not here stays listed in a group that is new here, as a
            -- missing file does; one that is here gets no missing books added)
            local at = opts.place(path)
            if at or opts.same_device or not known then out.books[#out.books + 1] = at or path end
        end
        if type(group.follow) == "table" then
            out.follow = nil
            local follow, sources = copyOf(group.follow), {}
            for _idx, source in ipairs(listOf(group.follow.sources)) do
                if opts.same_device or opts.holds(source) then sources[#sources + 1] = source end
            end
            follow.sources = sources
            for _idx, name in ipairs({ "own", "out", "new" }) do
                if type(group.follow[name]) == "table" then
                    follow[name] = {}
                    for path, v in pairs(group.follow[name]) do follow[name][opts.place(path) or path] = v end
                end
            end
            if #sources > 0 then out.follow = follow end
        end
        if known then
            local both = copyOf(known)
            for key, value in pairs(out) do both[key] = value end
            both.books = Join.list(listOf(known.books), out.books)
            both.follow = followOfBoth(known, out, both.books)
            if type(known.settings) == "table" and type(out.settings) == "table" then
                both.settings = Join.each(known.settings, out.settings)
            end
            out = both
        end
        arrived[i] = out
    end
    if not opts.merge then return arrived end
    return Join.things(listOf(mine), arrived)
end

return SettingsJoin
