--[[
Flow tests (docs/test_automation_plan.md, layer 1): the plugin's REAL dialog
code, driven without KOReader. install() swaps UIManager's show/close and the
dialog widgets' :new for recorders: every widget shown lands on a stack the
test reads (texts, title) and taps (a button's callback, run as a finger
would). The module tables are patched in place, so a module that captured one
at load sees the recorder too; restore() puts every field back (one Lua process
runs the whole suite).

    local Recorder = require("ui_recorder")
    local ui = Recorder.install()
    ... open something ...
    ui:texts()               -- the top widget's buttons (or its text)
    ui:tap("Illustrate")     -- run that button's callback
    ui:type("at night")      -- what an InputDialog's getInputText returns
    ui:toggle("Subfolders too")  -- a tick box under a dialog's text (addWidget)
    ui:tapOutside()          -- a tap outside the top dialog (or the Back key)
    ui:back()                -- the Back key alone, for a window that tells them apart
    ui:restore()

A test whose pages are windows of the plugin's own (an X-Ray entry's page is a
chat window) names their modules, loaded: Recorder.install({ "koassistant.ui.
chatgptviewer" }). Their `new` is recorded too, less the widget it would lay
out; every other method is the real class's (onClose runs its close_callback).
]]

local Recorder = {}

local WIDGETS = {
    "ui/widget/buttondialog", "ui/widget/inputdialog", "ui/widget/confirmbox",
    "ui/widget/multiconfirmbox", "ui/widget/infomessage", "ui/widget/notification",
    "ui/widget/textviewer", "ui/widget/checkbutton", "ui/widget/multiinputdialog",
}

-- KOReader's dialogs that take widgets of ours under their text
local TAKES_WIDGETS = {
    ["ui/widget/buttondialog"] = true, ["ui/widget/inputdialog"] = true, ["ui/widget/confirmbox"] = true,
}

local R = {}
R.__index = R

function Recorder.install(also)
    local self = setmetatable({ stack = {}, shown = {}, saved = { modules = {} } }, R)
    local UIManager = require("ui/uimanager")
    self.UIManager = UIManager
    self.saved.show = rawget(UIManager, "show")
    self.saved.close = rawget(UIManager, "close")
    self.saved.isWidgetShown = rawget(UIManager, "isWidgetShown")
    self.saved.getTopmostVisibleWidget = rawget(UIManager, "getTopmostVisibleWidget")
    self.saved.setDirty = rawget(UIManager, "setDirty")
    -- (nothing is drawn here; a test that counts drawings has its own)
    UIManager.setDirty = self.saved.setDirty or function() end
    UIManager.show = function(_um, w)
        self.stack[#self.stack + 1] = w
        self.shown[#self.shown + 1] = w
    end
    UIManager.close = function(_um, w)
        for i = #self.stack, 1, -1 do
            if self.stack[i] == w then
                table.remove(self.stack, i)
                break
            end
        end
    end
    UIManager.isWidgetShown = function(_um, w)
        for _idx, s in ipairs(self.stack) do
            if s == w then return true end
        end
        return false
    end
    UIManager.getTopmostVisibleWidget = function() return self.stack[#self.stack] end
    local names = {}
    for _idx, name in ipairs(WIDGETS) do names[#names + 1] = name end
    for _idx, name in ipairs(also or {}) do names[#names + 1] = name end
    for _idx, name in ipairs(names) do
        local mod = package.loaded[name]
        local fresh = mod == nil
        if fresh then
            mod = {}
            package.loaded[name] = mod
        end
        self.saved.modules[name] = { mod = mod, fresh = fresh, new = rawget(mod, "new") }
        mod.new = function(cls, o)
            o = o or {}
            o._widget = name
            o.getInputText = o.getInputText or function(w) return w._typed or w.input end
            o.onShowKeyboard = o.onShowKeyboard or function() end
            o.onCloseKeyboard = o.onCloseKeyboard or function() end
            if name == "ui/widget/inputdialog" then
                -- (at the end: nobody moves the cursor here)
                o.addTextToInput = o.addTextToInput or function(w, text) w._typed = (w._typed or w.input or "") .. text end
                o.setInputText = o.setInputText or function(w, text) w._typed = text end
            end
            -- (`ui.no_added_widgets` = a KOReader whose dialogs take none)
            if TAKES_WIDGETS[name] and not self.no_added_widgets then
                o.addWidget = function(w, widget)
                    w._added = w._added or {}
                    w._added[#w._added + 1] = widget
                end
            end
            -- A button changed in place (WindowButtons.relabel): found by its id
            -- in the dialog, or in an input dialog's table of buttons
            if TAKES_WIDGETS[name] and type(o.buttons) == "table" then
                local function getButtonById(_holder, id)
                    for _j, row in ipairs(o.buttons) do
                        for _k, b in ipairs(row) do
                            if b.id == id then
                                return { text = b.text, setText = function(_b, text) b.text = text end }
                            end
                        end
                    end
                end
                o.getButtonById = o.getButtonById or getButtonById
                if name == "ui/widget/inputdialog" and not o.button_table then
                    o.button_table = { getButtonById = getButtonById }
                end
            end
            return setmetatable(o, { __index = cls })
        end
    end
    return self
end

--- The widget on top, or nil.
function R:top()
    return self.stack[#self.stack]
end

-- A ButtonDialog's or InputDialog's buttons (rows), a TextViewer's button
-- rows (buttons_table), or a ConfirmBox's two and the rows it was handed besides
local function buttonsOf(w)
    local out = {}
    if type(w) ~= "table" then return out end
    local rows = type(w.buttons) == "table" and w.buttons or w.buttons_table
    if type(rows) == "table" then
        for _idx, row in ipairs(rows) do
            for _j, b in ipairs(type(row) == "table" and row or {}) do
                if type(b) == "table" and b.text then out[#out + 1] = b end
            end
        end
    end
    if w.ok_callback or w.ok_text then
        out[#out + 1] = { text = w.ok_text or "OK", callback = w.ok_callback }
        out[#out + 1] = { text = w.cancel_text or "Cancel", callback = w.cancel_callback }
        for _idx, row in ipairs(type(w.other_buttons) == "table" and w.other_buttons or {}) do
            for _j, b in ipairs(row) do out[#out + 1] = b end
        end
    end
    return out
end

--- A button's words. The tab that is shown (koassistant/ui/tabs.lua, a frame on
--- the screen) reads in brackets: "[For this book] | Global".
function Recorder.words(b)
    return b.tab == "shown" and "[" .. b.text .. "]" or b.text
end

--- The texts of a widget's buttons (the top one by default), or its text.
function R:texts(w)
    w = w or self:top()
    local out = {}
    for _idx, b in ipairs(buttonsOf(w)) do out[#out + 1] = Recorder.words(b) end
    if #out == 0 and type(w) == "table" and w.text then out[1] = w.text end
    return out
end

--- Whether a widget (the top one by default) has a button with this text.
function R:has(text, w)
    for _idx, t in ipairs(self:texts(w)) do
        if t == text then return true end
    end
    return false
end

--- Run the callback of the button with this text, as a tap would. Fails on a
--- missing or disabled button, naming what is there.
function R:tap(text, w)
    w = w or self:top()
    for _idx, b in ipairs(buttonsOf(w)) do
        if b.text == text then
            if b.enabled == false or b.enabled_func and not b.enabled_func() then
                error("the button is disabled: " .. text, 2)
            end
            if b.callback then b.callback() end
            return true
        end
    end
    error(string.format("no button %q in: %s", tostring(text), table.concat(self:texts(w), " | ")), 2)
end

--- Type into an InputDialog (the top one by default).
function R:type(text, w)
    (w or self:top())._typed = text
end

--- The tick boxes under a dialog's text (the top one by default), by text:
--- { [text] = checked }.
function R:ticks(w)
    local out = {}
    for _idx, box in ipairs((w or self:top())._added or {}) do
        if box._widget == "ui/widget/checkbutton" then out[box.text] = box.checked == true end
    end
    return out
end

--- Tap a tick box, as a finger would: it turns over, then its callback runs.
function R:toggle(text, w)
    w = w or self:top()
    for _idx, box in ipairs(w._added or {}) do
        if box.text == text then
            box.checked = not box.checked
            if box.callback then box.callback() end
            return true
        end
    end
    local there = {}
    for t in pairs(self:ticks(w)) do there[#there + 1] = t end
    error(string.format("no tick box %q in: %s", tostring(text), table.concat(there, " | ")), 2)
end

--- A tap outside a ButtonDialog (the top one by default), or the Back key:
--- its tap_close_callback, then the close, as KOReader's onClose runs them.
function R:tapOutside(w)
    w = w or self:top()
    if rawget(w, "onTapClose") then return w:onTapClose() end
    if w.tap_close_callback then w.tap_close_callback() end
    self.UIManager:close(w)
end

--- The device's Back key on a ButtonDialog (the top one by default).
function R:back(w)
    w = w or self:top()
    if rawget(w, "onClose") then return w:onClose() end
    self:tapOutside(w)
end

function R:restore()
    local UIManager = self.UIManager
    UIManager.show = self.saved.show
    UIManager.close = self.saved.close
    UIManager.isWidgetShown = self.saved.isWidgetShown
    UIManager.getTopmostVisibleWidget = self.saved.getTopmostVisibleWidget
    UIManager.setDirty = self.saved.setDirty
    for name, s in pairs(self.saved.modules) do
        if s.fresh then
            package.loaded[name] = nil
        else
            s.mod.new = s.new
        end
    end
end

return Recorder
