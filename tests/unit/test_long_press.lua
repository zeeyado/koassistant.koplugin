-- A switch that cannot run says so (B792).
--
-- KOReader's Long-press on text settings decide which of its own functions a
-- long-press ends in, and each of three switches of the plugin's takes over
-- one of those functions: the highlight bypass and Short Selections as a Word
-- the highlight menu, the dictionary bypass the lookup. Under any other
-- setting the switch was on and nothing happened, with nothing on screen to
-- say why. koassistant/core/long_press.lua reads KOReader's settings and says
-- which switch they keep from running; main.lua shows the notice where a
-- switch is turned on (its Settings row, its Quick Settings tile, its
-- gesture), with one button that changes KOReader's setting. Nothing of
-- KOReader's is changed without that tap.
--
-- Run: lua tests/unit/test_long_press.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  KOReader's long-press settings and our switches")
print(string.rep("=", 50))

local LongPress = require("koassistant.core.long_press")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local _ = require("koassistant.core.gettext")

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end

local ACTIONS = { "ask", "nothing", "highlight", "select", "note", "translate", "wikipedia", "dictionary", "search" }

-- KOReader's own dispatch, as its source has it (ReaderHighlight:onHold and
-- onHoldRelease, without the very long press, which always opens the menu):
-- the function a long-press ends in.
local function koreaderCalls(state, word_held)
    if state.action == "nothing" then return "none" end              -- view.highlight.disabled: onHold returns at once
    if word_held and not state.single_word then return "lookupDictWord" end
    if state.action == "ask" then return "onShowHighlightMenu" end
    if state.action == "dictionary" then return "lookupDict" end
    return state.action                                              -- KOReader's own doing: highlight, note, translate, ...
end

-- KOReader's settings object, with its habit of storing a default it is asked with
local function settings(data)
    local s = { data = data or {}, writes = 0 }
    function s:readSetting(key, default)
        if self.data[key] == nil and default ~= nil then
            self.data[key] = default
            self.writes = self.writes + 1
        end
        return self.data[key]
    end
    function s:isTrue(key) return self.data[key] == true end
    function s:saveSetting(key, value) self.data[key] = value; self.writes = self.writes + 1 end
    function s:delSetting(key) self.data[key] = nil; self.writes = self.writes + 1 end
    return s
end

TestRunner:test("a switch is blocked exactly when KOReader's settings never call the function it takes over", function()
    local cases = 0
    for _i, action in ipairs(ACTIONS) do
        for _j, single in ipairs({ false, true }) do
            local state = { action = action, single_word = single }
            local where = action .. (single and ", a held word as selected text" or "")
            -- selected text reaches the highlight menu: the highlight bypass, the short selections
            local menu = koreaderCalls(state, false) == "onShowHighlightMenu"
            TestRunner:assertEqual(LongPress.blocked("highlight", state) == nil, menu, "the highlight bypass under " .. where)
            TestRunner:assertEqual(LongPress.blocked("short", state) == nil, menu, "short selections under " .. where)
            -- a held word reaches a lookup: the dictionary bypass
            local ends = koreaderCalls(state, true)
            local lookup = ends == "lookupDictWord" or ends == "lookupDict"
            TestRunner:assertEqual(LongPress.blocked("dictionary", state) == nil, lookup, "the dictionary bypass under " .. where)
            cases = cases + 3
        end
    end
    TestRunner:assertEqual(cases, 54)
end)

TestRunner:test("the defaults block nothing, and each block names its cause", function()
    local defaults = LongPress.read(settings())
    TestRunner:assertEqual(defaults.action, "ask")
    TestRunner:assertEqual(defaults.single_word, false)
    for _i, kind in ipairs({ "highlight", "dictionary", "short" }) do
        TestRunner:assertEqual(LongPress.blocked(kind, defaults), nil, kind)
    end
    TestRunner:assertEqual(LongPress.blocked("highlight", { action = "translate" }).why, "action")
    TestRunner:assertEqual(LongPress.blocked("highlight", { action = "nothing" }).why, "nothing")
    TestRunner:assertEqual(LongPress.blocked("dictionary", { action = "ask", single_word = true }).why, "single_word")
    TestRunner:assertEqual(LongPress.blocked("dictionary", { action = "translate" }), nil,
        "a held word is looked up whatever selected text does")
    TestRunner:assertEqual(LongPress.blocked("dictionary", { action = "dictionary", single_word = true }), nil,
        "under Dictionary every selection is looked up, a held word included")
end)

TestRunner:test("reading KOReader's settings writes nothing into them", function()
    local s = settings()
    LongPress.read(s)
    TestRunner:assertEqual(s.writes, 0)
    TestRunner:assertEqual(next(s.data), nil)
    local set = LongPress.read(settings({ default_highlight_action = "translate", highlight_action_on_single_word = true }))
    TestRunner:assertEqual(set.action, "translate")
    TestRunner:assertEqual(set.single_word, true)
end)

TestRunner:test("the one tap makes the switch run, and changes nothing else", function()
    for _i, action in ipairs(ACTIONS) do
        for _j, single in ipairs({ false, true }) do
            for _k, kind in ipairs({ "highlight", "dictionary", "short" }) do
                local s = settings({ default_highlight_action = action, other_setting = "kept" })
                if single then s.data.highlight_action_on_single_word = true end
                local block = LongPress.blocked(kind, LongPress.read(s))
                if block then
                    local view = { highlight = { disabled = action == "nothing" } }
                    LongPress.apply(block.fix, s, view)
                    local where = kind .. " under " .. action .. (single and " + single" or "")
                    TestRunner:assertEqual(LongPress.blocked(kind, LongPress.read(s)), nil, where)
                    TestRunner:assertEqual(view.highlight.disabled, false, where .. ": the open reader's own flag")
                    TestRunner:assertEqual(s.data.other_setting, "kept")
                    if kind ~= "dictionary" then
                        TestRunner:assertEqual(s.data.highlight_action_on_single_word, single and true or nil,
                            where .. ": the word switch is not this switch's to change")
                    end
                    if block.why == "single_word" then
                        TestRunner:assertEqual(s.data.default_highlight_action, action, where .. ": the action is left alone")
                    end
                end
            end
        end
    end
    -- with no book open there is no view
    local s = settings({ default_highlight_action = "note" })
    LongPress.apply({ action = "ask" }, s, nil)
    TestRunner:assertEqual(s.data.default_highlight_action, "ask")
end)

TestRunner:test("the notice: what is on, KOReader's setting by its own names, the question", function()
    local text = LongPress.notice("highlight", LongPress.blocked("highlight", { action = "translate" }))
    TestRunner:assertTrue(text:find("The highlight bypass is on, but it cannot run yet.", 1, true) ~= nil)
    TestRunner:assertTrue(text:find("Taps and gestures → Long-press on text", 1, true) ~= nil, text)
    TestRunner:assertTrue(text:find('is on "Translate"', 1, true) ~= nil, text)
    TestRunner:assertTrue(text:find('Set it to "Ask with popup dialog"?', 1, true) ~= nil, text)
    local parts = 0
    for _p in (text .. "\n\n"):gmatch("(.-)\n\n") do parts = parts + 1 end
    TestRunner:assertEqual(parts, 3, "three short paragraphs")

    local word = LongPress.notice("dictionary", LongPress.blocked("dictionary", { action = "ask", single_word = true }))
    TestRunner:assertTrue(word:find("The dictionary bypass is on", 1, true) ~= nil)
    TestRunner:assertTrue(word:find("Long-press on text → Dictionary on single word selection is off", 1, true) ~= nil, word)
    TestRunner:assertTrue(word:find("Turn it on?", 1, true) ~= nil)

    local nothing = LongPress.notice("short", LongPress.blocked("short", { action = "nothing" }))
    TestRunner:assertTrue(nothing:find("Short Selections as a Word is on", 1, true) ~= nil)
    TestRunner:assertTrue(nothing:find('is on "Do nothing", so a long-press on text does nothing', 1, true) ~= nil, nothing)

    local both = LongPress.notice("dictionary", LongPress.blocked("dictionary", { action = "nothing", single_word = true }))
    TestRunner:assertTrue(both:find('Set it to "Ask with popup dialog" and turn on Dictionary on single word selection?', 1, true) ~= nil, both)

    for _i, action in ipairs(ACTIONS) do
        for _j, kind in ipairs({ "highlight", "dictionary", "short" }) do
            local block = LongPress.blocked(kind, { action = action, single_word = true })
            if block then
                local said = LongPress.notice(kind, block)
                TestRunner:assertTrue(said:find("\u{2014}", 1, true) == nil, "no em dash")
                TestRunner:assertTrue(said:find("%%%d") == nil, "every value filled in: " .. said)
            end
        end
    end
end)

-- main.lua's two functions and the two gesture handlers, cut and run
local main_src = source("main.lua")
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

local Recorder = require("ui_recorder")

local function plugin(reader_data, features)
    local AskGPT = assert(load(table.concat({
        "local UIManager, Notification, _ = ...",
        "local AskGPT = {}",
        cut("_longPressBlocks"),
        cut("warnIfLongPressBlocks"),
        cut("onKOAssistantToggleDictionaryBypass"),
        cut("onKOAssistantToggleHighlightBypass"),
        "return AskGPT",
    }, "\n"), "=main.lua (cut)"))(UIManager, Notification, _)
    local stored = { features = features or {} }
    AskGPT.settings = {
        readSetting = function(_self, key) return stored[key] end,
        saveSetting = function(_self, key, value) stored[key] = value end,
        flush = function() end,
    }
    AskGPT.synced = 0
    AskGPT.syncDictionaryBypass = function(self) self.synced = self.synced + 1 end
    return AskGPT, settings(reader_data), stored
end

local function withReader(reader_settings, view, fn)
    local saved_settings = rawget(_G, "G_reader_settings")
    local RU = "apps/reader/readerui"
    local saved_reader = package.loaded[RU]
    _G.G_reader_settings = reader_settings
    package.loaded[RU] = { instance = view and { view = view } or nil }
    local ui = Recorder.install()
    local ok, err = pcall(fn, ui)
    ui:restore()
    package.loaded[RU] = saved_reader
    _G.G_reader_settings = saved_settings
    if not ok then error(err, 0) end
end

TestRunner:test("turned on where it cannot run: the notice, and Change It sets KOReader's action to Ask", function()
    local AskGPT, rs = plugin({ default_highlight_action = "translate" })
    local view = { highlight = { disabled = false } }
    withReader(rs, view, function(ui)
        local after = 0
        local shown = AskGPT:warnIfLongPressBlocks("highlight", function() after = after + 1 end)
        TestRunner:assertEqual(shown, true)
        local box = ui:top()
        TestRunner:assertEqual(box._widget, "ui/widget/confirmbox")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Change It | Leave It")
        TestRunner:assertTrue(box.text:find('is on "Translate"', 1, true) ~= nil, box.text)
        TestRunner:assertEqual(rs.data.default_highlight_action, "translate", "nothing changed before the tap")
        TestRunner:assertEqual(after, 0)
        ui:tap("Change It")
        TestRunner:assertEqual(rs.data.default_highlight_action, "ask")
        TestRunner:assertEqual(after, 1)
        TestRunner:assertEqual(AskGPT:_longPressBlocks("highlight"), nil)
    end)
end)

TestRunner:test("Leave It, and a tap outside, change nothing of KOReader's", function()
    local AskGPT, rs = plugin({ default_highlight_action = "nothing", highlight_action_on_single_word = true })
    withReader(rs, { highlight = { disabled = true } }, function(ui)
        local after = 0
        AskGPT:warnIfLongPressBlocks("dictionary", function() after = after + 1 end)
        ui:tap("Leave It")      -- KOReader's box runs the same function on a tap outside
        TestRunner:assertEqual(rs.data.default_highlight_action, "nothing")
        TestRunner:assertEqual(rs.data.highlight_action_on_single_word, true)
        TestRunner:assertEqual(after, 1)
        TestRunner:assertTrue(AskGPT:_longPressBlocks("dictionary") ~= nil, "still said, on the tile")
    end)
end)

TestRunner:test("a switch that can run shows nothing and goes on at once", function()
    local AskGPT, rs = plugin({})
    withReader(rs, nil, function(ui)
        local after = 0
        local shown = AskGPT:warnIfLongPressBlocks("dictionary", function() after = after + 1 end)
        TestRunner:assertEqual(shown, false)
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(after, 1)
        TestRunner:assertEqual(AskGPT:warnIfLongPressBlocks("short"), false, "no function to run after is fine")
    end)
end)

TestRunner:test("the gestures: turned on where it cannot run shows the notice in place of the short one", function()
    local AskGPT, rs, stored = plugin({ highlight_action_on_single_word = true })
    withReader(rs, { highlight = { disabled = false } }, function(ui)
        AskGPT:onKOAssistantToggleDictionaryBypass()
        TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, true)
        TestRunner:assertEqual(AskGPT.synced, 1)
        TestRunner:assertEqual(#ui.shown, 1)
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
        ui:tap("Change It")
        TestRunner:assertEqual(rs.data.highlight_action_on_single_word, nil, "KOReader's word switch is on again")
        -- turned off: the short notice as before
        AskGPT:onKOAssistantToggleDictionaryBypass()
        TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, false)
        TestRunner:assertEqual(ui.shown[#ui.shown]._widget, "ui/widget/notification")
        TestRunner:assertEqual(ui.shown[#ui.shown].text, "Dictionary bypass: OFF")
        -- on again, now that it can run: the short notice
        AskGPT:onKOAssistantToggleDictionaryBypass()
        TestRunner:assertEqual(ui.shown[#ui.shown].text, "Dictionary bypass: ON")
    end)
    local Other, rs2, stored2 = plugin({ default_highlight_action = "highlight" })
    withReader(rs2, nil, function(ui)
        Other:onKOAssistantToggleHighlightBypass()
        TestRunner:assertEqual(stored2.features.highlight_bypass_enabled, true)
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
        TestRunner:assertTrue(ui:top().text:find("The highlight bypass is on", 1, true) ~= nil)
    end)
end)

TestRunner:test("the three Settings rows ask when turned on, and never when turned off", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function row(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item end
            local below = item.items and row(id, item.items)
            if below then return below end
        end
        return nil
    end
    local saved_tick = UIManager.nextTick
    UIManager.nextTick = function() end
    local asked = {}
    local fake = {
        warnIfLongPressBlocks = function(_self, kind) asked[#asked + 1] = kind end,
        syncDictionaryBypass = function() end,
    }
    row("dictionary_bypass_enabled").on_change(true, fake)
    row("highlight_bypass_enabled").on_change(true, fake)
    row("short_selection_words").on_change(3, fake, 1)
    TestRunner:assertEqual(table.concat(asked, ","), "dictionary,highlight,short")
    row("dictionary_bypass_enabled").on_change(false, fake)
    row("highlight_bypass_enabled").on_change(false, fake)
    row("short_selection_words").on_change(1, fake, 3)
    UIManager.nextTick = saved_tick
    TestRunner:assertEqual(#asked, 3, "turning one off asks nothing")
end)

TestRunner:test("the two Quick Settings tiles say when they are on and not running, and ask at the tap", function()
    for _i, tile in ipairs({ { "h_bypass", "highlight", "H.Bypass" }, { "d_bypass", "dictionary", "D.Bypass" } }) do
        local from = assert(main_src:find('button_defs["' .. tile[1] .. '"] = {', 1, true))
        local to = assert(main_src:find("\n  }\n", from, true))
        local def = main_src:sub(from, to)
        TestRunner:assertTrue(def:find('self:_longPressBlocks("' .. tile[2] .. '") and _("' .. tile[3] .. ': ON (not running)")', 1, true) ~= nil,
            tile[1] .. ": the label")
        TestRunner:assertTrue(def:find('self_ref:warnIfLongPressBlocks("' .. tile[2] .. '", reopenQuickSettings)', 1, true) ~= nil,
            tile[1] .. ": the tap, the panel shown again after the answer")
    end
end)

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
