-- The plugin's switches and KOReader's Long-press on text (B792, B799).
--
-- KOReader's settings decide which of its own functions a long-press ends in.
-- Three switches of the plugin's take a long-press over: the dictionary
-- bypass (a held word), Look Up Short Selections and the highlight bypass
-- (selected text). A switch that is ON takes its touch whatever KOReader's
-- Long-press action is, and turned off it gives the touch back: KOReader's
-- own settings are never changed for it. Here: main.lua's wrappers, cut from
-- the source, run over a copy of KOReader's own dispatch for every action,
-- touch and combination of switches, against the rule written out in words.
--
-- The one thing no switch takes over is "Do nothing" (no long-press starts a
-- selection then): the switch says so where it is turned on (its Settings
-- row, its Quick Settings tile, its gesture), with one button that changes
-- KOReader's setting. Nothing of KOReader's is changed without that tap.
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

local main_src = source("main.lua")
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

-- main.lua's wrappers of KOReader's release and of its highlight menu, on a
-- stand-in reader whose release is KOReader's own (ReaderHighlight:
-- onHoldRelease as the stable release and the nightly have it), each of
-- KOReader's functions noting that it ran.
local AC_NAME, GD_NAME = "koassistant.artifacts.action_cache", "device/gesturedetector"
local saved_action_cache, saved_gesture_detector = package.loaded[AC_NAME], package.loaded[GD_NAME]
package.loaded[AC_NAME] = { matchAnyXrayExact = function() return false end, hasAnyXray = function() return false end }
package.loaded[GD_NAME] = { LONG_HOLD_INTERVAL_S = 3 }
local saved_schedule = UIManager.scheduleIn
UIManager.scheduleIn = function() end
local saved_global_settings = rawget(_G, "G_reader_settings")

local Wrapped = assert(load(table.concat({
    "local UIManager, InfoMessage, _, logger = ...",
    "local AskGPT = {}",
    cut("syncHighlightBypass"),
    "return AskGPT",
}, "\n"), "=main.lua (cut)"))(UIManager, require("ui/widget/infomessage"), _, require("koassistant.core.logger"))

local function reader(features, reader_settings, opts)
    opts = opts or {}
    local r = { calls = {}, features = features, settings = reader_settings }
    local function note(what) r.calls[#r.calls + 1] = what end
    r.hl = {
        long_hold_reached = false,
        onShowHighlightMenu = function() note("menu"); return true end,
        lookupDictWord = function() note("lookupDictWord") end,
        lookupDict = function() note("lookupDict") end,
        showHighlightPrompt = function() note("highlight") end,
        startSelection = function() note("select") end,
        addNote = function() note("note") end,
        translate = function() note("translate") end,
        lookupWikipedia = function() note("wikipedia") end,
        onHighlightSearch = function() note("search") end,
        extendSelection = function() note("extend") end,
        onClose = function() end,
        clear = function() end,
        long_hold_reached_action = function() end,
        _resetHoldTimer = function(hl)
            if opts.no_touch then return end  -- KOReader's own first line on a device without a touch screen
            if hl.long_hold_reached then hl.long_hold_reached = false end
        end,
        onHoldRelease = function(hl)
            if hl.clear_id then return true end
            local long_final_hold = hl.long_hold_reached
            hl:_resetHoldTimer(true)
            local action = G_reader_settings:readSetting("default_highlight_action", "ask")
            if hl.select_mode then
                if hl.selected_text then
                    hl.select_mode = false
                    hl:extendSelection()
                    hl:onShowHighlightMenu()
                end
                return true
            end
            if hl.is_word_selection then
                if long_final_hold or G_reader_settings:isTrue("highlight_action_on_single_word") then
                    hl.is_word_selection = false
                end
            end
            if hl.selected_text then
                if hl.is_word_selection then
                    hl:lookupDictWord()
                elseif long_final_hold or action == "ask" then
                    hl:onShowHighlightMenu()
                elseif action == "highlight" then hl:showHighlightPrompt()
                elseif action == "select" then hl:startSelection(); hl:onClose()
                elseif action == "note" then hl:addNote(); hl:onClose()
                elseif action == "translate" then hl:translate()
                elseif action == "wikipedia" then hl:lookupWikipedia(); hl:onClose()
                elseif action == "dictionary" then hl:lookupDict()
                elseif action == "search" then hl:onHighlightSearch()
                end
            end
            return true
        end,
    }
    r.plugin = setmetatable({
        ui = { highlight = r.hl, document = { file = "/books/a.epub" } },
        settings = { readSetting = function() return r.features end },
        action_service = { getAction = function(_self, _context, id) return { id = id, text = id } end },
        _xrayInterceptEnabled = function() return false end,
        executeHighlightBypassAction = function() note("bypass") end,
    }, { __index = Wrapped })
    _G.G_reader_settings = reader_settings
    r.plugin:syncHighlightBypass()
    -- a touch: { text, held = a word held in place, long = a very long press }
    r.release = function(touch)
        _G.G_reader_settings = reader_settings
        r.calls = {}
        -- under "Do nothing" KOReader's onHold returns before any selection
        local nothing = reader_settings.data.default_highlight_action == "nothing"
        r.hl.selected_text = not nothing and { text = touch.text } or nil
        r.hl.is_word_selection = (not nothing and touch.held) or false
        r.hl.long_hold_reached = touch.long or false
        r.hl:onHoldRelease()
        return table.concat(r.calls, ",")
    end
    return r
end

local function words(text)
    local n = 0
    for _w in text:gmatch("%S+") do n = n + 1 end
    return n
end

-- The rule, in words: where a release ends
local function expected(action, single, touch, on)
    if action == "nothing" then return "" end                              -- no long-press starts anything
    if touch.long then return "menu" end                                   -- a very long press: KOReader's menu
    if touch.held and not single then return "lookupDictWord" end          -- KOReader looks a held word up itself
    if touch.held and on.dictionary then return "lookupDictWord" end       -- ... and the dictionary bypass takes one KOReader would not
    if on.short > 1 and words(touch.text) <= on.short then return "lookupDict" end  -- a short selection goes where a word goes
    if on.highlight then return "bypass" end                               -- the highlight bypass takes selected text
    if action == "ask" then return "menu" end                              -- none of ours: KOReader's own action
    if action == "dictionary" then return "lookupDict" end
    return action
end

local TOUCHES = {
    { text = "lantern", held = true, name = "a word held in place" },
    { text = "lantern", name = "one word dragged over" },
    { text = "ice cream", name = "two words" },
    { text = "Morning came grey over the town.", name = "a passage" },
}

TestRunner:test("every release ends where the rule says: each action, touch and combination of switches", function()
    local cases, lifted = 0, 0
    for _i, action in ipairs(ACTIONS) do
        for _j, single in ipairs({ false, true }) do
            for _d, dictionary in ipairs({ false, true }) do
                for _h, highlight in ipairs({ false, true }) do
                    for _s, short in ipairs({ 1, 2 }) do
                        local rs = settings({ default_highlight_action = action })
                        if single then rs.data.highlight_action_on_single_word = true end
                        local r = reader({
                            dictionary_bypass_enabled = dictionary, highlight_bypass_enabled = highlight,
                            highlight_bypass_action = "translate", short_selection_words = short,
                        }, rs)
                        for _t, touch in ipairs(TOUCHES) do
                            for _l, long in ipairs({ false, true }) do
                                local this = { text = touch.text, held = touch.held, long = long }
                                local want = expected(action, single, this, { dictionary = dictionary, highlight = highlight, short = short })
                                local got = r.release(this)
                                TestRunner:assertEqual(got, want, string.format(
                                    "%s%s, %s%s; dictionary bypass %s, highlight bypass %s, short selections %d",
                                    action, single and " + a held word as selected text" or "", touch.name,
                                    long and " (very long press)" or "", tostring(dictionary), tostring(highlight), short))
                                TestRunner:assertEqual(r.hl.long_hold_reached, false, "the long hold never outlives its release")
                                cases = cases + 1
                                if want == "bypass" and action ~= "ask" then lifted = lifted + 1 end
                            end
                        end
                        TestRunner:assertEqual(rs.writes, 0, "nothing of KOReader's is written (" .. action .. ")")
                        TestRunner:assertEqual(rs.data.default_highlight_action, action)
                    end
                end
            end
        end
    end
    TestRunner:assertEqual(cases, 9 * 2 * 2 * 2 * 2 * 4 * 2)
    TestRunner:assertTrue(lifted > 100, "the highlight bypass ran under KOReader's other actions (" .. lifted .. " cases)")
end)

TestRunner:test("the only thing flipped is the switch: off, KOReader does its own thing again", function()
    local rs = settings({ default_highlight_action = "highlight" })
    local r = reader({ highlight_bypass_enabled = true, highlight_bypass_action = "translate" }, rs)
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "bypass", "KOReader is on Highlight, the bypass on")
    r.features.highlight_bypass_enabled = false
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "highlight", "the bypass off: KOReader highlights")
    r.features.highlight_bypass_enabled = true
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "bypass", "and on again")
    TestRunner:assertEqual(rs.data.default_highlight_action, "highlight", "KOReader's setting is as the reader left it")
    TestRunner:assertEqual(rs.writes, 0)

    -- KOReader's "Dictionary on single word selection" off: a held word is selected text to KOReader
    rs = settings({ default_highlight_action = "highlight", highlight_action_on_single_word = true })
    r = reader({ dictionary_bypass_enabled = true }, rs)
    TestRunner:assertEqual(r.release({ text = "lantern", held = true }), "lookupDictWord", "the dictionary bypass takes the held word")
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "highlight", "a passage is not the dictionary bypass's")
    r.features.dictionary_bypass_enabled = false
    TestRunner:assertEqual(r.release({ text = "lantern", held = true }), "highlight", "off: KOReader's action for the word")
    TestRunner:assertEqual(rs.data.highlight_action_on_single_word, true)
end)

TestRunner:test("a release KOReader ends early, a second fragment and a device without a touch screen", function()
    local rs = settings({ default_highlight_action = "highlight" })
    local r = reader({ highlight_bypass_enabled = true }, rs)
    r.hl.clear_id = 7
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "", "a release KOReader ignores stays ignored")
    TestRunner:assertEqual(r.hl.long_hold_reached, false, "and leaves no long hold behind")
    r.hl.clear_id = nil
    r.hl.select_mode = true
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "extend,bypass",
        "the second fragment of Select and highlight is KOReader's own branch; it opens the menu itself")
    TestRunner:assertEqual(r.hl.select_mode, false)
    r = reader({ highlight_bypass_enabled = true }, rs, { no_touch = true })
    TestRunner:assertEqual(r.release({ text = "Morning came grey." }), "bypass")
    TestRunner:assertEqual(r.hl.long_hold_reached, false, "where KOReader's own reset does nothing, ours does")
end)

TestRunner:test("the plan: which switch takes a touch, and when KOReader must be handed a long hold", function()
    local on = LongPress.switches({ highlight_bypass_enabled = true })
    TestRunner:assertEqual(on.highlight_bypass, true)
    TestRunner:assertEqual(on.dictionary_bypass, false)
    TestRunner:assertEqual(on.short_words, 1)
    TestRunner:assertEqual(LongPress.switches(nil).short_words, 1)
    local passage = { held_word = false, as_word = false }
    TestRunner:assertEqual(LongPress.takes(passage, on), "bypass")
    TestRunner:assertEqual(LongPress.takes(passage, LongPress.switches({})), nil)
    TestRunner:assertEqual(LongPress.takes({ held_word = true, as_word = true }, LongPress.switches({ dictionary_bypass_enabled = true, highlight_bypass_enabled = true })),
        "word", "a word goes where a word goes, ahead of the highlight bypass")
    TestRunner:assertEqual(LongPress.takes({ as_word = true }, LongPress.switches({ short_selection_words = 3, highlight_bypass_enabled = true })), "lookup")
    TestRunner:assertEqual(LongPress.takes({ as_word = true }, on), "bypass", "with the count off one dragged word is a selection")

    local plan = LongPress.plan({ action = "ask" }, passage, on)
    TestRunner:assertEqual(plan.take, "bypass")
    TestRunner:assertEqual(plan.lift, false, "under Ask KOReader opens the menu itself")
    plan = LongPress.plan({ action = "translate" }, passage, on)
    TestRunner:assertEqual(plan.lift, true, "under any other action it is handed a long hold")
    plan = LongPress.plan({ action = "translate" }, { long = true }, on)
    TestRunner:assertEqual(plan.take, nil, "a real very long press is the reader's way to the menu")
    TestRunner:assertEqual(plan.lift, false)
    plan = LongPress.plan({ action = "translate", single_word = false }, { held_word = true, as_word = true }, on)
    TestRunner:assertEqual(plan.lift, false, "a held word KOReader looks up itself is left to it")
    plan = LongPress.plan({ action = "translate" }, passage, LongPress.switches({}))
    TestRunner:assertEqual(plan.lift, false, "nothing of ours on: KOReader's action")
end)

-- What the Setup Wizard asks with
TestRunner:test("what a held word brings up: read and set in one place", function()
    local function now(features) return LongPress.wordPlace(features) end
    TestRunner:assertEqual(now({}), "window", "as shipped")
    TestRunner:assertEqual(now({ dictionary_in_popup = true }), "popup")
    TestRunner:assertEqual(now({ dictionary_in_popup = true, dictionary_bypass_enabled = true }), "ai", "the bypass is asked first")
    local features = {}
    for _idx, step in ipairs({ { "popup", false }, { "ai", true }, { "ai", false }, { "window", true }, { "window", false }, { "popup", false } }) do
        TestRunner:assertEqual(LongPress.setWordPlace(features, step[1]), step[2], step[1] .. ": the bypass was turned over")
        TestRunner:assertEqual(now(features), step[1])
        TestRunner:assertEqual(features._dictionary_popup_decided, true, "the wizard has nothing left to ask")
        TestRunner:assertTrue(type(LongPress.wordPlaces({}, "the bypass")[step[1]]) == "string", "with its words")
    end
    features = { dictionary_in_popup = true }
    LongPress.setWordPlace(features, "ai")
    TestRunner:assertEqual(features.dictionary_in_popup, true, "a word that still goes to a dictionary goes where it went")
    -- its Long-press actions by the names of its own menu
    TestRunner:assertEqual(LongPress.actionLabel("select"), LongPress.ACTION_NAMES.select)
    TestRunner:assertEqual(LongPress.actionLabel("one_of_a_later_koreader"), "one_of_a_later_koreader")
end)

-- KOReader's own way by what it is set to now (B1196)
TestRunner:test("whether KOReader looks a held word up as it is set, and what its own way is then called", function()
    local DICTIONARY = "KOReader's Dictionary Window (default)"
    for _idx, case in ipairs({
        { {}, true }, { { action = "translate" }, true }, { { action = "ask", single_word = false }, true },
        { { action = "dictionary", single_word = true }, true },
        { { action = "translate", single_word = true }, false }, { { single_word = true }, false },
        { { action = "nothing" }, false }, { { action = "nothing", single_word = true }, false },
    }) do
        local state, looks_up = case[1], case[2]
        TestRunner:assertEqual(LongPress.looksUp(state), looks_up, tostring(_idx))
        local places = LongPress.wordPlaces(state, "Dictionary Bypass: Quick Define")
        TestRunner:assertEqual(places.window, looks_up and DICTIONARY
            or "As set in KOReader: " .. LongPress.actionLabel(state.action), tostring(_idx))
        TestRunner:assertEqual(places.ai, "Dictionary Bypass: Quick Define")
    end
end)

TestRunner:test("KOReader's own list of long-press actions: its table where it runs, in its order; ours without it", function()
    local RH = "apps/reader/modules/readerhighlight"
    local saved = package.loaded[RH]
    local function listed()
        local out = {}
        for i, choice in ipairs(LongPress.choices()) do out[i] = choice.id .. "=" .. choice.label end
        return table.concat(out, ", ")
    end
    package.loaded[RH] = nil
    TestRunner:assertEqual(#LongPress.choices(), #ACTIONS)
    for i, choice in ipairs(LongPress.choices()) do
        TestRunner:assertEqual(choice.id, ACTIONS[i])
        TestRunner:assertEqual(choice.label, LongPress.actionLabel(choice.id))
    end
    -- (a later KOReader: one more, and one by another name)
    package.loaded[RH] = { long_press_action = { { "Ask first", "ask" }, { "Read aloud", "speak" }, "no entry" } }
    TestRunner:assertEqual(listed(), "ask=Ask first, speak=Read aloud")
    TestRunner:assertEqual(LongPress.actionLabel("speak"), "Read aloud")
    package.loaded[RH] = { long_press_action = {} }
    TestRunner:assertEqual(#LongPress.choices(), #ACTIONS, "a table this file cannot read")
    package.loaded[RH] = saved
end)

TestRunner:test("Do nothing is the one setting no switch takes over, and the only one that is said", function()
    local cases = 0
    for _i, action in ipairs(ACTIONS) do
        for _j, single in ipairs({ false, true }) do
            for _k, kind in ipairs({ "highlight", "dictionary", "short", "page" }) do
                local block = LongPress.blocked(kind, { action = action, single_word = single })
                TestRunner:assertEqual(block ~= nil, action == "nothing", kind .. " under " .. action)
                cases = cases + 1
            end
        end
    end
    TestRunner:assertEqual(cases, 72)
    local defaults = LongPress.read(settings())
    TestRunner:assertEqual(defaults.action, "ask")
    TestRunner:assertEqual(defaults.single_word, false)
    local block = LongPress.blocked("highlight", { action = "nothing" })
    TestRunner:assertEqual(block.why, "nothing")
    TestRunner:assertEqual(block.fix.action, "ask")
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
    for _k, kind in ipairs({ "highlight", "dictionary", "short" }) do
        local s = settings({ default_highlight_action = "nothing", highlight_action_on_single_word = true, other_setting = "kept" })
        local view = { highlight = { disabled = true } }
        LongPress.apply(LongPress.blocked(kind, LongPress.read(s)).fix, s, view)
        TestRunner:assertEqual(LongPress.blocked(kind, LongPress.read(s)), nil, kind)
        TestRunner:assertEqual(s.data.default_highlight_action, "ask")
        TestRunner:assertEqual(view.highlight.disabled, false, kind .. ": the open reader's own flag")
        TestRunner:assertEqual(s.data.other_setting, "kept")
        TestRunner:assertEqual(s.data.highlight_action_on_single_word, true, kind .. ": the word switch is not ours to change")
    end
    -- with no book open there is no view
    local s = settings({ default_highlight_action = "nothing" })
    LongPress.apply({ action = "ask" }, s, nil)
    TestRunner:assertEqual(s.data.default_highlight_action, "ask")
end)

TestRunner:test("the notice: what is on, KOReader's setting by its own names, the question", function()
    local text = LongPress.notice("highlight", LongPress.blocked("highlight", { action = "nothing" }))
    TestRunner:assertTrue(text:find("The highlight bypass is on, but it cannot run yet.", 1, true) ~= nil)
    TestRunner:assertTrue(text:find("Taps and gestures → Long-press on text", 1, true) ~= nil, text)
    TestRunner:assertTrue(text:find('is on "Do nothing", so a long-press on text does nothing', 1, true) ~= nil, text)
    TestRunner:assertTrue(text:find('Set it to "Ask with popup dialog"?', 1, true) ~= nil, text)
    local parts = 0
    for _p in (text .. "\n\n"):gmatch("(.-)\n\n") do parts = parts + 1 end
    TestRunner:assertEqual(parts, 3, "three short paragraphs")
    for _j, kind in ipairs({ "highlight", "dictionary", "short" }) do
        local said = LongPress.notice(kind, LongPress.blocked(kind, { action = "nothing", single_word = true }))
        TestRunner:assertTrue(said:find("\u{2014}", 1, true) == nil, "no em dash")
        TestRunner:assertTrue(said:find("%%%d") == nil, "every value filled in: " .. said)
    end
    TestRunner:assertTrue(LongPress.notice("dictionary", { action = "nothing" }):find("The dictionary bypass is on", 1, true) ~= nil)
    TestRunner:assertTrue(LongPress.notice("short", { action = "nothing" }):find("Look Up Short Selections is on", 1, true) ~= nil)
    TestRunner:assertTrue(LongPress.notice("page", { action = "nothing" }):find("Read Pages as Images is on", 1, true) ~= nil)
end)

TestRunner:test("on the picture of a page: the bypasses take what they take of text, and nothing is looked up that nobody asked for", function()
    local word, short, passage = { held_word = true, as_word = true }, { as_word = true }, {}
    local function take(touch, features, single)
        return tostring(LongPress.onPicture({ action = "ask", single_word = single or false }, touch, LongPress.switches(features)))
    end
    local dictionary, highlight = { dictionary_bypass_enabled = true }, { highlight_bypass_enabled = true }
    local both = { dictionary_bypass_enabled = true, highlight_bypass_enabled = true }
    TestRunner:assertEqual(take(word, {}) .. " " .. take(passage, {}), "nil nil", "the menu")
    TestRunner:assertEqual(take(word, dictionary) .. " " .. take(passage, dictionary), "dictionary nil")
    -- KOReader looks a held word up itself: the highlight bypass gets it only where a held
    -- word is selected text to KOReader
    TestRunner:assertEqual(take(word, highlight) .. " " .. take(passage, highlight), "nil highlight")
    TestRunner:assertEqual(take(word, highlight, true), "highlight")
    TestRunner:assertEqual(take(word, both) .. " " .. take(passage, both), "dictionary highlight")
    -- a few words that count as one: the dictionary bypass's, or KOReader's own dictionary,
    -- which is a row of the menu there
    local counts = { short_selection_words = 3, highlight_bypass_enabled = true }
    TestRunner:assertEqual(take(short, counts), "nil")
    counts.dictionary_bypass_enabled = true
    TestRunner:assertEqual(take(short, counts) .. " " .. take(passage, counts), "dictionary highlight")
end)

package.loaded[AC_NAME], package.loaded[GD_NAME] = saved_action_cache, saved_gesture_detector
UIManager.scheduleIn = saved_schedule
_G.G_reader_settings = saved_global_settings

-- main.lua's two functions and the two gesture handlers, cut and run
local Recorder = require("ui_recorder")

local function plugin(reader_data, features)
    local AskGPT = assert(load(table.concat({
        "local UIManager, Notification, _, T, ActionService = ...",
        "local AskGPT = {}",
        cut("_longPressBlocks"),
        cut("warnIfLongPressBlocks"),
        cut("onKOAssistantToggleDictionaryBypass"),
        cut("onKOAssistantToggleHighlightBypass"),
        cut("bypassLabel"), cut("_bypassItems"), cut("dictionaryBypassItems"), cut("highlightBypassItems"),
        cut("longPressActionItems"),
        "return AskGPT",
    }, "\n"), "=main.lua (cut)"))(UIManager, Notification, _, require("ffi/util").template,
        require("koassistant.prompts.action_service"))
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

TestRunner:test("turned on under Do nothing: the notice, and Change It sets KOReader's action to Ask", function()
    local AskGPT, rs = plugin({ default_highlight_action = "nothing" })
    local view = { highlight = { disabled = true } }
    withReader(rs, view, function(ui)
        local after = 0
        local shown = AskGPT:warnIfLongPressBlocks("highlight", function() after = after + 1 end)
        TestRunner:assertEqual(shown, true)
        local box = ui:top()
        TestRunner:assertEqual(box._widget, "ui/widget/confirmbox")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Change It | Leave It")
        TestRunner:assertTrue(box.text:find('is on "Do nothing"', 1, true) ~= nil, box.text)
        TestRunner:assertEqual(rs.data.default_highlight_action, "nothing", "nothing changed before the tap")
        TestRunner:assertEqual(after, 0)
        ui:tap("Change It")
        TestRunner:assertEqual(rs.data.default_highlight_action, "ask")
        TestRunner:assertEqual(view.highlight.disabled, false, "the open book takes long-presses again")
        TestRunner:assertEqual(after, 1)
        TestRunner:assertEqual(AskGPT:_longPressBlocks("highlight"), nil)
    end)
end)

TestRunner:test("KOReader's own setting picked from ours: written as its menu writes it, with a book open and without", function()
    local row
    local function find(items)
        for _i, item in ipairs(items) do
            if item.id == "koreader_long_press" then row = item end
            if item.items then find(item.items) end
        end
    end
    find(require("koassistant.ui.settings_schema").items)
    TestRunner:assertEqual(row.callback, "longPressActionItems")
    for _i, view in ipairs({ { highlight = { disabled = false } }, false }) do
        local AskGPT, rs = plugin({ highlight_action_on_single_word = true })
        withReader(rs, view or nil, function(ui)
            TestRunner:assertEqual(row.text_func(AskGPT), "Long-press on text: Ask with popup dialog", "nothing set: KOReader's default")
            TestRunner:assertEqual(rs.writes, 0)
            local items = AskGPT:longPressActionItems()
            for i, id in ipairs(ACTIONS) do
                items[i].callback()
                TestRunner:assertEqual(rs.data.default_highlight_action, id)
                TestRunner:assertEqual(row.text_func(AskGPT), "Long-press on text: " .. LongPress.actionLabel(id))
                if view then TestRunner:assertEqual(view.highlight.disabled, id == "nothing", id .. ": the open book's own flag") end
                for j, item in ipairs(items) do
                    TestRunner:assertEqual(item.radio == true and item.checked_func(), i == j, id .. ": row " .. j)
                end
            end
            TestRunner:assertEqual(rs.data.highlight_action_on_single_word, true, "the word switch is KOReader's menu's")
            TestRunner:assertEqual(#ui.shown, 0, "nothing is said of a pick")
        end)
    end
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

TestRunner:test("a switch that can run shows nothing and goes on at once, whatever KOReader's action", function()
    local AskGPT, rs = plugin({ default_highlight_action = "highlight", highlight_action_on_single_word = true })
    withReader(rs, nil, function(ui)
        local after = 0
        local shown = AskGPT:warnIfLongPressBlocks("dictionary", function() after = after + 1 end)
        TestRunner:assertEqual(shown, false)
        TestRunner:assertEqual(ui:top(), nil)
        TestRunner:assertEqual(after, 1)
        TestRunner:assertEqual(AskGPT:warnIfLongPressBlocks("short"), false, "no function to run after is fine")
    end)
end)

TestRunner:test("the gestures: turned on under Do nothing shows the notice in place of the short one", function()
    local AskGPT, rs, stored = plugin({ default_highlight_action = "nothing", highlight_action_on_single_word = true })
    withReader(rs, { highlight = { disabled = true } }, function(ui)
        AskGPT:onKOAssistantToggleDictionaryBypass()
        TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, true)
        TestRunner:assertEqual(AskGPT.synced, 1)
        TestRunner:assertEqual(#ui.shown, 1)
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
        ui:tap("Change It")
        TestRunner:assertEqual(rs.data.default_highlight_action, "ask")
        TestRunner:assertEqual(rs.data.highlight_action_on_single_word, true, "KOReader's word switch is left as it is: the bypass takes the word either way")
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
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/notification", "KOReader on Highlight: the bypass runs, so the short notice")
        TestRunner:assertEqual(ui:top().text, "Highlight bypass: ON")
        TestRunner:assertEqual(rs2.data.default_highlight_action, "highlight")
    end)
    local Third, rs3 = plugin({ default_highlight_action = "nothing" })
    withReader(rs3, nil, function(ui)
        Third:onKOAssistantToggleHighlightBypass()
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
        TestRunner:assertTrue(ui:top().text:find("The highlight bypass is on", 1, true) ~= nil)
    end)
end)

TestRunner:test("the Settings rows ask when turned on, and never when turned off", function()
    local Schema = require("koassistant.ui.settings_schema")
    -- (the bypasses' switches too: each stands on a row with its action, and is a tile's own)
    local function row(id) return Schema:getItemById(id) end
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
    row("page_hold").on_change("no_text", fake, "off")
    TestRunner:assertEqual(table.concat(asked, ","), "dictionary,highlight,short,page")
    row("dictionary_bypass_enabled").on_change(false, fake)
    row("highlight_bypass_enabled").on_change(false, fake)
    row("short_selection_words").on_change(1, fake, 3)
    row("page_hold").on_change("off", fake, "always")
    UIManager.nextTick = saved_tick
    TestRunner:assertEqual(#asked, 4, "turning one off asks nothing")
end)

TestRunner:test("a bypass is one row that names its action; its list: Off, then the actions; a pick turns it on with that action, Off keeps the action", function()
    for _i, kind in ipairs({ "dictionary", "highlight" }) do
        local AskGPT, rs, stored = plugin({ default_highlight_action = "ask" })
        AskGPT.updateConfigFromSettings = function() end
        AskGPT.syncHighlightBypass = AskGPT.syncDictionaryBypass
        AskGPT.action_service = { getAction = function(_self, _context, id)
            if id == "explain" then return { id = id, text = "Explain" } end
        end }
        local key, shipped = kind .. "_bypass_action", kind == "dictionary" and "quick_define" or "translate"
        local function actions()
            local out = {}
            for _j, id in ipairs({ shipped, "wiki", "explain" }) do
                out[#out + 1] = { text = id, action_id = id,
                    checked_func = function() return (stored.features[key] or shipped) == id end }
            end
            return out
        end
        AskGPT.buildDictionaryBypassActionMenu, AskGPT.buildHighlightBypassActionMenu = actions, actions
        withReader(rs, nil, function(ui)
            local items = AskGPT[kind .. "BypassItems"](AskGPT)
            local function on()
                for _j, item in ipairs(items) do if item.checked_func() then return item.text end end
            end
            local name = kind == "dictionary" and "Dictionary Bypass: " or "Highlight Bypass: "
            TestRunner:assertEqual(AskGPT:bypassLabel(kind), name .. (kind == "dictionary" and "Quick Define" or "Translate"), "what it would run (that it is off: the box)")
            TestRunner:assertEqual(#items, 4)
            TestRunner:assertEqual(items[1].text, "Off")
            TestRunner:assertEqual(items[1].separator, true)
            TestRunner:assertEqual(on(), "Off", "as shipped: the action it would run is not ticked")
            items[4].callback()
            TestRunner:assertEqual(stored.features[kind .. "_bypass_enabled"], true)
            TestRunner:assertEqual(stored.features[key], "explain")
            TestRunner:assertEqual(on(), "explain")
            TestRunner:assertEqual(AskGPT:bypassLabel(kind), name .. "Explain")
            TestRunner:assertEqual(AskGPT.synced, 1, "it works at once")
            TestRunner:assertEqual(#ui.shown, 0, "KOReader's long press asks what to do: nothing to say")
            items[1].callback()
            TestRunner:assertEqual(stored.features[kind .. "_bypass_enabled"], false)
            TestRunner:assertEqual(stored.features[key], "explain", "for the day the box or a gesture turns it on again")
            TestRunner:assertEqual(AskGPT:bypassLabel(kind), name .. "Explain")
            TestRunner:assertEqual(on(), "Off")
            TestRunner:assertEqual(AskGPT.synced, 2)
            -- an action of the reader's that is gone
            stored.features[kind .. "_bypass_enabled"], stored.features[key] = true, "ui_gone"
            TestRunner:assertEqual(AskGPT:bypassLabel(kind), name .. "ui_gone (no longer exists)")
        end)
        -- turned on while a long press does nothing in KOReader: said once, not at each pick
        local Second, rs2, now = plugin({ default_highlight_action = "nothing" })
        Second.updateConfigFromSettings = function() end
        Second.syncHighlightBypass = Second.syncDictionaryBypass
        stored = now
        Second.buildDictionaryBypassActionMenu, Second.buildHighlightBypassActionMenu = actions, actions
        withReader(rs2, nil, function(ui)
            local items = Second[kind .. "BypassItems"](Second)
            items[2].callback()
            TestRunner:assertEqual(#ui.shown, 1)
            items[3].callback()
            TestRunner:assertEqual(#ui.shown, 1, "it was on")
            items[1].callback()
            TestRunner:assertEqual(#ui.shown, 1, "nor when it is turned off")
        end)
    end
end)

TestRunner:test("the panels' two bypass tiles say when they are on and not running, and ask at the tap", function()
    -- (what a tap does then is run in tests/unit/test_panels.lua)
    local PanelTiles = require("koassistant.ui.panel_tiles")
    for _i, tile in ipairs({ { "h_bypass", "highlight", "highlight_bypass_enabled", "syncHighlightBypass" },
        { "d_bypass", "dictionary", "dictionary_bypass_enabled", "syncDictionaryBypass" } }) do
        local def, asked, warned = PanelTiles.get(nil, tile[1]), nil, nil
        local stored = { features = {} }
        local fake = {
            settings = {
                readSetting = function(_self, key) return stored[key] end,
                saveSetting = function(_self, key, value) stored[key] = value end,
                flush = function() end,
            },
            _longPressBlocks = function(_self, kind) asked = kind return true end,
            warnIfLongPressBlocks = function(_self, kind, after) warned = kind after() end,
            [tile[4]] = function() end,
        }
        local reopened = 0
        local ctx = { plugin = fake, features = stored.features, close = function() end, reopen = function() reopened = reopened + 1 end }
        TestRunner:assertEqual(PanelTiles.words(def, ctx), def.name .. ": Off")
        def.tap(ctx)
        TestRunner:assertEqual(stored.features[tile[3]], true, tile[1] .. ": turned on")
        TestRunner:assertEqual(warned, tile[2], tile[1] .. ": the tap asks")
        TestRunner:assertEqual(reopened, 1, tile[1] .. ": the panel is shown again after the answer")
        TestRunner:assertEqual(PanelTiles.words(def, ctx), def.name .. ": On (not running)")
        TestRunner:assertEqual(asked, tile[2], tile[1] .. ": the label")
    end
end)

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
