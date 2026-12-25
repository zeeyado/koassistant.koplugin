--[[--
Keeps the device awake while a run is on its way.

KOReader puts a reader to sleep when nothing was touched for a while (its
auto suspend: 15 minutes as shipped, counted from the last touch), and the
request on its way stops there. While something holds this module, KOReader's
own switch for that is on (PluginShare.pause_auto_suspend, the one its auto
page turner and its KeepAlive plugin use), standby is held off (which is also
how a PocketBook's firmware is told not to sleep), and a Kindle's screensaver
timer is pushed back every few minutes, as KOReader does it within its own
time. When the last hold ends everything is as it was, and KOReader puts the
device to sleep at its next look if nobody has touched it meanwhile.

The power button and the cover put the device to sleep as always. Where
KOReader does not put the device to sleep itself nothing is done: a computer,
and an Android reader. A few of those sleep about 5 seconds after the last
change of the screen, which only something that moves on it prevents
(koassistant/ui/waiting.lua).

Who holds it: every waiting window and message, while its line moves
(Waiting.tick), and the runs behind the page that are on their way
(koassistant/ui/background_tasks.lua). A run that waits for the connection
does not: that can last for hours.

@module koassistant.core.keep_awake
]]

local logger = require("koassistant.core.logger")

local KeepAwake = {}

--- Seconds between two looks while it is held. KOReader's own number for a
--- Kindle: shorter than the shortest time after which its firmware sleeps.
KeepAwake.EVERY = 4 * 60
--- A hold ends by itself this many seconds after the last sign of life (a new
--- hold, or alive()): a run that hangs must not empty the battery.
KeepAwake.LONGEST = 2 * 60 * 60

-- What KOReader's switch is set to: true to whoever reads it, and known again
-- as ours (another plugin's own true is left when we let go)
local OURS = {}

local holds = 0
local on = false
local before     -- what the switch said before ours
local latest = 0 -- the last sign of life

--- Whether there is a sleep to hold off here.
--- @return boolean
function KeepAwake.works()
    local Device = require("device")
    return (Device.canSuspend and Device:canSuspend() or Device.isPocketBook and Device:isPocketBook()) and true or false
end

local function uiManager() return require("ui/uimanager") end

local function setSwitch()
    local PluginShare = require("pluginshare")
    if PluginShare.pause_auto_suspend == OURS then return end
    -- (somebody else's value, now or set over ours meanwhile)
    before = PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend = OURS
end

local function pushKindle()
    local Device = require("device")
    if not Device:isKindle() then return end
    local PowerD = Device:getPowerDevice()
    -- KOReader's own two exceptions: with its KeepAlive plugin on (it has
    -- switched the screensaver off) and while it charges, a push upsets the timer
    if require("pluginshare").keepalive then return end
    if PowerD:isCharging() and not (PowerD.isCharged and PowerD:isCharged()) then return end
    if PowerD.resetT1Timeout then PowerD:resetT1Timeout() end
end

local look

local function letGo()
    if not on then return end
    on = false
    uiManager():unschedule(look)
    local PluginShare = require("pluginshare")
    if PluginShare.pause_auto_suspend == OURS then PluginShare.pause_auto_suspend = before end
    before = nil
    uiManager():allowStandby()
    logger.dbg("KOAssistant: the device may sleep again")
end

look = function()
    if not on then return end
    if os.time() - latest > KeepAwake.LONGEST then
        logger.warn("KOAssistant: a run kept the device awake for too long and is let go,", holds, "held")
        letGo()
        return
    end
    setSwitch()
    pushKindle()
    uiManager():scheduleIn(KeepAwake.EVERY, look)
end

local function keep()
    latest = os.time()
    if on then
        setSwitch()
        return
    end
    on = true
    uiManager():preventStandby()
    logger.dbg("KOAssistant: the device is kept awake")
    look()
end

--- Keep the device awake until the function this returns is called (its second
--- call does nothing).
--- @return function release
function KeepAwake.hold()
    if not KeepAwake.works() then return function() end end
    holds = holds + 1
    keep()
    local released = false
    return function()
        if released then return end
        released = true
        holds = holds - 1
        if holds == 0 then letGo() end
    end
end

--- A sign of life of a run that holds it: a build has begun its next step.
function KeepAwake.alive()
    if holds > 0 then keep() end
end

return KeepAwake
