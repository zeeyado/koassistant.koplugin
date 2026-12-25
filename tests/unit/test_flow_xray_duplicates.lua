-- Flow test (docs/test_automation_plan.md, layer 1): the question about
-- possible duplicates after an update, and the review it opens (B1079). The
-- question said "2 possible duplicates" and the review listed thirty: every
-- pair, cut at thirty, the two not marked; and a new pair past the thirtieth
-- was never asked about. Now the question counts the new ones, the review
-- opens on those, and a row leads to all of them.
-- main.lua's question, cut from the source, and the real review
-- (xray_dedup.lua) with its dialogs recorded (tests/lib/ui_recorder.lua), on a
-- real X-Ray file in a temp folder.
--
-- Run: lua tests/unit/test_flow_xray_duplicates.lua  (or lua tests/run_tests.lua --unit)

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
print("  Flow Tests: possible duplicates after an update")
print(string.rep("=", 50))

local TMP = "/tmp/koassistant_duplicates_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
os.execute(string.format("mkdir -p %q", TMP))

-- Fresh modules over this file's stand-ins (the suite shares one Lua process)
local STANDINS = { "docsettings", "util", "luasettings" }
local kept_loaded, kept_settings = {}, _G.G_reader_settings
for name, module in pairs(package.loaded) do
    if name:find("^koassistant%.") then kept_loaded[name] = module end
end
for _idx, name in ipairs(STANDINS) do kept_loaded[name] = package.loaded[name] end
for name in pairs(kept_loaded) do package.loaded[name] = nil end
package.loaded["docsettings"] = {
    getSidecarDir = function(_self, path) return (path:gsub("%.epub$", "")) .. ".sdr" end,
    isHashLocationEnabled = function() return false end,
}
_G.G_reader_settings = {
    readSetting = function(_self, key, default) return key == "document_metadata_folder" and "doc" or default end,
    saveSetting = function() end, flush = function() end,
}
package.loaded["util"] = { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end }
package.loaded["luasettings"] = {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
}
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local ActionCache = require("koassistant.artifacts.action_cache")
local json = require("json")

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
local function cut(name)
    local s = assert(main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
    return main_src:sub(s + 1, assert(main_src:find("\nend\n", s, true)) + 4)
end
local AskGPT = assert(load("local UIManager, T, _, configuration = ...\nlocal AskGPT = {}\n"
    .. cut("maybeOfferDedupAsk") .. cut("_startXrayDedupFlow") .. "return AskGPT", "=main.lua (cut)"))(
    UIManager, require("ffi/util").template, function(text) return text end, { features = {} })

local seq = 0
-- A book whose X-Ray holds these people
local function book(names)
    seq = seq + 1
    local h = { file = TMP .. "/book" .. seq .. ".epub", plugin = setmetatable({ ui = {} }, { __index = AskGPT }) }
    function h:write(list)
        local characters = {}
        for i, name in ipairs(list) do characters[i] = { name = name, description = "d" } end
        assert(ActionCache.setXrayCache(self.file, json.encode({ type = "fiction", characters = characters }), 0.5, {}))
    end
    -- an update has landed: the question's words, nil when none is asked
    function h:ask()
        ui.stack = {}
        self.plugin:maybeOfferDedupAsk(self.file)
        local box = ui:top()
        return type(box) == "table" and tostring(box.text) or nil
    end
    function h.review()
        local box = ui:top()
        UIManager:close(box)
        box.ok_callback()
        return h.list()
    end
    -- the review on screen: its title, how many pairs, and its last rows
    function h.list()
        local n, last = 0, {}
        for _idx, text in ipairs(ui:texts()) do
            if text:find(" ↔ ", 1, true) then n = n + 1 else last[#last + 1] = text end
        end
        return tostring(ui:top().title) .. ": " .. n .. " rows, " .. table.concat(last, " | ")
    end
    h:write(names)
    return h
end
-- n people with a longer name each: n pairs
local function twins(n, from)
    local out = {}
    for i = from or 1, (from or 1) + n - 1 do
        out[#out + 1] = "Name" .. i
        out[#out + 1] = "Name" .. i .. " Long" .. i
    end
    return out
end
local function join(a, b)
    local out = {}
    for _idx, list in ipairs({ a, b }) do for _i, v in ipairs(list) do out[#out + 1] = v end end
    return out
end
local function test(name, fn)
    TestRunner:test(name, function()
        local ok, err = pcall(fn)
        ui.stack = {}
        if not ok then error(err, 0) end
    end)
end
local QUESTION = "The updated X-Ray has %d new possible duplicates (one entity under two names).\n\nReview them?"
local FOOT = "Merge two entities manually… | Close"

test("the question counts the new ones and the review opens on those, with a row for all", function()
    local h = book(twins(5))
    TestRunner:assertEqual(h:ask(), QUESTION:format(5))
    TestRunner:assertEqual(h.review(), "New possible duplicates (5): 5 rows, " .. FOOT, "every pair is new: no row for the rest")
    TestRunner:assertEqual(h:ask(), nil, "asked about once")
    -- the next update brings two more
    h:write(join(twins(5), twins(2, 11)))
    TestRunner:assertEqual(h:ask(), QUESTION:format(2))
    TestRunner:assertEqual(h.review(), "New possible duplicates (2): 2 rows, All possible duplicates (7)… | " .. FOOT)
    TestRunner:assertTrue(ui:has("Name11 ↔ Name11 Long11 (contained name)"), table.concat(ui:texts(), " | "))
    ui:tap("All possible duplicates (7)…")
    TestRunner:assertEqual(h.list(), "Possible duplicate entities (7): 7 rows, " .. FOOT)
end)

test("a pair past the thirtieth is asked about too, and the numbers are the whole ones", function()
    local h = book(twins(35))
    TestRunner:assertEqual(h:ask(), QUESTION:format(35))
    TestRunner:assertEqual(h.review(), "New possible duplicates (35): 30 rows, Showing the first 30: resolve some to see more | " .. FOOT)
    h:write(join(twins(35), twins(1, 41)))
    TestRunner:assertEqual(h:ask(), "The updated X-Ray may list the same entity twice: \"Name41\" and \"Name41 Long41\".\n\nReview the suggestion?")
    TestRunner:assertEqual(h.review(), "New possible duplicates (1): 1 rows, All possible duplicates (36)… | " .. FOOT)
    ui:tap("All possible duplicates (36)…")
    TestRunner:assertEqual(h.list(), "Possible duplicate entities (36): 30 rows, Showing the first 30: resolve some to see more | " .. FOOT)
end)

test("once the new ones are dealt with the review goes on with all of them", function()
    local h = book(twins(3))
    h:ask()
    h:write(join(twins(3), twins(1, 11)))
    h:ask()
    h.review()
    ui:tap("Name11 ↔ Name11 Long11 (contained name)")
    ui:tap("Never suggest this pair")
    ui:tap("Never merge")
    TestRunner:assertEqual(h.list(), "Possible duplicate entities (3): 3 rows, Never-merge pairs (1)… | " .. FOOT)
end)

-- ---------------------------------------------------------------- put back
ui:restore()
for name in pairs(package.loaded) do
    if name:find("^koassistant%.") then package.loaded[name] = nil end
end
for _idx, name in ipairs(STANDINS) do package.loaded[name] = nil end
for name, module in pairs(kept_loaded) do package.loaded[name] = module end
_G.G_reader_settings = kept_settings

TestRunner:summary()
return TestRunner.failed == 0
