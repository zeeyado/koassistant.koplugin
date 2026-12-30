--[[--
The buttons of a menu that is made from the highlight menu's list: KOReader's
highlight menu (main.lua, registerHighlightMenuActions) and the menu on a picture
from the page (picture_menu.lua).

What each button says is decided here for both, and so are the two buttons that
change what the others run with while the menu stays open: the model's
(`model_switch`, #86) and Quick Answer's (`quick_switch`, B1051). After a pick
there every button of the menu says what a tap does now (`relabel`: the marks
follow the model and Quick Answer).

KOReader's lookup window has the model's button too; its buttons are registered
with that window, not listed in a table (AskGPT:syncDictButtons).

@module koassistant.ui.action_buttons
]]

local ActionService = require("koassistant.prompts.action_service")
local Constants = require("koassistant.core.constants")

local ActionButtons = {}
ActionButtons.__index = ActionButtons

--- @param plugin table  the plugin's instance
--- @param list table  the menu's actions, in their order
--- @param opts table  window = function() -> the open window that holds the
---   buttons, nil while there is none; again = function(): the menu anew, with
---   what the reader's list holds by then, once a long press has changed something;
---   mark = function(text, action, features) -> the text as that menu shows it (its
---   (KOA) mark), nil = as it is; picked = the menu is about something picked from
---   a page, which can have a model of its own (Pictures.keptModel)
function ActionButtons.new(plugin, list, opts)
    local self = setmetatable({ plugin = plugin, list = list, window = opts.window, again = opts.again,
        mark = opts.mark, picked = opts.picked }, ActionButtons)
    self:_read()
    return self
end

--- The id of the button at a place of the list, for the window that holds it.
function ActionButtons.id(index)
    return string.format("koa_slot_%02d", index)
end

-- The settings as they are now and what the marks say with them: once per menu,
-- and again when one of its own buttons changed them (a mark asks the book's
-- files, which is slow on a reader)
function ActionButtons:_read()
    self.features = self.plugin.settings:readSetting("features") or {}
    self.marks = ActionService.tapIndicatorOpts(self.plugin, self.features, nil, nil,
        self.picked and require("koassistant.request.pictures").keptModel(self.features) or nil)
end

--- What an action's button says now.
function ActionButtons:text(action)
    local features = self.features
    if action.local_handler == "model_switch" then
        local ModelSwitch = require("koassistant.ui.model_switch")
        return self.picked and ModelSwitch.labelFor(features, ModelSwitch.forPick(self.plugin))
            or ModelSwitch.label(self.plugin)
    end
    local text
    if action.local_handler == "quick_switch" then
        text = Constants.getEmojiText("\u{26A1}",
            require("koassistant.books.book_settings").quickAnswerLabel(self.plugin:_openBookDS(), features),
            features.enable_emoji_icons ~= false)
    elseif action.menu_button then
        text = action.text
    else
        text = ActionService.getActionDisplayText(action, features, self.marks)
    end
    return self.mark and self.mark(text, action, features) or text
end

--- The model or Quick Answer changed while the menu is open: every button says
--- what a tap does now.
function ActionButtons:relabel()
    self:_read()
    local WindowButtons = require("koassistant.ui.window_buttons")
    local window = self.window()
    for index, action in ipairs(self.list) do
        WindowButtons.relabel(window, ActionButtons.id(index), self:text(action))
    end
end

--- Whether an action is one of the two buttons that change what the others run with.
function ActionButtons.isSwitch(action)
    return action.local_handler == "model_switch" or action.local_handler == "quick_switch"
end

--- The button at a place of the list when it is one of the two that keep the
--- menu open: the model's (a tap lists favorites and recent picks, a pick is the
--- model from then on) or Quick Answer's (a tap turns it on or off, as the Quick
--- Settings tile does). Neither takes what was selected.
--- @return table|nil  nil for any other
function ActionButtons:switch(index)
    local action = self.list[index]
    if not ActionButtons.isSwitch(action) then return nil end
    local plugin = self.plugin
    local function changed() self:relabel() end
    local tap
    if action.local_handler == "model_switch" then
        tap = function()
            local ModelSwitch = require("koassistant.ui.model_switch")
            if self.picked then ModelSwitch.showForPick(plugin, changed) else ModelSwitch.show(plugin, changed) end
        end
    else
        tap = function()
            if not require("koassistant.books.book_settings").toggleQuickAnswer(plugin, plugin:_openBookDS()) then
                -- (the book's group or its folder says it: the window has the ways to change that)
                return require("koassistant.ui.panel_tiles").window(plugin, "quick_answer",
                    { on_close = changed, back = changed })
            end
            changed()
        end
    end
    return {
        id = ActionButtons.id(index),
        text = self:text(action),
        callback = tap,
        hold_callback = function()
            require("koassistant.ui.action_hold").show(plugin, action,
                { surface = "highlight", picture = self.picked, on_change = self.again })
        end,
    }
end

return ActionButtons
