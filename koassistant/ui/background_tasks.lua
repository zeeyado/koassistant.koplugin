--[[--
Background tasks: runs the reader sent away from their waiting window.

A window that makes the reader wait has a Background button beside Stop. A
tap closes the window, the work goes on, and the reader is told when the
result is ready: by a question (View / Later / Only notify from now on) or
by one line at the top of the page, by one setting for each kind of result.
What is on its way, and what finished and was not opened, is one list,
behind the panels' "Background tasks (N)" row.

One of each, for every kind of run:

  * the button a waiting window shows (`button`),
  * the list (`add`, a task's own functions, `rows`, `show`),
  * the function that tells the reader (a task's `ready` and `failureText`),
  * what a sleep does to a run on its way (`onSuspend`, `onNetworkConnected`).

A run with an engine of its own (an X-Ray's build, or its single update in
the background) is a task too, from its start: the list follows that engine
and never drives it (`own_engine`, a task's `report`).

A request that saves its answer for the book, or answers a chat, carries an
`offer` from where it is built to the windows it waits in (the stream window,
the window of a whole answer): the offer gives each window its button, adds
the task at the tap, hands a later request of the same run to that task, and
is where the run's end is told (`offer`, and an offer's own functions).

The list lives as long as KOReader runs: a run does not outlive it, and a
finished result stays where its kind saves it (a picture in the gallery, an
X-Ray with its book). A chat that the reader's settings do not save by itself
is the exception: it is in the list alone until it is opened (`unsaved`).

@module koassistant.ui.background_tasks
]]

local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template

local BackgroundTasks = {}

--- How many runs may be on their way in the background at once. Each holds a
--- child process: about 27 MB of memory, and no work to speak of (a page
--- turns as fast beside six of them as beside none; measured in KOReader's
--- Linux release). FEW_RUNNING always have room; more only while at least
--- SPARE_MEMORY bytes can still be used, by KOReader's own count. A run that
--- waits in its own window is not counted.
BackgroundTasks.MAX_RUNNING = 4
BackgroundTasks.FEW_RUNNING = 2
BackgroundTasks.SPARE_MEMORY = 100 * 1024 * 1024

--- A run a sleep stopped is sent again by itself when Wi-Fi is back, and the
--- provider may charge for the stopped request as well. Stopped this many
--- times, it waits for the reader's Resume instead of another send.
BackgroundTasks.MAX_SLEEP_STOPS = 2

--- Seconds between "Wi-Fi is back" and the send: a connection is announced
--- before it can be used (the X-Ray's checkpoints wait as long)
BackgroundTasks.RECONNECT_DELAY = 3

--- The longest subject a message shows, and the longest a row of the list
--- shows beside its button, in bytes. A row's text that is wider than its
--- place is drawn smaller by KOReader, each row by its own length: 26 bytes
--- after the kind's word stay at the list's own size on a 6 inch screen.
BackgroundTasks.TITLE_BYTES = 60
BackgroundTasks.ROW_TITLE_BYTES = 26
--- The longest name of an action a row or a one-line notice shows, in bytes
--- (a kind that speaks in the action's name: the name shares the row's room
--- with the subject)
BackgroundTasks.NAME_BYTES = 20

--- The mark of the list's row in the panels
BackgroundTasks.EMOJI = "\u{23F3}"

--- The two ways the reader is told, as the settings rows list them (the
--- schema's rows take this table as their options)
BackgroundTasks.WAYS = {
    { value = "ask", label = _("Ask (View / Later)"), short = _("Ask") },
    { value = "notify", label = _("Notify"), short = _("Notify") },
}

-- The kinds of result. `setting` = the features key of the kind's row on
-- Settings → Chat & Export → Background Tasks, `default` = that row's shipped
-- choice where it is not the question; the rest is every word of the kind,
-- once (`failed` and `paused` only for a kind the list itself sends again).
-- Every function that takes a subject is also handed the task's name (the
-- action that made the result), which only a kind of many actions uses
-- (`withAction`: the two in one, for a kind whose results may have no action).
local function withAction(title, name)
    if name and not (title and title:match("%S")) then return name end
    return name and T(_("%1: %2"), name, title) or title
end
local KINDS = {
    picture = {
        setting = "background_ready_picture",
        sent = function() return _("You will be told when the picture is ready.") end,
        row = function(title) return T(_("Picture: %1"), title) end,
        ready = function(title) return T(_("Your picture is ready:\n\n%1"), title) end,
        notice = function() return _("Your picture is ready (Background tasks).") end,
        failed = function(title, message)
            return T(_("The picture made in the background (%1) could not be finished.\n\n%2"), title, message)
        end,
        stop = function(title)
            return T(_("Stop making this picture?\n\n%1\n\nThe provider may still charge for it."), title)
        end,
        paused = function(title)
            return T(_("The picture made in the background (%1) was stopped by the device's sleep more than once.\n\nIt was not sent again, since a provider may charge for every send. Resume it from Background tasks."), title)
        end,
        ways = function() return _("When a picture is ready") end,
        dial = function(value) return T(_("Pictures when ready: %1 ▾"), value) end,
    },
    -- An X-Ray, however it is built (in checkpoints, in one request, an
    -- update): one line by default, since a build may end long after it was
    -- started. Its words hold for each of those runs.
    xray = {
        setting = "background_ready_xray",
        default = "notify",
        sent = function() return _("You will be told when the X-Ray is ready.") end,
        row = function(title) return T(_("X-Ray: %1"), title) end,
        ready = function(title) return T(_("Your X-Ray is ready:\n\n%1"), title) end,
        notice = function() return _("Your X-Ray is ready (Background tasks).") end,
        -- (a single request sent away from its stream window: the list sends
        -- it again after a sleep, and it stops when its book is closed)
        failed = function(title, message)
            return T(_("The X-Ray made in the background (%1) could not be finished.\n\n%2"), title, message)
        end,
        stop = function(title)
            return T(_("Stop building this X-Ray?\n\n%1\n\nWhat is already built is kept. The provider may still charge for the request on its way."), title)
        end,
        paused = function(title)
            return T(_("The X-Ray made in the background (%1) was stopped by the device's sleep more than once.\n\nIt was not sent again, since a provider may charge for every send. Resume it from Background tasks."), title)
        end,
        book_closed = function() return _("X-Ray stopped: its book was closed.") end,
        already = function()
            return _("This book's X-Ray is already being made in the background. It is listed under Background tasks.")
        end,
        ways = function() return _("When an X-Ray is ready") end,
        dial = function(value) return T(_("X-Ray when ready: %1 ▾"), value) end,
    },
    -- Every other answer an action saves for the book (a recap, an analysis,
    -- a quiz, a section's X-Ray, a reader's own action that saves a result):
    -- what View Artifacts lists. It speaks in the action's name.
    artifact = {
        setting = "background_ready_artifact",
        sent = function(name) return T(_("You will be told when %1 is ready."), name) end,
        row = function(title, name) return T(_("%1: %2"), name, title) end,
        ready = function(title, name) return T(_("%1 is ready:\n\n%2"), name, title) end,
        notice = function(name) return T(_("%1 is ready (Background tasks)."), name) end,
        failed = function(title, message, name)
            return T(_("%1 (%2), made in the background, could not be finished.\n\n%3"), name, title, message)
        end,
        stop = function(title, name)
            return T(_("Stop making this?\n\n%1: %2\n\nThe provider may still charge for it."), name, title)
        end,
        paused = function(title, name)
            return T(_("%1 (%2), made in the background, was stopped by the device's sleep more than once.\n\nIt was not sent again, since a provider may charge for every send. Resume it from Background tasks."), name, title)
        end,
        already = function(name)
            return T(_("%1 is already being made for this book in the background. It is listed under Background tasks."), name)
        end,
        ways = function() return _("When an artifact is ready") end,
        dial = function(value) return T(_("Artifacts when ready: %1 ▾"), value) end,
    },
    -- An answer in a chat: the first one (a typed question, an action whose
    -- answer is a chat) and every reply. Named by its action when it has one.
    -- The words do not say "ready to read in Chat History": whether it is
    -- saved there is the reader's Auto-save setting (`unsaved`).
    chat = {
        setting = "background_ready_chat",
        sent = function() return _("You will be told when the answer is ready.") end,
        row = function(title, name) return withAction(title, name or _("Chat")) end,
        ready = function(title, name)
            return T(_("Your answer is ready:\n\n%1"), withAction(title, name))
        end,
        notice = function() return _("Your answer is ready (Background tasks).") end,
        failed = function(title, message, name)
            return T(_("The answer made in the background (%1) could not be finished.\n\n%2"),
                withAction(title, name), message)
        end,
        stop = function(title, name)
            return T(_("Stop this answer?\n\n%1\n\nThe provider may still charge for it."),
                withAction(title, name))
        end,
        paused = function(title, name)
            return T(_("The answer made in the background (%1) was stopped by the device's sleep more than once.\n\nIt was not sent again, since a provider may charge for every send. Resume it from Background tasks."),
                withAction(title, name))
        end,
        already = function()
            return _("This chat has an answer on its way, or one you have not opened yet, under Background tasks. Open it from there to go on.")
        end,
        ways = function() return _("When a chat answer is ready") end,
        dial = function(value) return T(_("Chats when ready: %1 ▾"), value) end,
    },
}
BackgroundTasks.KINDS = KINDS

-- The tasks, oldest first. A task is in the list from the tap on Background
-- until its result is opened, it fails, it is stopped, it needs the reader
-- (a refused picture's question), or the reader removes it.
local tasks = {}
local list_dialog     -- the list, while it is shown
local task_dialog     -- a task's own page, while it is shown,
local task_shown      -- and its task
local reconnect_fire  -- the send that waits out RECONNECT_DELAY

local Task = {}
Task.__index = Task

--- The plugin instance: the reader's when a book is open, else the file
--- browser's (its settings hold the rows, its popup shows their lists)
function BackgroundTasks.pluginInstance()
    local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok_r and ReaderUI.instance and ReaderUI.instance.koassistant then
        return ReaderUI.instance.koassistant
    end
    local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
    if ok_f and FileManager.instance and FileManager.instance.koassistant then
        return FileManager.instance.koassistant
    end
    return nil
end

local function liveFeatures()
    local plugin = BackgroundTasks.pluginInstance()
    return plugin and plugin.settings and plugin.settings:readSetting("features") or {}
end

-- One line at the top of the page (a tap passes through it, and it leaves
-- by itself): kept short, since KOReader cuts it at the screen's edge
local function toast(text)
    require("ui/uimanager"):show(require("ui/widget/notification"):new{ text = text })
end

-- A message the reader did not ask for: the taps already on their way (a
-- page turn) are dropped instead of dismissing it unread
local function unaskedMessage(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
        text = text, flush_events_on_show = true,
    })
end

-- Whether the next send of a task a sleep stopped is the reader's (Resume)
-- and no longer the list's
local function resumeOnly(task)
    return task.sleeps >= BackgroundTasks.MAX_SLEEP_STOPS
end

-- A subject on one line, within max_bytes: cut on a whole character, and on
-- a whole word where one ends near the cut (a text with no spaces has none)
local function cut(text, max_bytes)
    local flat = tostring(text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
    if #flat <= max_bytes then return flat end
    local head = require("koassistant.request.scope_resolver").utf8Head(flat, max_bytes)
    if flat:sub(#head + 1, #head + 1) ~= " " then
        local last_space = head:match("^.*()%s")
        if last_space and last_space > #head / 2 then head = head:sub(1, last_space - 1) end
    end
    -- no comma, space or opening bracket left hanging before the dots; a mark
    -- that belongs to the word before it stays ("Up to 28%…", never "Up to 28…")
    return (head:gsub("[%s%,%;%:%.%-%(%[%{%/%&%+%=]+$", "")) .. "…"
end

-- ---------------------------------------------------------------------------
-- The setting: how the reader is told, for each kind of result
-- ---------------------------------------------------------------------------

--- How the reader is told that a result of this kind is ready: "ask" (the
--- question) or "notify" (one line at the top of the page). Unset, it is the
--- kind's own default: the question, unless the kind says otherwise.
--- @param kind string a key of KINDS
--- @param features table|nil the settings to read (the live ones by default)
function BackgroundTasks.way(kind, features)
    local spec = KINDS[kind]
    local value = spec and (features or liveFeatures())[spec.setting]
    if value == "notify" or value == "ask" then return value end
    return spec and spec.default or "ask"
end

--- Set a kind's way, as its settings row does.
function BackgroundTasks.setWay(kind, way)
    local plugin = BackgroundTasks.pluginInstance()
    local spec = KINDS[kind]
    if not (plugin and plugin.settings and spec) then return false end
    local features = plugin.settings:readSetting("features") or {}
    features[spec.setting] = way
    plugin.settings:saveSetting("features", features)
    plugin.settings:flush()
    if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    return true
end

local function wayShort(way)
    for _idx, option in ipairs(BackgroundTasks.WAYS) do
        if option.value == way then return option.short end
    end
    return way
end

--- The two ways of a kind as a list to pick from: the list of the kind's own
--- settings row. on_close runs at every exit of the list; anchor = the
--- button the list hangs from (a function that returns its dimen), without
--- one it opens in the middle of the screen.
function BackgroundTasks.showWays(kind, on_close, anchor)
    local plugin = BackgroundTasks.pluginInstance()
    local spec = KINDS[kind]
    if not (plugin and spec and plugin.showQuickSettingsPopup) then return end
    local SettingsSchema = require("koassistant.ui.settings_schema")
    local item = SettingsSchema:getItemById(spec.setting)
    if not item then return end
    local menu_item = require("koassistant.ui.settings_manager"):createMenuItem(plugin, item, SettingsSchema)
    plugin:showQuickSettingsPopup(spec.ways(),
        require("koassistant.ui.quick_panel").popupItems(menu_item.sub_item_table), true, on_close, anchor)
end

--- What a notice about a run that failed in the background says: it names
--- the run before the failure's own message, since the reader is in the book
--- by then and may have more than one on its way.
--- @param name string|nil the action that made it (a kind of many actions)
function BackgroundTasks.failureText(kind, title, message, name)
    return KINDS[kind].failed(cut(title, BackgroundTasks.TITLE_BYTES), message, name)
end

-- ---------------------------------------------------------------------------
-- The button of a waiting window
-- ---------------------------------------------------------------------------

--- The Background button a waiting window shows beside Stop: a tap sends the
--- run away (the window's own on_background closes it and adds the task), a
--- hold shows the two ways the reader can be told, hanging from the button.
--- @param spec table { kind = a key of KINDS, on_background = function,
---   anchor = function(): the built button's dimen (optional),
---   text = its words where there is no window yet to send away (optional) }
--- @return table a button for a ButtonTable row
function BackgroundTasks.button(spec)
    return {
        text = spec.text or _("Background"),
        id = "background",
        callback = function() spec.on_background() end,
        hold_callback = function() BackgroundTasks.showWays(spec.kind, nil, spec.anchor) end,
    }
end

-- ---------------------------------------------------------------------------
-- The list
-- ---------------------------------------------------------------------------

local refreshList

--- Whether one more run may go to the background. A run with an engine of
--- its own is not counted: that engine keeps its own count (one X-Ray build
--- at a time).
--- @return boolean, number how many are on their way
function BackgroundTasks.hasRoom()
    local running = 0
    for _idx, task in ipairs(tasks) do
        if task.state ~= "ready" and not task.own_engine then running = running + 1 end
    end
    if running < BackgroundTasks.FEW_RUNNING then return true, running end
    if running >= BackgroundTasks.MAX_RUNNING then return false, running end
    -- (nil where KOReader cannot tell: a computer)
    local util = require("util")
    local free = util.calcFreeMem and util.calcFreeMem()
    return type(free) ~= "number" or free >= BackgroundTasks.SPARE_MEMORY, running
end

--- Whether a run can be started behind the page now. A full list is said
--- before anything is asked or sent: nothing has started, and the reader can
--- still wait for the run in its window.
--- @param in_window string the words of the button that starts it there
function BackgroundTasks.canStart(in_window)
    local room, running = BackgroundTasks.hasRoom()
    if room then return true end
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
        text = T(_("%1 tasks are already running in the background. Start this one when one of them has finished, or tap \"%2\" and wait for it in its window."),
            running, in_window),
    })
    return false
end

--- Send a run to the background. The caller adds the task first and closes
--- its window after: a run the list has no room for stays in its window.
--- @param spec table {
---   kind = a key of KINDS,
---   title = the run's subject (a picture's description, an X-Ray's book),
---   started = os.time() of the run's start,
---   phase = the waiting window's last line,
---   stop = function(): stop the run, as its window's Stop does,
---   sleep = function(): the device goes to sleep with its radio; stop what
---     is on the wire and return true when something was stopped (optional),
---   wake = function(): send what the sleep stopped again (with sleep),
---   key = what names the result at its own place, when it is known from the
---     start (an X-Ray's book),
---   own_engine = true: a run that was never in a waiting window and has an
---     engine of its own (an X-Ray's checkpoint build). It is not counted,
---     the list's sleep rule leaves it to that engine, which says where the
---     run stands through the task's `report` and gives `wake` for Resume,
---   quiet = true: no line that says it was sent (the run says its own),
---   page = function(): what a tap on the row's name shows while the run is
---     on its way, in place of the task's page (the run's own window),
---   name = the action that makes the result (a kind of many actions),
---   view_text = the word for opening the result where it is not View (a
---     quiz is started),
---   back = { view = function() }: the window the run was started from holds
---     something of the reader's (a chat, and the question typed into it):
---     how it is opened again when the run brings nothing (`noAnswer`),
---   book = the book's path, with ends_with_book = true: a run that stops
---     when that book is closed (`bookClosed`) }
--- @return table|nil the task, or nil when there is no room (said to the
---   reader: the run stays in its window)
function BackgroundTasks.add(spec)
    if not KINDS[spec.kind] then
        logger.warn("KOAssistant: a background task of an unknown kind:", tostring(spec.kind))
        return nil
    end
    local room, running = BackgroundTasks.hasRoom()
    if not spec.own_engine and not room then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = T(_("%1 tasks are already running in the background, so this one stays in its window."), running),
        })
        return nil
    end
    local task = setmetatable({
        kind = spec.kind,
        title = spec.title,
        started = spec.started or os.time(),
        phase = spec.phase,
        stop = spec.stop,
        sleep = spec.sleep,
        wake = spec.wake,
        key = spec.key,
        own_engine = spec.own_engine or nil,
        page = spec.page,
        name = spec.name,
        view_text = spec.view_text,
        back = spec.back,
        book = spec.book,
        ends_with_book = spec.ends_with_book or nil,
        state = "running",
        sleeps = 0,
    }, Task)
    tasks[#tasks + 1] = task
    if not spec.quiet then task:sentAway() end
    refreshList()
    return task
end

--- Say that the run goes on without its window, and that the reader will be
--- told (the line `add` says; a run with a window of its own that comes and
--- goes says it at each tap on Background).
function Task:sentAway()
    toast(KINDS[self.kind].sent(self:shortName()))
end

--- The action's name, short enough for a row or a one-line notice (nil for
--- a kind that has one word for all its results).
function Task:shortName()
    return self.name and cut(self.name, BackgroundTasks.NAME_BYTES) or nil
end

--- A run with an engine of its own says where it stands: "running", or
--- "waiting" (for the connection: its row offers Resume, which calls `wake`).
function Task:report(state)
    if state == "running" then require("koassistant.core.keep_awake").alive() end
    if self.state == state or self.state == "ready" or not self:listed() then return end
    self.state = state
    refreshList()
end

--- The task's subject, short enough for a message.
function Task:shortTitle(max_bytes)
    return cut(self.title, max_bytes or BackgroundTasks.TITLE_BYTES)
end

--- The waiting window's line, kept for the list while there is no window.
function Task:setPhase(text)
    self.phase = text
end

--- Whether the task is still in the list.
function Task:listed()
    for _idx, task in ipairs(tasks) do
        if task == self then return true end
    end
    return false
end

--- Take the task out of the list: it failed, it was stopped, it needs the
--- reader, or its result was opened.
function Task:leave()
    for i, task in ipairs(tasks) do
        if task == self then
            table.remove(tasks, i)
            break
        end
    end
    self.state = "gone"
    self.stop, self.sleep, self.wake, self.page, self.back = nil, nil, nil, nil, nil
    refreshList()
end

--- The same for the task's own subject.
function Task:failureText(message)
    return BackgroundTasks.failureText(self.kind, self.title, message, self.name)
end

-- The result stays in the list, unopened. `said` = one line that says so.
function Task:keep(said)
    if self.kept then
        local ok, err = pcall(self.kept)
        if not ok then logger.warn("KOAssistant: after keeping a background result:", err) end
    end
    if said then toast(said) end
end

--- Open the task's result and take the task out of the list.
function Task:open()
    local view = self.view
    self:leave()
    if not view then return end
    local ok, err = pcall(view)
    if not ok then logger.warn("KOAssistant: opening a background result:", err) end
end

--- The result is ready and saved: tell the reader, by the kind's setting.
--- The ONE place that does: a question (View opens it, Later keeps it in the
--- list, Only notify from now on flips the kind's setting and keeps it), or
--- one line at the top of the page.
--- @param result table {
---   view = function(): open the result,
---   key = what names the result at its own place (a picture's file name),
---   kept = function(): the result was not opened now (optional),
---   unsaved = true: the result is in this list alone, until it is opened }
function Task:ready(result)
    if not self:listed() then return end
    self.state = "ready"
    self.view, self.key, self.kept = result.view, result.key or self.key, result.kept
    self.unsaved = result.unsaved or nil
    self.stop, self.sleep, self.wake, self.page, self.back = nil, nil, nil, nil, nil
    refreshList()
    local spec = KINDS[self.kind]
    if BackgroundTasks.way(self.kind) == "notify" then
        self:keep(spec.notice(self:shortName()))
        return
    end
    local task = self
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new{
        text = spec.ready(self:shortTitle(), self.name),
        ok_text = self.view_text or _("View"),
        cancel_text = _("Later"),
        other_buttons_first = true,
        other_buttons = { { {
            text = _("Only notify from now on"),
            callback = function()
                BackgroundTasks.setWay(task.kind, "notify")
                task:keep(_("From now on, a notice. Kept under Background tasks."))
            end,
        } } },
        -- it comes in the middle of reading: a page-turn tap already on its
        -- way must not answer it (a tap outside is Later)
        flush_events_on_show = true,
        ok_callback = function() task:open() end,
        cancel_callback = function() task:keep(_("Kept under Background tasks.")) end,
    })
end

--- The run ended with nothing to show, and the window it was started from
--- holds something of the reader's (`back`): the task stays in the list, and
--- View opens that window again. A failure is said, with that window one tap
--- away; a stop is the reader's own and says nothing.
--- @param message string|nil why it could not be finished
function Task:noAnswer(message)
    if not self:listed() or self.state == "ready" then return end
    local text = message and self:failureText(message)
    self.state, self.unanswered = "ready", true
    self.view = self.back.view
    self.stop, self.sleep, self.wake, self.page, self.back = nil, nil, nil, nil, nil
    refreshList()
    if not text then return end
    local task = self
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new{
        text = text .. "\n\n" .. _("The chat and what you typed are kept."),
        ok_text = _("Open chat"),
        cancel_text = _("Later"),
        flush_events_on_show = true,
        ok_callback = function() task:open() end,
        cancel_callback = function() task:keep(_("Kept under Background tasks.")) end,
    })
end

--- A result was opened or deleted at its own place (the gallery): it is no
--- longer waiting in the list.
function BackgroundTasks.opened(kind, key)
    local changed = false
    for i = #tasks, 1, -1 do
        local task = tasks[i]
        if task.state == "ready" and task.kind == kind and task.key == key then
            table.remove(tasks, i)
            task.state = "gone"
            changed = true
        end
    end
    if changed then refreshList() end
end

--- The runs of a kind that have an engine of their own and are on their way:
--- that engine takes out of the list (a task's `leave`) the ones it no longer
--- runs.
--- @return table tasks, a list of its own (leaving one does not disturb it)
function BackgroundTasks.engineTasks(kind)
    local out = {}
    for _idx, task in ipairs(tasks) do
        if task.own_engine and task.kind == kind and task.state ~= "ready" then out[#out + 1] = task end
    end
    return out
end

--- The key of an artifact's place: its book and the name it is saved under
--- there (an action's id, a section's key). The one writer of that key: the
--- run that makes the artifact and every door that opens or deletes it name
--- it through here.
function BackgroundTasks.artifactKey(file, name)
    if not (file and name) then return nil end
    return file .. "\0" .. name
end

--- Whether a run sent away from its window is on its way to this result (a
--- kind and the key of its place): the same result is not made twice at
--- once. A run with an engine of its own is that engine's to guard.
function BackgroundTasks.onItsWay(kind, key)
    if key == nil then return false end
    for _idx, task in ipairs(tasks) do
        if task.kind == kind and task.key == key and task.state ~= "ready" and not task.own_engine then
            return true
        end
    end
    return false
end

-- The task of a result's place, whatever its state (a chat has one at most)
local function taskAt(kind, key)
    if key == nil then return nil end
    for _idx, task in ipairs(tasks) do
        if task.kind == kind and task.key == key then return task end
    end
    return nil
end

--- Whether the list holds a run of this place, on its way or ended and not
--- opened yet. A chat goes on from there: a reply sent beside it would leave
--- the conversation in two halves, and the store keeps one.
function BackgroundTasks.holds(kind, key)
    return taskAt(kind, key) ~= nil
end

--- The places of a kind the list holds a run of, for the question before a
--- delete: { [key] = "waiting" (it is on its way, or a sleep stopped it),
--- "unopened" (its result is there and nobody has seen it), "unanswered" (it
--- brought nothing) }.
function BackgroundTasks.held(kind)
    local out = {}
    for _idx, task in ipairs(tasks) do
        if task.kind == kind and task.key ~= nil then
            out[task.key] = task.state ~= "ready" and "waiting" or task.unanswered and "unanswered" or "unopened"
        end
    end
    return out
end

--- What a run belongs to was deleted by the reader (its chat): the run goes
--- with it. One on its way is stopped, one that waits here leaves the list, and
--- nobody is told: the question before the delete said so.
function BackgroundTasks.deleted(kind, key)
    local task = taskAt(kind, key)
    if not task then return end
    local stop = task.state ~= "ready" and task.stop or nil
    -- (out of the list first: the stopped request's own end then finds no task
    -- to settle, and says nothing)
    task:leave()
    if not stop then return end
    local ok, err = pcall(stop)
    if not ok then logger.warn("KOAssistant: stopping the request of what was deleted:", err) end
end

--- A result is about to be opened at its own place (a chat, in Chat History).
--- One that is saved there leaves the list, as `opened` says. One that is
--- not (a chat with an answer that is in the list alone, or a question that
--- got none) is opened from the list in its stead.
--- @return boolean whether it was opened here
function BackgroundTasks.openHere(kind, key)
    local task = taskAt(kind, key)
    if not task or task.state ~= "ready" then return false end
    if not (task.unsaved or task.unanswered) then
        BackgroundTasks.opened(kind, key)
        return false
    end
    task:open()
    return true
end

--- What a start the reader asked for says when it must wait for a request
--- that is still on the wire (one request of that sort at a time): the list
--- is named when the request is one of its runs.
function BackgroundTasks.busyText()
    for _idx, task in ipairs(tasks) do
        if task.state == "running" and not task.own_engine then
            return _("A request is still on its way in the background (Background tasks). Start this when it has finished.")
        end
    end
    return _("Another request is still on its way. Start this when it has finished.")
end

-- The sentences `alreadyText` handed out (a few: one per kind and action)
local already_said = {}

--- What a second start of a result that is on its way is answered with.
--- @param name string|nil the action (a kind of many actions)
function BackgroundTasks.alreadyText(kind, name)
    local spec = KINDS[kind]
    local text = spec and spec.already and spec.already(name and cut(name, BackgroundTasks.NAME_BYTES) or nil) or nil
    if text then already_said[text] = true end
    return text
end

--- That answer, found at the end of what a run's completion was handed (a
--- caller may have put its own words before it). It is no failed request:
--- whoever shows it says the sentence as it is.
--- @return string|nil the sentence
function BackgroundTasks.alreadyIn(text)
    if type(text) ~= "string" then return nil end
    for said in pairs(already_said) do
        if #text >= #said and text:sub(-#said) == said then return said end
    end
    return nil
end

--- A book was closed: the runs that end with their book (`ends_with_book`)
--- stop, as their Stop does, and one line says so. What is ready stays.
function BackgroundTasks.bookClosed(file)
    if not file then return end
    local said
    for i = #tasks, 1, -1 do
        local task = tasks[i]
        if task.ends_with_book and task.book == file and task.state ~= "ready" then
            local stop = task.stop
            if stop then
                local ok, err = pcall(stop)
                if not ok then logger.warn("KOAssistant: stopping a background task at its book's close:", err) end
            end
            if task:listed() then task:leave() end
            local spec = KINDS[task.kind]
            said = said or (spec.book_closed and spec.book_closed())
        end
    end
    -- Said once the close is over: a line shown from inside it would spend
    -- its seconds while the book closes, before the screen is drawn again
    if said then
        require("ui/uimanager"):nextTick(function() toast(said) end)
    end
end

-- ---------------------------------------------------------------------------
-- A request that may leave its waiting window
-- ---------------------------------------------------------------------------

local Offer = {}
Offer.__index = Offer

-- The completions whose only work is to show the run's answer (the input
-- window's, a direct tap's). The list's View can stand in for one of those,
-- and for no other: a caller that needs its completion (the next step of a
-- chain, a run made for its text) does not mark it, and its runs get no
-- Background button. Weak: a completion is kept by its run alone.
local only_shows = setmetatable({}, { __mode = "k" })

--- Mark a run's completion as one that only shows the answer.
--- @return function the same function
function BackgroundTasks.markOnlyShows(completion)
    if type(completion) == "function" then only_shows[completion] = true end
    return completion
end

--- Whether a completion was marked so.
function BackgroundTasks.onlyShows(completion)
    return type(completion) == "function" and only_shows[completion] == true
end

--- What a request that saves its answer carries from where it is built to
--- the windows it waits in. One per run: a request sent again for the same
--- run (after a sleep, at a stated limit) carries the same one.
--- @param spec table {
---   kind = a key of KINDS, title = the run's subject (the book),
---   name = the action (a kind of many actions),
---   key = what names the result at its own place,
---   view_text = the word for opening it where it is not View,
---   book = the book's path, ends_with_book = true: it stops with its book,
---   resend = function(): send the request again, with no window,
---   on_sent = function(): the run just left its window (what else of it is
---     on screen goes too: the chat a reply was typed in, a selection's mark),
---   back = as in `add`: the window it was started from, for a run that
---     brings nothing,
---   start_away = true: the reader started it in the background, so it leaves
---     as its first request goes out and no window of it is shown }
function BackgroundTasks.offer(spec)
    return setmetatable({
        kind = spec.kind, title = spec.title, name = spec.name, key = spec.key,
        view_text = spec.view_text, book = spec.book, ends_with_book = spec.ends_with_book,
        resend = spec.resend, start_away = spec.start_away or nil,
        on_sent = spec.on_sent, back = spec.back,
        started = os.time(),
    }, Offer)
end

--- The offer a request's config carries, or nil. It rides as a function (a
--- table on a config is copied on the way to the router, a function is not).
function BackgroundTasks.offerOf(config)
    local carrier = type(config) == "table" and config._background
    if type(carrier) ~= "function" then return nil end
    local offer = carrier()
    return getmetatable(offer) == Offer and offer or nil
end

--- What rides the config: `config._background = offer:carrier()`.
function Offer:carrier()
    local offer = self
    return function() return offer end
end

--- Whether the run is in the background now: a request that starts then
--- shows no window and hands its controls over (`attach`).
function Offer:away()
    return self.task ~= nil
end

--- Whether a window of this run shows the Background button: not once the
--- run is away, nor after its end.
function Offer:open()
    return not self.task and not self.ended
end

--- The Background button for a window of this run.
--- @param controls table {
---   stop = function(): stop the request, as the window's Stop does,
---   sleep = function(): the device sleeps; kill what is on the wire with no
---     word to anybody and return true when something was killed,
---   close = function(): take the window away and let the request go on,
---   anchor = function(): the built button's dimen (optional) }
function Offer:button(controls)
    local offer = self
    return BackgroundTasks.button({
        kind = self.kind,
        on_background = function() offer:send(controls) end,
        anchor = controls.anchor,
    })
end

--- Send the run to the background: the task first, then the window closes.
--- With no room in the list the run stays in its window (said by `add`).
--- What the run may still have to ask is asked before that (`ask_first(leave)`:
--- its maker's; a search of a text that is on Ask): leave() after an answer,
--- nothing after a Cancel, and the run stays in its window.
--- @return table|nil the task
function Offer:send(controls)
    if self.task or self.ended then return self.task end
    local offer = self
    if self.ask_first then
        self.ask_first(function() offer:send(controls) end)
        return nil
    end
    -- a finished result of the same place gives its row to the new run
    BackgroundTasks.opened(self.kind, self.key)
    local task = BackgroundTasks.add({
        kind = self.kind, title = self.title, name = self.name, key = self.key,
        started = self.started, view_text = self.view_text, back = self.back,
        book = self.book, ends_with_book = self.ends_with_book,
        stop = controls.stop, sleep = controls.sleep,
        wake = self.resend and function() offer.resend() end or nil,
    })
    if not task then return nil end
    self.task = task
    if controls.close then controls.close() end
    if self.on_sent then self.on_sent() end
    return task
end

--- The run's request goes out now (gpt_query.lua, once the connection is up:
--- KOReader's own question about Wi-Fi may be answered with no). One the reader
--- started in the background (start_away) leaves here, once: nothing is asked
--- any more, and its request starts with no window (away). With no room in the
--- list it is waited for in its window as any run is (`add` says so).
function Offer:begin()
    if not self.start_away then return end
    self.start_away = nil
    self:send({})
end

--- A request that started while the run is away hands the task its own Stop
--- and its own sleep rule (the earlier request's are dead).
function Offer:attach(controls)
    local task = self.task
    if task and (task.state == "gone" or task.unanswered) then
        -- stopped in the list before its request went out: that request
        -- stops too, or it would be paid for with nobody told
        if controls.stop then require("ui/uimanager"):nextTick(controls.stop) end
        return
    end
    if not task or not task:listed() or task.state == "ready" then return end
    task.stop, task.sleep = controls.stop, controls.sleep
end

--- The run ended. For a run that stayed in its window this answers false and
--- the caller ends it as such a run ends. For one that was sent away the
--- reader is told here and nowhere else: a result through the task's `ready`,
--- a failure in one message that names the run, a stop by nothing. A run with
--- a window to go back to (`back`) stays in the list when it brings nothing.
--- @param result table { view = function(): open the result, unsaved = true:
---   it is nowhere else than here } |
---   { message = why it could not be finished } | {} (stopped by the reader)
--- @return boolean whether the run had been sent away
function Offer:finish(result)
    self.ended = true
    local task = self.task
    self.task = nil
    if not task then return false end
    if not task:listed() or task.state == "ready" then return true end
    if result.view then
        task:ready({ view = result.view, key = self.key, unsaved = result.unsaved })
        return true
    end
    if task.back then
        task:noAnswer(result.message)
        return true
    end
    local text = result.message and task:failureText(result.message)
    task:leave()
    if text then unaskedMessage(text) end
    return true
end

--- How many tasks are on their way, and how many are ready and unopened.
function BackgroundTasks.counts()
    local running, ready = 0, 0
    for _idx, task in ipairs(tasks) do
        if task.state == "ready" then ready = ready + 1 else running = running + 1 end
    end
    return running, ready
end

--- Whether the list holds anything (the panels show its row only then).
function BackgroundTasks.any()
    return #tasks > 0
end

--- The list's name on a panel's row, with how many tasks it holds.
function BackgroundTasks.label()
    return T(_("Background tasks (%1)"), #tasks)
end

-- What can be done with a task, the first being its row's button
local ACTS = {
    ready = { "view", "remove" },
    -- stopped by a sleep. A waiting task is sent again by itself when Wi-Fi
    -- is back, but KOReader turns Wi-Fi on after a sleep only where its own
    -- setting says so: Resume brings it up at the reader's word.
    paused = { "resume", "stop" },
    waiting = { "resume", "stop" },
    running = { "stop" },
}
local function actText(act, task)
    if act == "view" then return task and task.view_text or _("View") end
    if act == "stop" then return _("Stop") end
    if act == "resume" then return _("Resume") end
    return _("Remove from the list")
end

-- A row's words: the kind and the subject. A task a sleep stopped says so in
-- the kind's place, and its subject gets the room that is left: words added
-- after the subject made the row wider than its place, and KOReader drew it
-- smaller than the rows around it. A kind that speaks in the action's name
-- shares the room between the name and the subject, and a stopped task of
-- such a kind is named by its action.
local function rowText(task)
    local spec = KINDS[task.kind]
    local name = task:shortName()
    local lead
    if task.unanswered then
        lead = _("No answer: %1")
    elseif task.state == "paused" or (task.state == "waiting" and resumeOnly(task)) then
        lead = _("Stopped by sleep: %1")
    elseif task.state == "waiting" then
        lead = _("Waiting for Wi-Fi: %1")
    end
    if not lead then
        local room = BackgroundTasks.ROW_TITLE_BYTES
        -- (the name and its colon take the place of the other kinds' own
        -- word, which is seven to nine bytes with its colon)
        if name then room = math.max(8, room + 7 - #name) end
        return spec.row(task:shortTitle(room), name)
    end
    local own = name and 8 or #spec.row("")
    local room = math.max(8, BackgroundTasks.ROW_TITLE_BYTES + own - #T(lead, ""))
    return T(lead, name and cut(name, room) or task:shortTitle(room))
end

--- The list as data, oldest first: { task, text, state, acts = { ids }, verb
--- = the row's button }.
function BackgroundTasks.rows()
    local out = {}
    for _idx, task in ipairs(tasks) do
        local acts = ACTS[task.state] or {}
        out[#out + 1] = {
            task = task, text = rowText(task), state = task.state,
            acts = acts, verb = actText(acts[1], task),
        }
    end
    return out
end

-- What a task's page says under its subject
local function stateLine(task)
    local minutes = math.floor(math.max(0, os.time() - task.started) / 60)
    if task.unanswered then
        return _("No answer came. What you typed is in the chat's reply box.")
    end
    if task.state == "ready" then return _("Ready.") end
    if task.state == "paused" or (task.state == "waiting" and resumeOnly(task)) then
        return _("Stopped by the device's sleep more than once. Resume sends it again.")
    end
    if task.state == "waiting" then
        return _("Stopped by the device's sleep. It is sent again when Wi-Fi is back. Resume connects and sends it now.")
    end
    local phase = type(task.phase) == "string" and task.phase:match("%S") and task.phase or nil
    local since = minutes < 1 and _("Started less than a minute ago.")
        or T(_("Started %1 min ago."), minutes)
    return phase and (phase .. "\n" .. since) or since
end

local function closeList()
    if list_dialog then
        require("ui/uimanager"):close(list_dialog)
        list_dialog = nil
    end
end

local function runAct(task, act)
    local UIManager = require("ui/uimanager")
    if not task:listed() then return end
    if act == "view" then
        task:open()
    elseif act == "remove" then
        -- (a saved result stays where it is saved. A chat that is not saved
        -- goes without a question, as it does when its window is closed)
        task:leave()
    elseif act == "resume" then
        -- the row may have stood for hours, and Wi-Fi may still be off
        -- after the sleep: the network first
        require("ui/network/manager"):runWhenConnected(function()
            if (task.state ~= "paused" and task.state ~= "waiting") or not task.wake then return end
            -- a run with an engine of its own says itself where it stands
            -- once it was woken (it may have reasons not to go on)
            if not task.own_engine then
                task.state = "running"
                refreshList()
            end
            local ok, err = pcall(task.wake)
            if not ok then logger.warn("KOAssistant: resuming a background task:", err) end
        end)
    elseif act == "stop" then
        -- a stopped run is paid work thrown away: asked first
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = KINDS[task.kind].stop(task:shortTitle(), task.name),
            ok_text = _("Stop"),
            ok_callback = function()
                if not task:listed() or task.state == "ready" then return end
                local stop = task.stop
                if stop then
                    local ok, err = pcall(stop)
                    if not ok then logger.warn("KOAssistant: stopping a background task:", err) end
                end
                -- (the stopped request's own end may have settled it; a run a
                -- sleep stopped before has no request left to say anything)
                if not task:listed() or task.state == "ready" then return end
                if task.back then task:noAnswer() else task:leave() end
            end,
        })
    end
end

local function closeTaskPage()
    if task_dialog then
        require("ui/uimanager"):close(task_dialog)
        task_dialog, task_shown = nil, nil
    end
end

-- A task's own page: its whole subject, where it stands, what can be done.
-- A tap outside goes back to the list.
local function showTask(task)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    closeTaskPage()
    local row = {}
    for _idx, act in ipairs(ACTS[task.state] or {}) do
        row[#row + 1] = {
            text = actText(act, task),
            callback = function()
                closeTaskPage()
                runAct(task, act)
            end,
        }
    end
    task_dialog = ButtonDialog:new{
        title = KINDS[task.kind].row(task:shortTitle(4 * BackgroundTasks.TITLE_BYTES), task.name)
            .. "\n\n" .. stateLine(task),
        buttons = { row },
        tap_close_callback = function()
            task_dialog, task_shown = nil, nil
            BackgroundTasks.show()
        end,
    }
    task_shown = task
    UIManager:show(task_dialog)
end

--- Show the list: a row for each task (its name: a tap shows its page; its
--- button: Stop, Resume or View), then, under the double line, how the reader
--- is told. Rows close the list first, then run.
function BackgroundTasks.show()
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local Screen = require("device").screen
    closeList()
    if #tasks == 0 then
        UIManager:show(require("ui/widget/infomessage"):new{
            text = _("Nothing is running in the background."), timeout = 3,
        })
        return
    end
    local verb_width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9 * 0.26)
    local buttons = {}
    local ready = 0
    for _idx, row in ipairs(BackgroundTasks.rows()) do
        local task = row.task
        if row.state == "ready" then ready = ready + 1 end
        buttons[#buttons + 1] = {
            {
                text = row.text,
                align = "left",
                font_bold = false,
                callback = function()
                    closeList()
                    -- a run with a window of its own shows that window
                    if task.page then task.page() else showTask(task) end
                end,
            },
            {
                text = row.verb,
                width = verb_width,
                callback = function()
                    closeList()
                    runAct(task, row.acts[1])
                end,
            },
        }
    end
    if ready > 0 then
        buttons[#buttons + 1] = { {
            text = _("Remove finished from the list"),
            callback = function()
                closeList()
                local finished = {}
                for _idx, task in ipairs(tasks) do
                    if task.state == "ready" then finished[#finished + 1] = task end
                end
                for _idx, task in ipairs(finished) do task:leave() end
                -- what is still on its way stays in view
                if #tasks > 0 then BackgroundTasks.show() end
            end,
        } }
    end
    -- the double line: one-off rows above it, the setting below
    buttons[#buttons + 1] = {}
    local shown = {}
    for _idx, task in ipairs(tasks) do
        if not shown[task.kind] then
            shown[task.kind] = true
            local kind = task.kind
            buttons[#buttons + 1] = { {
                text = KINDS[kind].dial(wayShort(BackgroundTasks.way(kind))),
                font_bold = false,
                callback = function()
                    closeList()
                    BackgroundTasks.showWays(kind, function() BackgroundTasks.show() end)
                end,
            } }
        end
    end
    list_dialog = ButtonDialog:new{
        title = _("Background tasks"),
        buttons = buttons,
        tap_close_callback = function() list_dialog = nil end,
    }
    UIManager:show(list_dialog)
end

-- A run on its way keeps the device awake. One that waits (for the connection,
-- for the reader's Resume) or is ready does not.
local awake
local function keepAwake()
    local running = false
    for _idx, task in ipairs(tasks) do
        if task.state == "running" then running = true end
    end
    if running and not awake then
        awake = require("koassistant.core.keep_awake").hold()
    elseif awake and not running then
        awake()
        awake = nil
    end
end

-- What is on screen follows a change (a task that finished, failed, left or
-- was stopped by a sleep): a task's page is built again for where the task
-- stands now and closes with a task that left, and so does the list
refreshList = function()
    keepAwake()
    if task_dialog then
        local task = task_shown
        closeTaskPage()
        if task and task:listed() then showTask(task) end
        return
    end
    if not list_dialog then return end
    if #tasks == 0 then
        closeList()
        return
    end
    BackgroundTasks.show()
end

-- ---------------------------------------------------------------------------
-- A device that sleeps
-- ---------------------------------------------------------------------------

--- The device is about to sleep. Where KOReader turns Wi-Fi off for the
--- sleep (Device:hasWifiManager, as the X-Ray's checkpoints read it), a
--- request on the wire can never complete: each running task stops what it
--- has there and waits for onNetworkConnected. Elsewhere nothing changes.
function BackgroundTasks.onSuspend()
    if #tasks == 0 then return end
    if not require("device"):hasWifiManager() then return end
    if reconnect_fire then
        -- a send still waiting out its delay would go into this sleep's
        -- dead radio: its tasks keep waiting for the next reconnect
        require("ui/uimanager"):unschedule(reconnect_fire)
        reconnect_fire = nil
    end
    local changed = false
    for _idx, task in ipairs(tasks) do
        if task.state == "running" and task.sleep then
            local ok, stopped = pcall(task.sleep)
            if not ok then
                logger.warn("KOAssistant: stopping a background task for sleep:", stopped)
            elseif stopped then
                task.sleeps = task.sleeps + 1
                task.state = "waiting"
                changed = true
            end
        end
    end
    if changed then
        logger.dbg("KOAssistant: device sleeping, background tasks stopped until the network is back")
        refreshList()
    end
end

--- Wi-Fi is back: what the sleep stopped is sent again, a few seconds later
--- and only with the radio on. A task the sleep stopped MAX_SLEEP_STOPS times
--- (`resumeOnly`) is not sent again by itself: its row offers Resume, and the
--- reader is told.
--- A run with an engine of its own is left to that engine here as well.
function BackgroundTasks.onNetworkConnected()
    local waiting = false
    for _idx, task in ipairs(tasks) do
        if task.state == "waiting" and not task.own_engine then waiting = true end
    end
    if not waiting then return end
    local UIManager = require("ui/uimanager")
    if reconnect_fire then UIManager:unschedule(reconnect_fire) end
    local fire
    fire = function()
        if reconnect_fire == fire then reconnect_fire = nil end
        -- (on and connected: a radio that is on alone would bring up KOReader's
        -- question about Wi-Fi over the page, and a "no" there ends nothing)
        local NetworkMgr = require("ui/network/manager")
        if not (NetworkMgr:isWifiOn() and NetworkMgr:isConnected()) then return end
        local due, said = {}, {}
        for _idx, task in ipairs(tasks) do
            if task.state == "waiting" and not task.own_engine then due[#due + 1] = task end
        end
        for _idx, task in ipairs(due) do
            if resumeOnly(task) or not task.wake then
                task.state = "paused"
                said[#said + 1] = KINDS[task.kind].paused(task:shortTitle(), task.name)
            else
                task.state = "running"
                logger.dbg("KOAssistant: network back, a background task is sent again")
                local ok, err = pcall(task.wake)
                if not ok then logger.warn("KOAssistant: sending a background task again:", err) end
            end
        end
        -- the list first, the messages over it
        refreshList()
        for _idx, text in ipairs(said) do unaskedMessage(text) end
    end
    reconnect_fire = fire
    UIManager:scheduleIn(BackgroundTasks.RECONNECT_DELAY, fire)
end

--- For tests: an empty list.
function BackgroundTasks._reset()
    tasks = {}
    keepAwake()
    list_dialog = nil
    task_dialog, task_shown = nil, nil
    reconnect_fire = nil
end

return BackgroundTasks
