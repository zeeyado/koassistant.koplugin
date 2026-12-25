--[[
Walks the editors of an action (tests/unit/test_action_editor.lua): opens one,
taps every button of its settings screen, every row of every picker behind
them, and writes down what is on the screen after each step and what a Save
stores. Each path starts in a world of its own, so a path never sees what an
earlier one picked.

    local Walk = require("editor_walk")
    local walk = Walk.new(ui, { custom = {...}, overrides = {...}, features = {...} })
    walk:open("quick", "Margin Notes")      -- the settings screen is on top
    walk:act("tap:Web: Global")
    walk:screen()                           -- the whole stack, as text
    walk:each("quick", "Margin Notes", "list", function(path, w) ... end)

`ui` is an installed ui_recorder with KOReader's number picker among its
widgets: Recorder.install({ "ui/widget/spinwidget" }).

A step ("act") is `tap:<button text>`, `hold:<button text>`, `outside` (a tap
beside the dialog), `type:<text>` (into an input dialog), or for KOReader's
number picker `spin:<value>`, `spin:extra` and `spin:cancel`.
]]

local Walk = {}
Walk.__index = Walk

-- What a message shows for a while and what never takes the next tap
local PASSING = { ["ui/widget/infomessage"] = true, ["ui/widget/notification"] = true }

local function deep(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deep(x) end
    return out
end
Walk.deep = deep

--- Every difference between two values, as "field: was -> is", sorted.
function Walk.diff(was, is, prefix, out)
    out, prefix = out or {}, prefix or ""
    local keys = {}
    for k in pairs(type(was) == "table" and was or {}) do keys[k] = true end
    for k in pairs(type(is) == "table" and is or {}) do keys[k] = true end
    for k in pairs(keys) do
        local a, b
        if type(was) == "table" then a = was[k] end
        if type(is) == "table" then b = is[k] end
        if type(a) == "table" or type(b) == "table" then
            if type(a) ~= "table" then out[#out + 1] = prefix .. tostring(k) .. ": " .. tostring(a) .. " -> {}" end
            if type(b) ~= "table" then out[#out + 1] = prefix .. tostring(k) .. ": {} -> " .. tostring(b) end
            Walk.diff(type(a) == "table" and a or {}, type(b) == "table" and b or {}, prefix .. tostring(k) .. ".", out)
        elseif a ~= b then
            out[#out + 1] = string.format("%s%s: %s -> %s", prefix, tostring(k), tostring(a), tostring(b))
        end
    end
    if prefix == "" then table.sort(out) end
    return out
end

local function rowsOf(w)
    local rows = type(w.buttons) == "table" and w.buttons or w.buttons_table
    return type(rows) == "table" and rows or {}
end

--- The buttons of a dialog, in the order they stand.
function Walk.buttons(w)
    local out = {}
    for _idx, row in ipairs(rowsOf(w or {})) do
        for _j, b in ipairs(row) do out[#out + 1] = b end
    end
    return out
end

-- One window as text: all a reader sees of it, and nothing of how it is made
local function windowText(w)
    local kind = tostring(w._widget or "?"):match("([^/]+)$")
    local out = { "[" .. kind .. "]" }
    for _idx, name in ipairs({ "title", "title_text", "info_text", "text", "input", "input_hint",
            "description", "input_type", "extra_text", "value", "value_index", "value_min", "value_max",
            "value_step", "default_value", "timeout", "width_factor" }) do
        if w[name] ~= nil then out[#out + 1] = "  " .. name .. " = " .. tostring(w[name]) end
    end
    for _idx, name in ipairs({ "fullscreen", "allow_newline", "ok_always_enabled" }) do
        if w[name] then out[#out + 1] = "  " .. name end
    end
    if type(w.value_table) == "table" then out[#out + 1] = "  values = " .. table.concat(w.value_table, " ") end
    for _idx, row in ipairs(rowsOf(w)) do
        local cells = {}
        for _j, b in ipairs(row) do
            cells[#cells + 1] = tostring(b.text) .. (b.enabled == false and " {off}" or "")
                .. (b.hold_callback and " {hold}" or "") .. (b.id and " {" .. b.id .. "}" or "")
        end
        out[#out + 1] = "  | " .. table.concat(cells, " | ") .. " |"
    end
    return table.concat(out, "\n")
end
Walk.windowText = windowText

-- ------------------------------------------------------------------ the world
--- @param ui table the installed recorder (ui_recorder), with KOReader's
---   number picker among its widgets
--- @param spec table { custom = stored own actions, overrides = a built-in's stored
---   edits, features = settings, keys = { [provider] = true } or nil (no key at all) }
function Walk.new(ui, spec)
    local self = setmetatable({ ui = ui, spec = spec or {}, said = {} }, Walk)
    self.Manager = require("koassistant.ui.prompts_manager")
    self.Service = require("koassistant.prompts.action_service")
    self.Actions = require("koassistant.prompts.actions")
    self:reset()
    return self
end

--- A world as it stands before the reader touches anything.
function Walk:reset()
    local ui, spec = self.ui, self.spec
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
    self.said = {}
    local data = {
        custom_actions = deep(spec.custom or {}),
        builtin_action_overrides = deep(spec.overrides or {}),
        features = deep(spec.features or {}),
    }
    self.data = data
    local settings = {
        readSetting = function(_s, k) return data[k] end,
        saveSetting = function(_s, k, v) data[k] = v end,
        delSetting = function(_s, k) data[k] = nil end,
        flush = function() end,
    }
    self.service = self.Service:new(settings)
    self.service:init()
    self.service:storedUserActions()
    local keys = spec.keys
    local plugin = {
        settings = settings,
        action_service = self.service,
        getCustomProviders = function() return data.features.custom_providers or {} end,
        getCustomModels = function(_p, id) return (data.features.custom_models or {})[id] or {} end,
        hasAnyRealApiKey = function() return keys ~= nil end,
        isProviderConfigured = function(_p, id, cfg)
            return (keys and keys[id]) == true or (type(cfg) == "table" and cfg.api_key_required == false)
        end,
    }
    plugin.getCustomProvider = function(_p, id)
        for _idx, cp in ipairs(plugin.getCustomProviders()) do
            if cp.id == id then return cp end
        end
        return nil
    end
    plugin.getProviderDisplayName = function(p, id)
        local own = p.getCustomProvider(p, id)
        return own and own.name or "<" .. tostring(id) .. ">"
    end
    self.plugin = plugin
    local pm = self.Manager:new(plugin)
    -- the list window is KOReader's Menu: said, not shown
    pm.show = function() self.said[#self.said + 1] = "the list opens again" end
    pm.refreshMenu = function() self.said[#self.said + 1] = "the list is drawn again" end
    self.pm = pm
end

-- ------------------------------------------------------------------ opening
--- The action by its name (an own action) or id (a built-in), from one of the
--- two doors: the manager's list ("list") or the service, as a long press on
--- the action's button hands it on ("hold").
function Walk:action(which, door)
    local function isIt(p) return p.id == which or (p.text == which and p.source == "ui") end
    if door == "list" then
        self.pm:loadPrompts()
        for _idx, p in ipairs(self.pm.prompts) do
            if isIt(p) then return p end
        end
    else
        for _idx, context in ipairs({ "highlight", "book", "library", "general" }) do
            for _j, p in ipairs(self.service:getAllPrompts(context, true)) do
                if isIt(p) then return p end
            end
        end
        -- one of the picture menu alone is in no list
        local found = self.service:getAction(nil, which)
        if found then return found end
    end
    error("no action " .. tostring(which) .. " at the door " .. tostring(door))
end

--- The action an editor was opened on, as it is now (nil: a new one, not saved).
function Walk:again(door)
    return self.id and self:action(self.id, door or self.door)
end

--- Opens an editor at its settings screen.
--- @param editor string "quick" | "wizard" | "builtin" | "new" (a new action)
function Walk:open(editor, which, door)
    self.editor, self.which, self.door, self.id, self.opened = editor, which, door or "list", nil, nil
    self.before = { stored = deep({ self.data.custom_actions, self.data.builtin_action_overrides }) }
    if editor == "new" then
        self.pm:showPromptEditor(nil)
        self:act("type:Fresh")
        self:act("tap:Context: Not set")
        self:act("tap:○ " .. which)
        self:act("type:Fresh")
        self:act("tap:Next →")
        self:act("type:Say hello.")
        self:act("tap:Next →")
        return self
    end
    local action = self:action(which, self.door)
    self.id, self.opened = action.id, action
    self.before.shipped = deep(self.Actions.getById(action.id) or {})
    self.before.opened = deep(action)
    if editor == "quick" then
        self.pm:showCustomQuickSettings(action)
    elseif editor == "wizard" then
        self.pm:showPromptEditor(action)
        self:act("tap:Next →")
        self:act("tap:Next →")
    elseif editor == "builtin" then
        self.pm:showBuiltinSettingsEditor(action)
    else
        error("no such editor: " .. tostring(editor))
    end
    return self
end

-- ------------------------------------------------------------------ one step
-- messages do not take the next tap: they are said and gone
function Walk:_passMessages()
    local ui = self.ui
    for i = #ui.stack, 1, -1 do
        if PASSING[ui.stack[i]._widget] then
            table.insert(self.said, 1 + (self._said_before or #self.said), windowText(ui.stack[i]))
            table.remove(ui.stack, i)
        end
    end
end

function Walk:top() return self.ui:top() end

function Walk:act(step)
    local kind, what = step:match("^(%a+):?(.*)$")
    local w = self:top()
    if not w then error("nothing is open for the step " .. step) end
    self._said_before = #self.said
    if kind == "tap" then
        self.ui:tap(what)
    elseif kind == "hold" then
        local found
        for _idx, b in ipairs(Walk.buttons(w)) do
            if b.text == what then found = b end
        end
        assert(found and found.hold_callback, "no long press on " .. what)
        found.hold_callback()
    elseif kind == "outside" then
        if w.close_callback and not w.tap_close_callback then
            self.ui.UIManager:close(w)
            w.close_callback()
        else
            self.ui:tapOutside()
        end
    elseif kind == "type" then
        self.ui:type(what)
    elseif kind == "spin" then
        -- KOReader's SpinWidget: a button runs its callback, then the window
        -- closes, and with it its close_callback
        if what == "extra" then
            w.extra_callback()
        elseif what ~= "cancel" then
            w.value = tonumber(what)
            w.callback(w)
        end
        self.ui.UIManager:close(w)
        if w.close_callback then w.close_callback() end
    else
        error("no such step: " .. step)
    end
    self:_passMessages()
end

--- All that is on the screen, the lowest window first, and what was said.
function Walk:screen()
    local out = {}
    for _idx, w in ipairs(self.ui.stack) do out[#out + 1] = windowText(w) end
    if #out == 0 then out[1] = "(nothing is open)" end
    for _idx, s in ipairs(self.said) do out[#out + 1] = "said: " .. s end
    return table.concat(out, "\n")
end

--- Whether the settings screen of an editor is on top.
function Walk:atSettings()
    local w = self:top()
    if not w then return false end
    local save, provider
    for _idx, b in ipairs(Walk.buttons(w)) do
        if b.text == "Save" or b.text == "Create" then save = b.text end
        if tostring(b.text):find("^Provider: ") then provider = true end
    end
    return provider and save or false
end

--- What the settings hold of the actions now, against what they held when the
--- editor was opened.
function Walk:storedDiff()
    return Walk.diff(self.before.stored, { self.data.custom_actions, self.data.builtin_action_overrides })
end

--- What an editor changed in the action it was opened on, or in the action as
--- it ships: always nothing, a Save writes a record and never into these.
function Walk:touched()
    local out = {}
    if self.opened then
        for _idx, d in ipairs(Walk.diff(self.before.opened, self.opened)) do out[#out + 1] = "the action's " .. d end
        for _idx, d in ipairs(Walk.diff(self.before.shipped, self.Actions.getById(self.id) or {})) do
            out[#out + 1] = "the shipped " .. d
        end
    end
    return out
end

--- The rows of the window on top, as text, without its title and its foot.
function Walk:rows()
    local out = {}
    for _idx, b in ipairs(Walk.buttons(self:top())) do out[#out + 1] = tostring(b.text) end
    return table.concat(out, " | ")
end

-- ------------------------------------------------------------------ all paths
-- The steps a window offers. A list's rows are all walked; a number picker is
-- set, cleared and left; a text box is filled, left empty and left.
local function stepsOf(w)
    local out = {}
    if w._widget == "ui/widget/spinwidget" then
        out = { "spin:" .. tostring(w.value_table and w.value_table[4] or w.value_min or 1), "spin:cancel" }
        if w.extra_callback then out[#out + 1] = "spin:extra" end
        return out
    end
    local holds = 0
    for _idx, b in ipairs(Walk.buttons(w)) do
        if b.enabled ~= false then out[#out + 1] = "tap:" .. b.text end
        if b.hold_callback and holds == 0 then
            holds = 1
            out[#out + 1] = "hold:" .. b.text
        end
    end
    if w._widget == "ui/widget/buttondialog" then out[#out + 1] = "outside" end
    return out
end

-- The steps that leave the settings screen for good, or open what is walked
-- elsewhere: looked at once, never walked further
local LEAVES = { ["tap:Save"] = true, ["tap:Create"] = true, ["tap:Cancel"] = true, ["tap:← Back"] = true,
    ["tap:Full Editor"] = true, ["outside"] = true, ["tap:Help"] = true }

--- Every path through an editor: `fn(path, walk)` with the world as it stands
--- at that path's end. A path ends where the settings screen is on top again,
--- where nothing is open, or in a window it has been in before.
--- @param opts table|nil { pairs = true: after a box is ticked, every other box too }
function Walk:each(editor, which, door, fn, opts)
    opts = opts or {}
    local function replay(path)
        self:reset()
        self:open(editor, which, door)
        for _idx, step in ipairs(path) do self:act(step) end
    end
    local function explore(path, titles)
        replay(path)
        local w = self:top()
        local settled = w ~= nil and #path > 0 and self:atSettings()
        local steps = w and stepsOf(w) or {}
        -- (it may go on from here, save or open the editor again: every path
        -- below starts in a world of its own)
        fn(path, self)
        if not w then return end
        if settled and not (opts.pairs and #path == 1 and path[1]:find("[☐☑]")) then return end
        local title = tostring(w.title or w.title_text)
        local seen = titles[title]
        local typed = {}
        if w._widget == "ui/widget/inputdialog" then
            -- its buttons with the text as it stands, then with one typed in
            for _idx, step in ipairs(steps) do
                if step == "tap:OK" then typed[#typed + 1] = step end
            end
        end
        local below = {}
        for k in pairs(titles) do below[k] = true end
        below[title] = true
        for _idx, step in ipairs(steps) do
            local go = true
            if settled then
                go = step:find("[☐☑]") ~= nil
            elseif seen then
                go = step == "tap:Done" or step == "tap:Cancel"
            end
            if go then
                local next_path = {}
                for i, s in ipairs(path) do next_path[i] = s end
                next_path[#next_path + 1] = step
                if #path == 0 and LEAVES[step] then
                    replay(next_path)
                    fn(next_path, self)
                else
                    explore(next_path, below)
                end
            end
        end
        for _idx, step in ipairs(typed) do
            for _j, text in ipairs({ "typed by hand", "" }) do
                local next_path = {}
                for i, s in ipairs(path) do next_path[i] = s end
                next_path[#next_path + 1] = "type:" .. text
                next_path[#next_path + 1] = step
                explore(next_path, below)
            end
        end
    end
    explore({}, {})
end

return Walk
