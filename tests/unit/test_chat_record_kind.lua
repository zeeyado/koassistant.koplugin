-- Where a chat was started stays on its record through every save (B822).
--
-- A chat about an X-Ray entry is an ordinary chat of its book with a mark,
-- `launched_from = "xray_chat"`, and the X-Ray browser's X-Ray chats row lists
-- the chats that carry it (a chat about a saved result carries "artifact").
-- The store replaces a chat's record whole at every save, so every place that
-- builds the record has to hand the mark on. The two saves after a reply to a
-- chat CONTINUED from the chat list did not: the chat left the row at its
-- first reply (measured in the real app: 1 of 2 chats left on the row).
--
-- Here: every record a save builds, in the two files that build one, carries
-- the mark. The real-app run continues an X-Ray chat from the row and replies.
--
-- Run: lua tests/unit/test_chat_record_kind.lua  (or lua tests/run_tests.lua --unit)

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
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Where a chat was started stays on its record")
print(string.rep("=", 50))

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function count(src, needle)
    local n, from = 0, 1
    while true do
        local a, b = src:find(needle, from, true)
        if not a then return n end
        n, from = n + 1, b + 1
    end
end

TestRunner:test("a chat saved from its own window: every record carries the mark", function()
    local src = read("koassistant/ui/dialogs.lua")
    local records = count(src, "original_highlighted_text = metadata.original_highlighted_text,")
    TestRunner:assertEqual(records, 4, "the records the chat window's saves build")
    TestRunner:assertEqual(count(src, "launched_from = history.launched_from,"), records)
end)

TestRunner:test("a chat continued from the chat list: both saves after a reply carry it too", function()
    local src = read("koassistant/chat/chat_history_dialog.lua")
    local records = count(src, "control_state = chat_history_manager.captureControlState(config),")
    TestRunner:assertEqual(records, 2, "the records a continued chat's saves build")
    TestRunner:assertEqual(count(src, "launched_from = chat.launched_from or history.launched_from,"), records,
        "without it the chat leaves the X-Ray chats row at its first reply")
    -- and the mark is handed to the continued chat's history when it is opened
    TestRunner:assertTrue(src:find("launched_from = chat.launched_from,", 1, true) ~= nil)
    local history = read("koassistant/request/message_history.lua")
    TestRunner:assertTrue(history:find("history.launched_from = chat_metadata.launched_from", 1, true) ~= nil)
end)

return TestRunner:summary()
