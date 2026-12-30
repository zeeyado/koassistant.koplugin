--[[
Walks an action's page (tests/unit/test_action_editor.lua): opens it, taps
every row, every button of every window behind them, and says what is on the
screen after each step and what was stored. Each path starts in a world of its
own, so a path never sees what an earlier one picked.

    local Walk = require("editor_walk")
    local ui = Walk.start()                 -- before anything of the plugin's is loaded
    local walk = Walk.new(ui, { custom = {...}, overrides = {...}, features = {...} })
    walk:open("Margin Notes")               -- its page is on top
    walk:act("row:web")                     -- a row, by its id
    walk:act("tap:Never")                   -- a button; its ● ○ ☑ ☐ and what stands
                                            -- in brackets behind it can be left out
    walk:value("web")                       -- what the row says now, and whether in grey
    walk:screen()                           -- the whole stack, as text
    walk:each("Margin Notes", "list", function(path, w) ... end)
    Walk.done()                             -- what it stood in for goes back

A step ("act") is `row:<id>`, `menu` (the page's ☰), `close` (its X, and Back),
`tap:<button>`, `hold:<button>`, `outside` (a tap beside a dialog),
`type:<text>` (into an input dialog), or for KOReader's number picker
`spin:<value>`, `spin:extra`, `spin:option` and `spin:cancel`.
]]

local Walk = {}
Walk.__index = Walk

local PAGE, MIME = "ui/widget/menu", "mime"
local PLUGIN_DIR = debug.getinfo(1, "S").source:match("@?(.*)/tests/lib/[^/]+$") or "."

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
    if w and w.ok_callback then  -- (a ConfirmBox)
        out[#out + 1] = { text = w.ok_text or "OK", callback = w.ok_callback }
        out[#out + 1] = { text = w.cancel_text or "Cancel", callback = w.cancel_callback or function() end }
    end
    return out
end

local function isPage(w) return w ~= nil and w._widget == PAGE end

-- One window as text: all a reader sees of it, and nothing of how it is made
local function windowText(w)
    local kind = tostring(w._widget or "?"):match("([^/]+)$")
    local out = { "[" .. kind .. "]" }
    for _idx, name in ipairs({ "title", "subtitle", "described", "title_text", "info_text", "text", "input", "input_hint",
            "description", "input_type", "extra_text", "value", "value_index", "value_min", "value_max",
            "value_step", "default_value", "timeout", "width_factor" }) do
        if w[name] ~= nil then out[#out + 1] = "  " .. name .. " = " .. tostring(w[name]) end
    end
    for _idx, name in ipairs({ "fullscreen", "allow_newline", "ok_always_enabled" }) do
        if w[name] then out[#out + 1] = "  " .. name end
    end
    if type(w.value_table) == "table" then out[#out + 1] = "  values = " .. table.concat(w.value_table, " ") end
    for _idx, item in ipairs(isPage(w) and w.item_table or {}) do
        local row = item.row or {}
        out[#out + 1] = "  | " .. item.text .. (row.value and "  =  " .. row.value or "") .. (row.grey and " {grey}" or "")
    end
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

-- ------------------------------------------------------------------ what it stands in for
local replaced = {}
local stood_in  -- KOReader's list has its stand-ins
local function replace(module, field, new)
    replaced[#replaced + 1] = { module, field, rawget(module, field) }
    module[field] = new
end
--- A stand-in for a function of a module, for this file of tests: `Walk.done`
--- puts back what was there.
Walk.replace = replace

-- What this file of tests found: one Lua process runs them all
local found

--- What a file of tests begins with, before it loads anything of the plugin's:
--- the plugin's modules that earlier files loaded are set aside (they hold
--- those files' widgets), KOReader's list and its base64 are stand-ins, and
--- every window is recorded.
--- @return table the installed ui_recorder
function Walk.start()
    found = { modules = {}, page = package.loaded[PAGE], mime = package.loaded[MIME] }
    for name, mod in pairs(package.loaded) do
        if name:find("^koassistant%.") then found.modules[name] = mod end
    end
    for name in pairs(found.modules) do package.loaded[name] = nil end
    local function as_told(_class, o) return o or {} end
    package.loaded[PAGE] = found.page or { new = as_told, extend = as_told }
    package.loaded[MIME] = found.mime or { b64 = function(s) return s end, unb64 = function(s) return s end }
    found.ui = require("ui_recorder").install({ PAGE, "ui/widget/spinwidget" })
    return found.ui
end

--- What it ends with: all of that as it was found.
function Walk.done()
    for i = #replaced, 1, -1 do
        local r = replaced[i]
        r[1][r[2]] = r[3]
    end
    replaced, stood_in = {}, nil
    found.ui:restore()
    for name in pairs(package.loaded) do
        if name:find("^koassistant%.") then package.loaded[name] = nil end
    end
    for name, mod in pairs(found.modules) do package.loaded[name] = mod end
    package.loaded[PAGE], package.loaded[MIME] = found.page, found.mime
end

-- KOReader's list and the paragraph over it need a screen: they keep what they are told
local function standIns()
    if stood_in then return end
    stood_in = true
    replace(package.loaded[PAGE], "switchItemTable", function(menu, title, items, _number, _match, subtitle)
        menu.title, menu.item_table, menu.subtitle = title, items, subtitle
    end)
    replace(require("koassistant.ui.full_page"), "describe", function(menu, text) menu.described = text end)
    -- (what is said once a window has been drawn again)
    replace(require("ui/uimanager"), "nextTick", function(_um, fn) fn() end)
end

-- The plugin's own functions behind the Minimal Popup's ticks, cut from main.lua
local function tickLists()
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local chunk = { "local Constants = ...\nlocal AskGPT = {}\n" }
    for _idx, name in ipairs({ "_actionListSet", "_tickableActions", "_toggleActionList" }) do
        local from = assert(src:find("\nfunction AskGPT:" .. name .. "(", 1, true), "main.lua has no " .. name)
        local _from, to = src:find("\nend\n", from, true)
        chunk[#chunk + 1] = src:sub(from, to)
    end
    chunk[#chunk + 1] = "\nreturn AskGPT"
    return assert(load(table.concat(chunk), "=main.lua (cut)"))(require("koassistant.core.constants"))
end

-- ------------------------------------------------------------------ the world
--- @param ui table the installed recorder (ui_recorder), with KOReader's list
---   and its number picker among its widgets
--- @param spec table { custom = stored own actions, overrides = a built-in's stored
---   edits, features = settings, keys = { [provider] = true } or nil (no key at all),
---   ui = the reader's side of the plugin (a book), or nil }
function Walk.new(ui, spec)
    local self = setmetatable({ ui = ui, spec = spec or {}, said = {} }, Walk)
    standIns()
    self.Manager = require("koassistant.ui.prompts_manager")
    self.Service = require("koassistant.prompts.action_service")
    self.Actions = require("koassistant.prompts.actions")
    self.Editor = require("koassistant.ui.action_editor")
    self.lists = tickLists()
    -- What a list of models asks, and what the long press on one does: the plugin's own
    found.models = found.models or require("provider_plugin").methods()
    setmetatable(self.lists, { __index = found.models })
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
    for k, v in pairs(spec.settings or {}) do data[k] = deep(v) end
    self.data = data
    local settings = {
        readSetting = function(_s, k) return data[k] end,
        saveSetting = function(_s, k, v) data[k] = v end,
        delSetting = function(_s, k) data[k] = nil end,
        flush = function() end,
    }
    self.service = self.Service:new(settings)
    self.service:init()
    -- what every start does: an action stored before ids were kept gets its id
    self.service:storedUserActions()
    local keys = spec.keys
    local plugin = setmetatable({
        settings = settings,
        action_service = self.service,
        ui = spec.ui,
        updateConfigFromSettings = function() end,
        getCurrentProvider = function() return data.features.provider or "anthropic" end,
        getCurrentModel = function() return data.features.model or "claude-sonnet-5-6" end,
        getCustomProviders = function() return data.features.custom_providers or {} end,
        getCustomModels = function(_p, id) return (data.features.custom_models or {})[id] or {} end,
        hasAnyRealApiKey = function() return keys ~= nil end,
        isProviderConfigured = function(p, id, cfg)
            cfg = cfg or p:getCustomProvider(id)
            return (keys and keys[id]) == true or (type(cfg) == "table" and cfg.api_key_required == false)
        end,
        onKOAssistantAISettings = function() self.said[#self.said + 1] = "Quick Settings opens" end,
        onKOAssistantSettings = function(_p, id) self.said[#self.said + 1] = "the settings of " .. tostring(id) .. " open" end,
        showFeaturePanel = function(_p, screen) self.said[#self.said + 1] = "the panel of " .. screen .. " opens" end,
        testModel = function(_p, provider, model) self.said[#self.said + 1] = "a test of " .. provider .. " " .. model end,
    }, { __index = self.lists })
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
    -- the list below is KOReader's Menu: said, not shown
    pm.refreshMenu = function() self.said[#self.said + 1] = "the list is drawn again" end
    self.pm = pm
end

-- ------------------------------------------------------------------ opening
--- The action by its name (an own action) or id (a built-in), as one of the two
--- doors has it: the manager's list ("list") or the service, as a long press on
--- the action's button hands it on ("hold").
function Walk:action(which, door)
    local function isIt(p) return p.id == which or (p.text == which and p.source ~= "builtin") end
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

--- Taps "+ Add Action" in Manage Actions.
function Walk:addAction()
    self.pm:loadPrompts()
    for _idx, item in ipairs(self.pm:_buildActionManagerItems()) do
        if item.text == "+ Add Action" then item.callback() end
    end
end

--- Opens an action's page, as the reader does.
--- @param which string its name, or a built-in's id; for the door "new" what the
---   new action works on, in the page's words
--- @param door string "list" (a long press in Manage Actions, the default), "hold"
---   (Edit… in the long press on its button) or "new" (+ Add Action)
function Walk:open(which, door)
    door = door or "list"
    self.which, self.door, self.id, self.opened = which, door, nil, nil
    self.before = { stored = deep(self:stored()) }
    if door == "new" then
        self:addAction()
        self:act("tap:Works on: Selected text ▾")
        self:act("tap:" .. which)
        self:act("type:Fresh")
        self:act("tap:Prompt →")
        self:act("type:Say hello.")
        self:act("tap:Create")
        self.id = self.data.custom_actions[#self.data.custom_actions].id
        return self
    end
    local action = self:action(which, door)
    self.id, self.opened = action.id, action
    self.before.shipped = deep(self.Actions.getById(action.id) or {})
    self.before.opened = deep(action)
    if door == "list" and not action.picture_only then
        for _idx, item in ipairs(self.pm:_buildActionManagerItems()) do
            if item.prompt == action then item.hold_callback() end
        end
    else
        require("koassistant.ui.action_hold").edit(self.plugin, action, function(changed)
            if changed then self.said[#self.said + 1] = "the menu below is built again" end
        end)
    end
    assert(isPage(self:top()), "the page is open")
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

--- The page, wherever it is under the windows over it.
function Walk:page()
    for i = #self.ui.stack, 1, -1 do
        if isPage(self.ui.stack[i]) then return self.ui.stack[i] end
    end
end

--- A row of the page by its id, or nil.
function Walk:row(id)
    for _idx, item in ipairs((self:page() or {}).item_table or {}) do
        if item.row and item.row.id == id then return item.row, item end
    end
end

--- What a row says, and whether in grey.
function Walk:value(id)
    local row = self:row(id)
    assert(row, "the page has no row " .. id)
    return row.value, row.grey == true
end

--- A button's words without its mark, and without what stands in brackets behind
function Walk.bare(text)
    text = tostring(text)
    for _idx, mark in ipairs({ "● ", "○ ", "☑ ", "☐ " }) do
        if text:sub(1, #mark) == mark then text = text:sub(#mark + 1) end
    end
    return text, text:match("^(.*) %b()$") or text
end

local bare = Walk.bare

--- The button a reader means by these words: the whole text, or without its
--- mark, or without the note behind it.
function Walk:button(words)
    local buttons = Walk.buttons(self:top())
    for _idx, b in ipairs(buttons) do if b.text == words then return b end end
    for _idx, b in ipairs(buttons) do if (bare(b.text)) == words then return b end end
    for _idx, b in ipairs(buttons) do if select(2, bare(b.text)) == words then return b end end
    return nil
end

--- The picked one in the list on top (its ●), without its mark; nil = none.
function Walk:picked()
    for _idx, b in ipairs(Walk.buttons(self:top())) do
        if tostring(b.text):find("^●") then return (bare(b.text)) end
    end
end

function Walk:act(step)
    local kind, what = step:match("^(%a+):?(.*)$")
    local w = self:top()
    if not w then error("nothing is open for the step " .. step) end
    self._said_before = #self.said
    if kind == "row" then
        assert(isPage(w), "the page is not on top for " .. step)
        local row, item = self:row(what)
        assert(row, "the page has no row " .. what)
        w.onMenuSelect(w, item)
    elseif kind == "menu" then
        w.onLeftButtonTap()
    elseif kind == "close" then
        -- KOReader's Menu:onCloseAllMenus
        self.ui.UIManager:close(w)
        w.close_callback()
    elseif kind == "tap" then
        local b = assert(self:button(what), "no button " .. what .. " in: " .. self:rows())
        assert(b.enabled ~= false, "the button is grey: " .. what)
        if w.ok_callback then self.ui.UIManager:close(w) end  -- (a ConfirmBox closes itself)
        b.callback()
    elseif kind == "hold" then
        local b = self:button(what)
        assert(b and b.hold_callback, "no long press on " .. what)
        b.hold_callback()
    elseif kind == "outside" then
        self.ui:tapOutside()
    elseif kind == "type" then
        self.ui:type(what)
    elseif kind == "spin" then
        -- KOReader's SpinWidget: a button runs its callback, then the window
        -- closes, and with it its close_callback
        if what == "extra" then
            w.extra_callback()
        elseif what == "option" then
            w.option_callback()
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

--- Several steps, one after the other.
function Walk:go(...)
    for _idx, step in ipairs({ ... }) do self:act(step) end
    return self
end

--- All that is on the screen, the lowest window first, and what was said.
function Walk:screen()
    local out = {}
    for _idx, w in ipairs(self.ui.stack) do out[#out + 1] = windowText(w) end
    if #out == 0 then out[1] = "(nothing is open)" end
    for _idx, s in ipairs(self.said) do out[#out + 1] = "said: " .. s end
    return table.concat(out, "\n")
end

--- Whether the page is on top.
function Walk:atPage() return isPage(self:top()) end

--- What the settings hold of the actions now.
function Walk:stored()
    local menus = {}
    for k, v in pairs(self.data) do
        if k ~= "custom_actions" and k ~= "builtin_action_overrides" then menus[k] = v end
    end
    return { self.data.custom_actions, self.data.builtin_action_overrides, menus }
end

--- What was stored since the page was opened.
function Walk:storedDiff()
    return Walk.diff(self.before.stored, self:stored())
end

--- What a page changed in the action it was opened on, or in the action as it
--- ships: always nothing, what is picked goes into a record and never into these.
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

--- The words of the buttons on top.
function Walk:rows()
    local out = {}
    for _idx, b in ipairs(Walk.buttons(self:top())) do out[#out + 1] = tostring(b.text) end
    return table.concat(out, " | ")
end

--- The same without their marks.
function Walk:names()
    local out = {}
    for _idx, b in ipairs(Walk.buttons(self:top())) do out[#out + 1] = (bare(b.text)) end
    return table.concat(out, " | ")
end

--- The page as text: its title, the lines under it and its rows.
function Walk:shown()
    return windowText(assert(self:page(), "the page is open"))
end

--- The ids of the page's rows, in their order.
function Walk:ids()
    local out = {}
    for _idx, item in ipairs(self:page().item_table) do out[#out + 1] = item.row.id end
    return table.concat(out, " ")
end

-- ------------------------------------------------------------------ all paths
-- The steps a window offers. A list's rows are all walked; a number picker is
-- set, cleared and left; a text box is filled, left empty and left.
local function stepsOf(w)
    local out = {}
    if isPage(w) then
        for _idx, item in ipairs(w.item_table) do
            if item.callback then out[#out + 1] = "row:" .. item.row.id end
        end
        out[#out + 1] = "menu"
        out[#out + 1] = "close"
        return out
    elseif w._widget == "ui/widget/spinwidget" then
        out = { "spin:" .. tostring(w.value_table and w.value_table[4] or w.value_min or 1), "spin:cancel" }
        if w.extra_callback then out[#out + 1] = "spin:extra" end
        if w.option_callback then out[#out + 1] = "spin:option" end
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

-- The steps that change nothing by themselves
local LEAVES = { ["tap:Cancel"] = true, ["tap:Close"] = true, ["outside"] = true, ["spin:cancel"] = true }

--- Every path through a page's windows: `fn(path, walk)` with the world as it
--- stands at that path's end, and in walk.last_step what the last step stored.
--- A path ends where the page is on top again, or another one, where nothing is
--- open, or in a window it has been in before.
function Walk:each(which, door, fn)
    local function replay(path)
        self:reset()
        self:open(which, door)
        self.last_step = {}
        for i, step in ipairs(path) do
            local before = i == #path and deep(self:stored())
            self:act(step)
            if before then self.last_step = Walk.diff(before, self:stored()) end
        end
    end
    local function explore(path, titles)
        replay(path)
        local w = self:top()
        local settled = #path > 0 and self:atPage()
        local steps = w and not settled and stepsOf(w) or {}
        local title = w and tostring(w.title or w.title_text or w.text)
        -- (it may go on from here or open the page again: every path below
        -- starts in a world of its own)
        fn(path, self)
        if not w or settled then return end
        -- (a question before something typed is dropped leads back into the box
        -- it was asked from: twice in the same window is enough)
        local seen, typed = titles[title], {}
        if (seen or 0) > 1 then return end
        -- (a model's own window, the long press in a list of them, is no part of the page:
        -- the ways out of it are walked here, the rest in test_provider_pages.lua)
        if self:button("Test Model") then seen = seen or 1 end
        if w._widget == "ui/widget/inputdialog" then
            -- its buttons with the text as it stands, then with one typed in
            for _idx, step in ipairs(steps) do
                if step ~= "tap:Cancel" and not step:find("^tap:Insert") then typed[#typed + 1] = step end
            end
        end
        local below = {}
        for k, times in pairs(titles) do below[k] = times end
        below[title] = (seen or 0) + 1
        local function follow(...)
            local next_path = {}
            for i, s in ipairs(path) do next_path[i] = s end
            for _idx, s in ipairs({ ... }) do next_path[#next_path + 1] = s end
            explore(next_path, below)
        end
        for _idx, step in ipairs(steps) do
            if not seen or LEAVES[step] then follow(step) end
        end
        for _idx, step in ipairs(seen and {} or typed) do
            for _j, text in ipairs({ "typed by hand", "" }) do follow("type:" .. text, step) end
        end
    end
    explore({}, {})
end
Walk.LEAVES = LEAVES

return Walk
