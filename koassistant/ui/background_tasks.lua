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

The list lives as long as KOReader runs: a run does not outlive it, and a
finished result stays where its kind saves it (a picture in the gallery, an
X-Ray with its book).

@module koassistant.ui.background_tasks
]]

local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template

local BackgroundTasks = {}

--- How many runs may be on their way in the background at once. Each holds a
--- child process and, at its end, its result in memory, and an e-reader has
--- room for few. A run that waits in its own window is not counted.
BackgroundTasks.MAX_RUNNING = 2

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
        stop = function(title)
            return T(_("Stop building this X-Ray?\n\n%1\n\nWhat is already built is kept. The provider may still charge for the request on its way."), title)
        end,
        ways = function() return _("When an X-Ray is ready") end,
        dial = function(value) return T(_("X-Ray when ready: %1 ▾"), value) end,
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
    -- no comma or space left hanging before the dots
    return (head:gsub("[%s%p]+$", "")) .. "…"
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
function BackgroundTasks.failureText(kind, title, message)
    return KINDS[kind].failed(cut(title, BackgroundTasks.TITLE_BYTES), message)
end

-- ---------------------------------------------------------------------------
-- The button of a waiting window
-- ---------------------------------------------------------------------------

--- The Background button a waiting window shows beside Stop: a tap sends the
--- run away (the window's own on_background closes it and adds the task), a
--- hold shows the two ways the reader can be told, hanging from the button.
--- @param spec table { kind = a key of KINDS, on_background = function,
---   anchor = function(): the built button's dimen (optional) }
--- @return table a button for a ButtonTable row
function BackgroundTasks.button(spec)
    return {
        text = _("Background"),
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
function BackgroundTasks.hasRoom()
    local on_their_way = 0
    for _idx, task in ipairs(tasks) do
        if task.state ~= "ready" and not task.own_engine then on_their_way = on_their_way + 1 end
    end
    return on_their_way < BackgroundTasks.MAX_RUNNING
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
---     on its way, in place of the task's page (the run's own window) }
--- @return table|nil the task, or nil when there is no room (said to the
---   reader: the run stays in its window)
function BackgroundTasks.add(spec)
    if not KINDS[spec.kind] then
        logger.warn("KOAssistant: a background task of an unknown kind:", tostring(spec.kind))
        return nil
    end
    if not spec.own_engine and not BackgroundTasks.hasRoom() then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = T(_("%1 tasks are already running in the background, so this one stays in its window."),
                BackgroundTasks.MAX_RUNNING),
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
    toast(KINDS[self.kind].sent())
end

--- A run with an engine of its own says where it stands: "running", or
--- "waiting" (for the connection: its row offers Resume, which calls `wake`).
function Task:report(state)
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
    self.stop, self.sleep, self.wake, self.page = nil, nil, nil, nil
    refreshList()
end

--- The same for the task's own subject.
function Task:failureText(message)
    return BackgroundTasks.failureText(self.kind, self.title, message)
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
---   kept = function(): the result was not opened now (optional) }
function Task:ready(result)
    if not self:listed() then return end
    self.state = "ready"
    self.view, self.key, self.kept = result.view, result.key or self.key, result.kept
    self.stop, self.sleep, self.wake, self.page = nil, nil, nil, nil
    refreshList()
    local spec = KINDS[self.kind]
    if BackgroundTasks.way(self.kind) == "notify" then
        self:keep(spec.notice())
        return
    end
    local task = self
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new{
        text = spec.ready(self:shortTitle()),
        ok_text = _("View"),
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
local function actText(act)
    if act == "view" then return _("View") end
    if act == "stop" then return _("Stop") end
    if act == "resume" then return _("Resume") end
    return _("Remove from the list")
end

-- A row's words: the kind and the subject. A task a sleep stopped says so in
-- the kind's place, and its subject gets the room that is left: words added
-- after the subject made the row wider than its place, and KOReader drew it
-- smaller than the rows around it.
local function rowText(task)
    local spec = KINDS[task.kind]
    local lead
    if task.state == "waiting" then
        lead = _("Waiting for Wi-Fi: %1")
    elseif task.state == "paused" then
        lead = _("Stopped by sleep: %1")
    end
    if not lead then return spec.row(task:shortTitle(BackgroundTasks.ROW_TITLE_BYTES)) end
    local room = BackgroundTasks.ROW_TITLE_BYTES + #spec.row("") - #T(lead, "")
    return T(lead, task:shortTitle(math.max(8, room)))
end

--- The list as data, oldest first: { task, text, state, acts = { ids }, verb
--- = the row's button }.
function BackgroundTasks.rows()
    local out = {}
    for _idx, task in ipairs(tasks) do
        local acts = ACTS[task.state] or {}
        out[#out + 1] = {
            task = task, text = rowText(task), state = task.state,
            acts = acts, verb = actText(acts[1]),
        }
    end
    return out
end

-- What a task's page says under its subject
local function stateLine(task)
    local minutes = math.floor(math.max(0, os.time() - task.started) / 60)
    if task.state == "ready" then return _("Ready.") end
    if task.state == "waiting" then
        return _("Stopped by the device's sleep. It is sent again when Wi-Fi is back. Resume connects and sends it now.")
    end
    if task.state == "paused" then
        return _("Stopped by the device's sleep more than once. Resume sends it again.")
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
            text = KINDS[task.kind].stop(task:shortTitle()),
            ok_text = _("Stop"),
            ok_callback = function()
                if not task:listed() or task.state == "ready" then return end
                local stop = task.stop
                if stop then
                    local ok, err = pcall(stop)
                    if not ok then logger.warn("KOAssistant: stopping a background task:", err) end
                end
                if task:listed() then task:leave() end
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
            text = actText(act),
            callback = function()
                closeTaskPage()
                runAct(task, act)
            end,
        }
    end
    task_dialog = ButtonDialog:new{
        title = KINDS[task.kind].row(task:shortTitle(4 * BackgroundTasks.TITLE_BYTES)) .. "\n\n" .. stateLine(task),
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
                for i = #tasks, 1, -1 do
                    if tasks[i].state == "ready" then
                        tasks[i].state = "gone"
                        table.remove(tasks, i)
                    end
                end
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

-- What is on screen follows a change (a task that finished, failed, left or
-- was stopped by a sleep): a task's page is built again for where the task
-- stands now and closes with a task that left, and so does the list
refreshList = function()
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
--- is not sent again by itself: its row offers Resume, and the reader is told.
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
        if not require("ui/network/manager"):isWifiOn() then return end
        local due, said = {}, {}
        for _idx, task in ipairs(tasks) do
            if task.state == "waiting" and not task.own_engine then due[#due + 1] = task end
        end
        for _idx, task in ipairs(due) do
            if task.sleeps >= BackgroundTasks.MAX_SLEEP_STOPS or not task.wake then
                task.state = "paused"
                said[#said + 1] = KINDS[task.kind].paused(task:shortTitle())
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
    list_dialog = nil
    task_dialog, task_shown = nil, nil
    reconnect_fire = nil
end

return BackgroundTasks
