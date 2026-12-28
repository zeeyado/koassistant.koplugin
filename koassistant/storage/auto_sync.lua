--[[--
When the sync between devices comes by itself (B1165): one switch, off as shipped
(features.cloud_sync_auto). What a sync is, and what one that nobody asked for looks at,
is cloud_sync.lua's; with nothing new it is one small request in a child process.

It comes a moment after

  * KOReader was started, a book was opened or closed;
  * the device woke up, or got a connection;
  * something was saved here that is synced (BookSync.touched);

and at once with what was saved where the connection is about to go: KOReader turns Wi-Fi off
before many devices sleep.

It never asks for a connection. While another sync runs, a backup is made or brought back, or
an answer arrives, it waits; after a restore until KOReader is started again.

@module koassistant.storage.auto_sync
]]

local AutoSync = {}

-- In seconds. After something was saved: what is saved right after it goes with it
local AFTER_SAVE = 30
-- Until the next look at what it waits for; for an answer that arrives not longer than this
local WAIT, LONGEST = 10, 120
-- After one there is nothing new for so long, as long as nothing is saved here
local FRESH = 60
-- After the cloud refused something: asked again and again, some servers lock the account
local REST = 3600

local due            -- the look that is coming: { at, tries, waited }; nil = none is
local is_saved       -- something was saved that no sync has taken yet
local is_held        -- none in this session any more (AutoSync.hold)
local last_at, refused_at = 0, 0

local function cloudSync() return require("koassistant.storage.cloud_sync") end

local function isPast(time, seconds) return math.abs(os.time() - time) >= seconds end

-- The plugin's instance by now, where the sync is to come by itself
local function pluginOn()
    local plugin = not is_held and require("koassistant.ui.background_tasks").pluginInstance()
    local is_on = plugin and (plugin.settings:readSetting("features") or {}).cloud_sync_auto == true
    return is_on and cloudSync().folder() and plugin or nil
end

-- (whoever makes or brings back a backup has loaded what does it)
local function isBackupAtWork()
    local BackupManager = package.loaded["koassistant.storage.backup_manager"]
    return BackupManager ~= nil and BackupManager:isLocked()
end

local look

-- @param tries table|nil, waited number|nil see `due`
local function set(seconds, tries, waited)
    local UIManager, at = require("ui/uimanager"), os.time() + seconds
    if due then
        tries = tries or due.tries
        if due.at <= at then
            due.tries = tries
            return
        end
        UIManager:unschedule(look)
    end
    due = { at = at, tries = tries or {}, waited = waited or 0 }
    UIManager:scheduleIn(seconds, look)
end

look = function()
    local this, plugin, CloudSync = due or { tries = {}, waited = 0 }, pluginOn(), cloudSync()
    require("ui/uimanager"):unschedule(look)
    due = nil
    if not plugin then return end
    if not require("ui/network/manager"):isConnected() then
        -- (some devices say that they woke up, and nothing once they are connected)
        local again = table.remove(this.tries, 1)
        if again then set(again, this.tries) end
        return
    end
    if CloudSync.isRunning() or isBackupAtWork() or _G.KOAssistantStreaming and this.waited < LONGEST then
        return set(WAIT, this.tries, this.waited + WAIT)
    end
    -- (until a sync went through, one the reader asked for too)
    if not isPast(refused_at, REST) and (CloudSync.folder().last or { time = 0 }).time <= refused_at then return end
    local file = plugin.ui.document and plugin.ui.document.file
    local is_known = not file or require("koassistant.storage.book_sync").device().codes[file]
    if not is_saved and is_known and not isPast(last_at, FRESH) then return end
    is_saved, last_at = false, os.time()
    CloudSync.sync(plugin, { quiet = true, done = function(report)
        if report.why or report.stopped then is_saved = true end
        -- (on macOS KOReader stands still for a server that does not answer: not every time)
        if report.why and not ((report.why == "unreached" or report.why == "busy") and CloudSync.in_child) then
            refused_at = os.time()
        end
    end })
end

--- A sync some seconds from now, with whatever else calls for one until then.
--- @param tries table|nil where there is no connection by then: so many seconds later, each
---   time, it is looked again
function AutoSync.soon(seconds, tries)
    if pluginOn() then set(seconds, tries) end
end

--- Something was saved that the other devices are to get.
function AutoSync.saved()
    if not pluginOn() or cloudSync().isWriting() then return end
    is_saved = true
    set(AFTER_SAVE)
end

--- A backup was restored: none comes before KOReader is started again. What the backup did not
--- have returns with a sync, and until then the reader can turn the sync off.
function AutoSync.hold() is_held = true end

--- The device goes to sleep: what was saved starts on its way now.
function AutoSync.beforeSleep()
    if is_saved then look() end
end

--- The connection is about to go: what was saved is sent first, and KOReader waits for it some
--- seconds.
function AutoSync.beforeOffline()
    if not pluginOn() then return end
    cloudSync().hurry(5)
    if not is_saved then return end
    look()
    cloudSync().hurry(5)
end

return AutoSync
