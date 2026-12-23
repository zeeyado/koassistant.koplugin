-- Settings work per plugin instance (B602, 2026-11-05): every instance (the
-- file browser's, each book's) used to write and fsync the whole settings
-- file at its start, changed or not, then parse it a second time. Now the
-- first instance of a fresh home seeds the file once; a later instance that
-- changes nothing writes nothing and parses the file once, and at the app's
-- next start so does every instance, the first one too. KOReader's own
-- frontend headless, the plugin loaded by PluginLoader (boot.lua).
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")

-- The next start is this file again, in a process of its own on the home that
-- the first start seeded (the last lines start it)
local NEXT_START = os.getenv("KOA_NEXT_START") ~= nil

-- LuaSettings writes through util.writeToFile and reads through dofile
-- (frontend/luasettings.lua); both counted for the plugin's settings file
local writes, reads = 0, 0
local util = require("util")
local real_write = util.writeToFile
util.writeToFile = function(data, file, ...)
    if type(file) == "string" and file:find("koassistant_settings%.lua$") then writes = writes + 1 end
    return real_write(data, file, ...)
end
local real_dofile = dofile
dofile = function(path) -- luacheck: ignore
    if type(path) == "string" and path:find("koassistant_settings%.lua$") then reads = reads + 1 end
    return real_dofile(path)
end

S.fileManager()
S.check(S.plugin ~= nil, "the file browser's plugin instance")
S.note("the file browser instance: writes", writes, "reads", reads)
if NEXT_START then
    S.check(writes == 0, "a home seeded earlier: the first instance writes nothing")
else
    S.check(writes >= 1, "a fresh home: the first instance seeds the settings file")
end
S.closeFileManager()
local w1, r1 = writes, reads
S.note("after the file browser closed: writes", w1, "reads", r1)

S.open("Mock Series 3")
S.check(S.plugin ~= nil, "the reader's plugin instance")
S.check(writes == w1, string.format("the reader instance writes nothing at its start (%d writes)", writes - w1))
S.check(reads - r1 == 1, string.format("and parses the file once (%d reads)", reads - r1))
S.close()

local w2, r2 = writes, reads
S.open("Mock Series 2")
S.check(writes == w2, string.format("a second reader instance writes nothing either (%d writes)", writes - w2))
S.check(reads - r2 == 1, string.format("and parses the file once (%d reads)", reads - r2))

if not NEXT_START then
    S.close()
    local ended = false
    local out = io.popen("KOA_NEXT_START=1 " .. util.shell_escape({ "./luajit", arg[0] }) .. " 2>&1")
    for line in out:lines() do
        local verdict, what = line:match("^  (%u+) (.+)$")
        if verdict == "PASS" or verdict == "FAIL" then
            S.check(verdict == "PASS", "the app's next start: " .. what)
        elseif line:find("passed, %d+ failed$") then
            ended = true
        else
            print(line)
        end
    end
    out:close()
    S.check(ended, "the app's next start ran to its end")
end
S.finish()
