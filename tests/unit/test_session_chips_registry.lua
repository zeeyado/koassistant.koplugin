--[[
Unit tests: Constants.resolveSessionChips — the toolbar's buttons: which ones, in which order.

Guards defaults_propagation_plan.md G1: chips were the ONLY membership list with no injection
pass, so every new chip needed a hand-written `_session_chips_*` migration and forgetting one
hid the chip from existing users forever. The registry replaces that; these tests pin the two
behaviors that must never regress — a NEW chip appears automatically, and a chip the user
deliberately turned OFF is never resurrected. And, since the order is the reader's (B744):
their order is kept, Send is a button of the same row that never goes, and every list stored
before that shows the row it showed. The list's screen: test_toolbar_buttons.lua.

Run: lua tests/unit/test_session_chips_registry.lua  (auto-discovered by run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

local TestRunner = require("test_runner"):new()
local Constants = require("koassistant.core.constants")

local CHIPS = Constants.SESSION_CHIP_IDS
local SEND = Constants.TOOLBAR_SEND
-- what the row shows as shipped: the chips, then Send
local ALL = Constants.toolbarIds()

local function contains(list, id)
    for _idx, v in ipairs(list) do if v == id then return true end end
    return false
end

local function count(list) return #list end
local function row(saved, dismissed) return table.concat(Constants.resolveSessionChips(saved, dismissed), " ") end
local SHIPPED = "domain web_search book_tools quick scope attach spoiler send"

TestRunner:test("as shipped: the chips in their order, then Send; anything but a list means as shipped", function()
    TestRunner:assertEqual(table.concat(ALL, " "), SHIPPED)
    TestRunner:assertEqual(row(nil), SHIPPED)
    TestRunner:assertEqual(row(false, {}), SHIPPED, "false is what Reset stores")
    TestRunner:assertEqual(row("domain"), SHIPPED)
    -- a list of the caller's own: the registry is never handed out
    Constants.resolveSessionChips(nil)[1] = "changed"
    TestRunner:assertEqual(row(nil), SHIPPED)
    TestRunner:assertEqual(count(CHIPS), 7)
end)

TestRunner:test("never customized -> every chip on", function()
    local got = Constants.resolveSessionChips(nil, nil)
    TestRunner:assertEqual(count(got), count(ALL), "all chips present")
    for _idx, id in ipairs(ALL) do
        TestRunner:assertTrue(contains(got, id), "contains " .. id)
    end
end)

TestRunner:test("NEW chip is auto-injected for an existing user (the G1 regression)", function()
    -- Simulates a saved list from before a chip existed: everything except the last id.
    local saved = {}
    for i = 1, #CHIPS - 1 do saved[i] = CHIPS[i] end
    local new_chip = CHIPS[#CHIPS]

    local got = Constants.resolveSessionChips(saved, nil)
    TestRunner:assertTrue(contains(got, new_chip),
        "a chip the user has never seen is injected without any migration")
    TestRunner:assertEqual(count(got), count(ALL), "membership is now complete")
end)

TestRunner:test("deliberately removed chip is NOT resurrected", function()
    local removed = ALL[2]
    local saved = {}
    for _idx, id in ipairs(CHIPS) do
        if id ~= removed then saved[#saved + 1] = id end
    end
    local got = Constants.resolveSessionChips(saved, { removed })
    TestRunner:assertFalse(contains(got, removed), "dismissed chip stays off")
    TestRunner:assertEqual(count(got), count(ALL) - 1, "only that chip is missing")
end)

TestRunner:test("removal + a separate new chip: one stays off, the other appears", function()
    local removed = CHIPS[1]
    local new_chip = CHIPS[#CHIPS]
    -- Saved list predates new_chip AND has `removed` turned off.
    local saved = {}
    for i = 1, #CHIPS - 1 do
        if CHIPS[i] ~= removed then saved[#saved + 1] = CHIPS[i] end
    end
    local got = Constants.resolveSessionChips(saved, { removed })
    TestRunner:assertFalse(contains(got, removed), "dismissed stays off")
    TestRunner:assertTrue(contains(got, new_chip), "unseen chip still injected")
end)

TestRunner:test("every list stored before the order was the reader's shows the row it showed", function()
    -- (each writer of those lists, the migrations and the old list, stored the shipped order)
    local wanted = {}
    for bits = 0, 2 ^ #CHIPS - 1 do
        local saved, off, shown = {}, {}, {}
        local left = bits
        for _idx, id in ipairs(CHIPS) do
            if left % 2 == 1 then saved[#saved + 1], shown[#shown + 1] = id, id else off[#off + 1] = id end
            left = math.floor(left / 2)
        end
        shown[#shown + 1] = SEND
        if row(saved, off) ~= table.concat(shown, " ") then wanted[#wanted + 1] = table.concat(shown, " ") end
    end
    TestRunner:assertEqual(table.concat(wanted, " / "), "", "those rows changed")
end)

TestRunner:test("the reader's order is kept, Send's place in it too", function()
    local mine = { "send", "attach", "scope", "spoiler", "quick", "web_search", "book_tools", "domain" }
    TestRunner:assertEqual(row(mine, {}), table.concat(mine, " "))
    TestRunner:assertEqual(row({ "attach", "send", "domain" }, { "web_search", "book_tools", "quick", "scope", "spoiler" }),
        "attach send domain", "with chips off")
    TestRunner:assertEqual(row({ "attach", "send", "attach", "domain", "send" },
        { "web_search", "book_tools", "quick", "scope", "spoiler" }), "attach send domain", "once each")
end)

TestRunner:test("a chip that comes later stands after the button shipped before it, wherever that one is", function()
    -- (Attach and Spoiler as if they came after this list was stored)
    TestRunner:assertEqual(row({ "send", "scope", "quick", "book_tools", "web_search", "domain" }),
        "send scope attach spoiler quick book_tools web_search domain")
    -- its neighbour is off: the nearest one before that which is on
    TestRunner:assertEqual(row({ "quick", "send", "web_search" }, { "domain", "book_tools", "scope" }),
        "quick attach spoiler send web_search")
    -- none before it: first
    TestRunner:assertEqual(row({ "send", "spoiler" }, { "web_search", "book_tools", "quick", "scope", "attach" }),
        "domain send spoiler")
end)

TestRunner:test("the whole order, for a box with chips of its own: each hidden one where it would come back to", function()
    -- (the Reply box asks without the dismissed list: ChatGPTViewer.replyRows)
    TestRunner:assertEqual(row({ "send", "attach", "quick" }), "domain web_search book_tools send attach spoiler quick scope")
    TestRunner:assertEqual(row(nil), SHIPPED)
end)

TestRunner:test("Send never goes, whatever the lists say", function()
    TestRunner:assertEqual(row({}, { "domain", "web_search", "book_tools", "quick", "scope", "attach", "spoiler", "send" }),
        "send")
    TestRunner:assertEqual(row({ "domain" }, { "web_search", "book_tools", "quick", "scope", "attach", "spoiler", "send" }),
        "domain send", "an old list has none: its place is the end")
end)

TestRunner:test("which side Send is on: the toolbar's first half is the left", function()
    local first = Constants.toolbarSendFirst
    TestRunner:assertEqual(first(nil), false, "as shipped: the end of the row")
    TestRunner:assertEqual(first(false, {}), false)
    local function at(place, n)
        local saved, off = {}, {}
        for i, id in ipairs(CHIPS) do
            if i < n then saved[#saved + 1] = id else off[#off + 1] = id end
        end
        table.insert(saved, place, SEND)
        return first(saved, off)
    end
    TestRunner:assertEqual(at(1, 8), true)
    TestRunner:assertEqual(at(4, 8), true, "the fourth of eight")
    TestRunner:assertEqual(at(5, 8), false, "the fifth of eight")
    TestRunner:assertEqual(at(8, 8), false)
    TestRunner:assertEqual(at(1, 2), true)
    TestRunner:assertEqual(at(2, 2), false)
    TestRunner:assertEqual(at(2, 3), false, "the middle of three is no first half")
    TestRunner:assertEqual(at(1, 1), false, "alone: as shipped")
end)

TestRunner:test("unknown/retired ids in a saved list are dropped", function()
    local saved = { "domain", "a_chip_we_deleted" }
    local got = Constants.resolveSessionChips(saved, nil)
    TestRunner:assertFalse(contains(got, "a_chip_we_deleted"), "stale id not rendered")
    TestRunner:assertTrue(contains(got, "domain"), "valid id kept")
end)

TestRunner:test("empty saved list with all dismissed -> no chips, Send alone", function()
    local dismissed = {}
    for _idx, id in ipairs(CHIPS) do dismissed[#dismissed + 1] = id end
    TestRunner:assertEqual(row({}, dismissed), SEND, "user can turn every chip off")
end)

TestRunner:test("stored and read again it is the same row, whatever is off and wherever Send stands", function()
    for _idx, shown in ipairs({ ALL, { "send", "scope", "domain" }, { SEND }, { "attach", SEND } }) do
        local stored = Constants.toolbarToStore(shown)
        TestRunner:assertEqual(row(stored.session_chips, stored._dismissed_session_chips), table.concat(shown, " "))
        TestRunner:assertEqual(#stored._dismissed_session_chips, #ALL - #shown, "what is off is named, or it would come back")
        TestRunner:assertFalse(contains(stored._dismissed_session_chips, SEND), "Send is never off")
    end
end)

local ok = TestRunner:summary()
return ok
