-- A Settings row that opens a list, a picker or a dialog comes back to its menu
-- (B309). KOReader closes the whole menu after a row's callback unless the row
-- says keep_menu_open, so a reader who had picked a behavior or ticked a
-- trusted provider stood on the book's page, the way into Settings to be walked
-- again. Held here: which rows of the schema may close the menu, and what the
-- handlers of the rows that no longer do it do with the menu they are handed.
--
-- main.lua's own functions, cut from the source and run on a stand-in plugin
-- with the dialogs recorded (tests/lib/ui_recorder.lua).
--
-- Run: lua tests/unit/test_settings_doors.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")

print("")
print(string.rep("=", 50))
print("  Unit Tests: Settings rows that come back to their menu")
print(string.rep("=", 50))

local Schema = require("koassistant.ui.settings_schema")

-- ------------------------------------------------------------------ the schema
-- The rows that close the menu on purpose, and why. A row that opens a list, a
-- picker or a dialog is never one of them.
local CLOSES = {
    quick_settings_panel = "a panel over the book",
    quick_actions_panel = "a panel over the book",
    chat_about_book = "a chat",
    new_general_chat = "a chat",
    library_actions = "a chat",
    book_hub = "a page the reader goes to",
    chat_history = "a page the reader goes to",
    browse_notebooks = "a page the reader goes to",
    browse_artifacts = "a page the reader goes to",
    book_groups = "a page the reader goes to",
    quick_reset_settings = "a reset: the menu's rows are built from what it resets",
    quick_reset_actions = "a reset",
    quick_reset_fresh_start = "a reset",
    clear_chat_history = "a deletion that has its own question",
    setup_wizard_dev = "the developer's wizard",
}

local rows = {}
local function walk(items)
    for _idx, item in ipairs(items or {}) do
        if item.type == "action" then rows[item.id] = item end
        if type(item.items) == "table" then walk(item.items) end
    end
end
walk(Schema.items)

TestRunner:test("a Settings row that opens something keeps its menu; the rows that close it are named here", function()
    for id, item in pairs(rows) do
        if not item.keep_menu_open and not CLOSES[id] then
            TestRunner:assertTrue(false, "the row \"" .. id .. "\" closes KOReader's whole menu: give it "
                .. "keep_menu_open = true and draw its rows again when what it opens is closed, or name it above with the reason")
        end
    end
    for id in pairs(CLOSES) do
        TestRunner:assertTrue(rows[id] ~= nil, "no such row any more: " .. id)
        TestRunner:assertFalse(rows[id].keep_menu_open == true, "this row keeps the menu now: " .. id)
    end
    for _idx, id in ipairs({ "manage_behaviors", "manage_domains", "default_domain", "default_type", "trusted_providers", "custom_reset" }) do
        TestRunner:assertTrue(rows[id] ~= nil and rows[id].keep_menu_open == true, id)
    end
end)

-- The line that said where the backups lie is the end of a help text now (B1077)
TestRunner:test("a row that asks for a line under it gets one; backups first, then the sync; where backups lie is said", function()
    local SettingsManager = require("koassistant.ui.settings_manager")
    local plain = { settings = { readSetting = function() return {} end } }
    TestRunner:assertEqual(SettingsManager:createMenuItem(plain, { type = "action", text = "x", separator = true }, Schema).separator, true)
    TestRunner:assertFalse(SettingsManager:createMenuItem(plain, { type = "action", text = "x" }, Schema).separator == true)
    local ids = {}
    for _idx, item in ipairs(Schema:getItemById("backup_and_reset").items) do ids[#ids + 1] = item.id end
    TestRunner:assertEqual(table.concat(ids, " "),
        "create_backup restore_backup manage_backups auto_backup backup_to_cloud device_sync data_indexes reset_settings")
    TestRunner:assertTrue(Schema:getItemById("manage_backups").help_text:find("the folder koassistant_backups", 1, true) ~= nil)
end)

TestRunner:test("Upload Backups to the Cloud Folder: on asks for a folder where there is none, off forgets what waits", function()
    local told, folder = {}, nil
    local STAND_INS = {
        ["koassistant.storage.cloud_sync"] = { anyFolder = function() return folder end,
            pick = function(_plugin, _done, backups_only) told[#told + 1] = "pick " .. tostring(backups_only) end },
        ["koassistant.storage.cloud_backup"] = { forgetWaiting = function() told[#told + 1] = "forget" end },
    }
    local was = {}
    for name, module in pairs(STAND_INS) do was[name], package.loaded[name] = package.loaded[name] or false, module end
    local turned = Schema:getItemById("backup_to_cloud").on_change
    turned(true, {})
    folder = {}
    turned(true, {})
    turned(false, {})
    for name, module in pairs(was) do package.loaded[name] = module or nil end
    TestRunner:assertEqual(table.concat(told, ", "), "pick true, forget")
end)

-- ------------------------------------------------------------------ the handlers
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
-- where a list that is longer than the screen was scrolled to, as KOReader's dialog keeps it
ButtonDialog.getScrolledOffset = function(w) return w._offset end
ButtonDialog.setScrolledOffset = function(w, offset) w._offset = offset end
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
-- A method of the plugin, from its first line to the "end" at the margin
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end
local AskGPT = assert(load(table.concat({
    "local UIManager, Notification, ButtonDialog, T, _ = ...",
    "local AskGPT = {}",
    cut("showBehaviorManager"), cut("showDomainManager"), cut("showDomainPopup"), cut("showDomainSettingsEntry"),
    cut("showDefaultTypePicker"),
    cut("getProviderDisplayName"), cut("trustedProvidersLabel"), cut("showTrustedProvidersDialog"),
    cut("showCustomResetDialog"), cut("_showCustomResetOptionsDialog"), cut("_performCustomReset"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(UIManager, Notification, ButtonDialog, T, _)

local function plugin(features)
    local store = { features = features or {} }
    return setmetatable({
        settings = {
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
        getCustomProvider = function(_self, id)
            for _idx, p in ipairs(store.features.custom_providers or {}) do if p.id == id then return p end end
        end,
        resetActionEdits = function(self) self.reset_ran = true end,
    }, { __index = AskGPT }), store
end
-- KOReader's menu, as far as a row's callback uses it
local function touchMenu()
    return {
        drawn = 0, closed = 0,
        updateItems = function(self) self.drawn = self.drawn + 1 end,
        closeMenu = function(self) self.closed = self.closed + 1 end,
    }
end
local function reset()
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
end

TestRunner:test("Trusted Providers: Save draws the row again, and the row and the notice name the providers as the list does", function()
    reset()
    local p, store = plugin({ custom_providers = { { id = "custom_home", name = "Home server" } } })
    local menu = touchMenu()
    TestRunner:assertEqual(rows.trusted_providers.text_func(p), "Trusted Providers: None")
    p[rows.trusted_providers.callback](p, menu)
    ui:tap("☐ DeepSeek")
    ui:tap("☐ Home server (custom)")
    TestRunner:assertEqual(menu.drawn, 0, "nothing is saved yet")
    ui:tap("Save")
    TestRunner:assertEqual(table.concat(store.features.trusted_providers, ","), "custom_home,deepseek")
    TestRunner:assertEqual(menu.drawn, 1, "the menu is still there: its rows are drawn again")
    TestRunner:assertEqual(menu.closed, 0)
    TestRunner:assertEqual(rows.trusted_providers.text_func(p), "Trusted Providers: Home server, DeepSeek")
    TestRunner:assertEqual(ui:top().text, "Trusted Providers: Home server, DeepSeek", "the notice says the same")
    TestRunner:assertEqual(#ui.stack, 1, "and nothing else is left on screen")
end)

TestRunner:test("Trusted Providers: a tick leaves the list where it was scrolled to", function()
    reset()
    local p = plugin()
    p:showTrustedProvidersDialog(touchMenu())
    TestRunner:assertEqual(ui:top()._offset, nil, "it opens at its top")
    ui:top()._offset = { x = 0, y = 412 }
    ui:tap("☐ Ollama")
    TestRunner:assertTrue(ui:has("☑ Ollama"), "ticked")
    TestRunner:assertEqual(ui:top()._offset and ui:top()._offset.y, 412, "the list stands where it stood")
end)

TestRunner:test("Trusted Providers: ticks that were not saved are gone when it opens again", function()
    reset()
    local p, store = plugin({ trusted_providers = { "ollama" } })
    local menu = touchMenu()
    p:showTrustedProvidersDialog(menu)
    ui:tap("☐ DeepSeek")
    ui:tap("Cancel")
    TestRunner:assertEqual(#ui.stack, 0)
    TestRunner:assertEqual(menu.closed, 0, "Cancel leaves the menu there")
    p:showTrustedProvidersDialog(menu)
    ui:tap("☐ DeepSeek")
    ui:tapOutside()
    p:showTrustedProvidersDialog(menu)
    TestRunner:assertTrue(ui:has("☑ Ollama") and ui:has("☐ DeepSeek"), "the saved list alone")
    TestRunner:assertEqual(table.concat(store.features.trusted_providers, ","), "ollama")
end)

TestRunner:test("Custom reset: the menu stays until a reset has run", function()
    reset()
    local p = plugin()
    local menu = touchMenu()
    p[rows.custom_reset.callback](p, menu)
    ui:tapOutside()
    TestRunner:assertEqual(menu.closed, 0, "a tap outside comes back to the menu")
    p:showCustomResetDialog(menu)
    ui:tap("Reset Selected")
    TestRunner:assertEqual(ui:top().text, "Nothing selected to reset")
    TestRunner:assertEqual(menu.closed, 0, "nothing was reset: the menu stays")
    reset()
    p:showCustomResetDialog(menu)
    ui:tap("Action edits: ✗ Keep")
    ui:tap("Custom actions: ✗ Keep")
    ui:tap("Custom actions: ✓ Reset")
    ui:tap("Reset Selected")
    TestRunner:assertTrue(p.reset_ran, "the reset ran")
    TestRunner:assertEqual(ui:top().text, "Reset: action edits")
    TestRunner:assertEqual(menu.closed, 1, "then the menu closes, as for the quick resets")
    reset()
    p:showCustomResetDialog()
    ui:tap("Action edits: ✗ Keep")
    ui:tap("Reset Selected")
    TestRunner:assertEqual(ui:top().text, "Reset: action edits", "and without a menu nothing is closed")
end)

TestRunner:test("Domain and Type: the picker's close draws the menu's rows again", function()
    local p = plugin()
    local menu = touchMenu()
    local handed
    p.showDomainPopup = function(_self, on_close, target) handed = { on_close = on_close, target = target } end
    p[rows.default_domain.callback](p, menu)
    TestRunner:assertEqual(handed.target, "global")
    p:showDomainSettingsEntry()
    TestRunner:assertEqual(handed.on_close, nil, "without a menu there is nothing to draw")
    -- the real picker: the domains alone, on the value for all books
    local store
    p, store = plugin()
    p[rows.default_domain.callback](p, menu)
    TestRunner:assertEqual(ui:top().title, "Domain")
    TestRunner:assertTrue(ui:has("● None") and not ui:has("Type: Automatic ▾"), table.concat(ui:texts(), " | "))
    TestRunner:assertEqual(menu.drawn, 0)
    ui:tap("○ Synthesis")
    TestRunner:assertEqual(store.features.selected_domain, "synthesis")
    TestRunner:assertEqual(menu.drawn, 1)
    TestRunner:assertEqual(rows.default_domain.text_func(p), "Domain: Synthesis")
    -- the Type's row, beside it: the real picker, on the value for all texts
    local BS = require("koassistant.books.book_settings")
    local features = { xray_default_type = "nonfiction" }
    p = plugin(features)
    TestRunner:assertEqual(rows.default_type.text_func(p), "Type: Automatic")
    p[rows.default_type.callback](p, menu)
    TestRunner:assertTrue(ui:top().title:find("New X-Rays: Nonfiction, set before.", 1, true) ~= nil, ui:top().title)
    ui:tap("○ Article")
    TestRunner:assertEqual(features.work_type, "article")
    TestRunner:assertEqual(BS.resolveXrayType(nil, features), "nonfiction", "what an article's X-Ray is")
    TestRunner:assertEqual(features.xray_default_type, "auto", "and no longer the older setting")
    TestRunner:assertEqual(menu.drawn, 2)
    TestRunner:assertEqual(rows.default_type.text_func(p), "Type: Article")
end)

-- The two managers are full pages (KOReader's Menu): a stand-in that closes as
-- KOReader's does, itself first and then its close_callback
local NAMES = { "ui/widget/menu", "koassistant.ui.behavior_manager", "koassistant.ui.domain_manager" }
local kept = {}
for _idx, name in ipairs(NAMES) do kept[name] = package.loaded[name] end
package.loaded["ui/widget/menu"] = {
    new = function(cls, o) return setmetatable(o, { __index = cls }) end,
    extend = function(_cls, o) return o end,
    cross = function(self) UIManager:close(self) self.close_callback() end,
}
package.loaded["koassistant.ui.behavior_manager"] = nil
package.loaded["koassistant.ui.domain_manager"] = nil
local real_next = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_self, fn) fn() end

local function rowOf(page, pattern)
    for _idx, item in ipairs(page.item_table) do
        if tostring(item.text):find(pattern) then return item end
    end
end

TestRunner:test("Manage Behaviors: closing the page draws the menu's rows again, a pick before it leaves the page there", function()
    reset()
    local p, store = plugin()
    local menu = touchMenu()
    p[rows.manage_behaviors.callback](p, menu)
    TestRunner:assertEqual(ui:top().title, "Manage Behaviors")
    rowOf(ui:top(), "Concise$").callback()
    TestRunner:assertEqual(store.features.selected_behavior, "concise")
    TestRunner:assertEqual(menu.drawn, 0, "the page is still open")
    UIManager:close(ui:top())  -- its one-second notice
    TestRunner:assertEqual(ui:top().title, "Manage Behaviors")
    ui:top():cross()
    TestRunner:assertEqual(#ui.stack, 0)
    TestRunner:assertEqual(menu.drawn, 1, "the row names the picked behavior")
    p:showBehaviorManager()
    ui:top():cross()
    TestRunner:assertEqual(menu.drawn, 1, "by its gesture there is no menu")
end)

TestRunner:test("Manage Behaviors and Manage Domains hand the menu to each other", function()
    for _idx, door in ipairs({
        { row = "manage_behaviors", other = "Manage Domains" },
        { row = "manage_domains", other = "Manage Behaviors" },
    }) do
        reset()
        local p = plugin()
        local menu = touchMenu()
        p[rows[door.row].callback](p, menu)
        ui:top():onLeftButtonTap()
        ui:tap(door.other)
        TestRunner:assertEqual(#ui.stack, 1, "one page in the place of the other")
        TestRunner:assertEqual(ui:top().title, door.other)
        TestRunner:assertEqual(menu.drawn, 0)
        ui:top():cross()
        TestRunner:assertEqual(menu.drawn, 1, "closing the second one comes back to the menu: " .. door.row)
    end
end)

UIManager.nextTick = real_next
for _idx, name in ipairs(NAMES) do package.loaded[name] = kept[name] end
ButtonDialog.getScrolledOffset, ButtonDialog.setScrolledOffset = nil, nil
ui:restore()

TestRunner:summary()
return TestRunner.failed == 0
