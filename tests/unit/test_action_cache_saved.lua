-- What counts as saved of an action (ActionCache.hasSaved), and what the door of
-- an action does with it (AskGPT:_doorRefuses, B1066): a kind of data on Never
-- refuses at once only where nothing is saved to look at.
--
-- Run: lua tests/unit/test_action_cache_saved.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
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
print("  Unit Tests: what is saved of an action")
print(string.rep("=", 50))

local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
if not package.loaded["docsettings"] then
    package.loaded["docsettings"] = {
        getSidecarDir = function() return "/tmp" end,
        isHashLocationEnabled = function() return false end,
    }
end
local ActionCache = require("koassistant.artifacts.action_cache")

-- One book's store, as the readers below see it
local FILE = "/books/mock.epub"
local store = {}
local kept = {}
for name, fn in pairs({
    get = function(file, id) return file == FILE and store[id] or nil end,
    getSectionCount = function(file, prefix)
        local n = 0
        for key in pairs(file == FILE and prefix and store or {}) do
            if key:sub(1, #prefix) == prefix then n = n + 1 end
        end
        return n
    end,
    getXrayCheckpointCount = function(file) return file == FILE and store.versions or 0 end,
    getXrayLadderCount = function(file) return file == FILE and store.checkpoints or 0 end,
}) do
    kept[name] = ActionCache[name]
    ActionCache[name] = fn
end
local XRAY = { id = "xray", use_response_caching = true, cache_as_xray = true }
local SUMMARY = { id = "summarize_full_document", use_response_caching = true, cache_as_summary = true }
local ANALYSIS = { id = "analyze_full_document", use_response_caching = true, cache_as_analyze = true }
local NOTES = { id = "analyze_highlights", use_response_caching = true }
local function saved(action, book) return ActionCache.hasSaved(book or FILE, action, action.id) end
local TEXT = { result = "text" }

TestRunner:test("nothing saved, no book, or an action that keeps nothing", function()
    store = {}
    for _idx, action in ipairs({ XRAY, SUMMARY, ANALYSIS, NOTES }) do
        TestRunner:assertEqual(saved(action), false, action.id)
    end
    store = { xray = TEXT, explain = TEXT }
    TestRunner:assertEqual(ActionCache.hasSaved(nil, XRAY, "xray"), false)
    TestRunner:assertEqual(saved(XRAY, "/books/other.epub"), false, "another book's is not this one's")
    TestRunner:assertEqual(ActionCache.hasSaved(FILE, { id = "explain" }, "explain"), false)
    TestRunner:assertEqual(ActionCache.hasSaved(FILE, nil, "xray"), false)
end)

TestRunner:test("its own result, and the book's copy of a summary or an analysis", function()
    store = { analyze_highlights = TEXT }
    TestRunner:assertEqual(saved(NOTES), true)
    TestRunner:assertEqual(saved(XRAY), false)
    store = { analyze_highlights = {} }
    TestRunner:assertEqual(saved(NOTES), false, "a record with no result is nothing to look at")
    store = { [ActionCache.SUMMARY_CACHE_KEY] = TEXT }
    TestRunner:assertEqual(saved(SUMMARY), true)
    TestRunner:assertEqual(saved(ANALYSIS), false)
    store = { [ActionCache.ANALYZE_CACHE_KEY] = TEXT }
    TestRunner:assertEqual(saved(ANALYSIS), true)
    TestRunner:assertEqual(saved(SUMMARY), false)
end)

TestRunner:test("a result on a part of the book, and an X-Ray's versions with no X-Ray in use", function()
    store = { [ActionCache.getSectionPrefix("xray") .. "One"] = TEXT }
    TestRunner:assertEqual(saved(XRAY), true)
    TestRunner:assertEqual(saved(SUMMARY), false)
    store = { [ActionCache.getSectionPrefix("summarize_full_document") .. "One"] = TEXT }
    TestRunner:assertEqual(saved(SUMMARY), true)
    for _idx, key in ipairs({ "versions", "checkpoints" }) do
        store = { [key] = 2 }
        TestRunner:assertEqual(saved(XRAY), true, key)
        TestRunner:assertEqual(saved(SUMMARY), false, key .. " are an X-Ray's alone")
    end
end)

-- The door, cut from main.lua and run on a stand-in plugin whose needed kind is on Never
TestRunner:test("the door refuses only where there is nothing to look at", function()
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local from = assert(src:find("\nfunction AskGPT:_doorRefuses(", 1, true), "main.lua has the door's rule")
    local AskGPT = assert(load("local AskGPT = {}\n" .. src:sub(from + 1, assert(src:find("\nend\n", from, true)) + 4)
        .. "return AskGPT", "=main.lua (cut)"))()
    local asked = {}
    local never = true
    local p = setmetatable({ ui = { document = { file = FILE } },
        _checkRequirements = function(_self, action, file, provider)
            asked[#asked + 1] = table.concat({ action.id, file, tostring(provider) }, " ")
            return never
        end }, { __index = AskGPT })
    store = { xray = TEXT }
    TestRunner:assertEqual(p:_doorRefuses(XRAY, "xray"), false)
    TestRunner:assertEqual(#asked, 0, "nothing is shown to the reader")
    TestRunner:assertEqual(p:_doorRefuses(SUMMARY, SUMMARY.id, nil, "openai"), true)
    TestRunner:assertEqual(asked[1], "summarize_full_document " .. FILE .. " openai", "the open book, the run's own provider")
    TestRunner:assertEqual(p:_doorRefuses(XRAY, "xray", "/books/other.epub"), true)
    TestRunner:assertEqual(asked[2], "xray /books/other.epub nil", "the book it was asked for")
    never = false
    TestRunner:assertEqual(p:_doorRefuses(SUMMARY, SUMMARY.id), false, "allowed: as ever")
end)

for name, fn in pairs(kept) do ActionCache[name] = fn end
for name in pairs(package.loaded) do
    if not loaded_before[name] and (name:find("^koassistant%.") or name == "docsettings") then package.loaded[name] = nil end
end
TestRunner:summary()
return TestRunner.failed == 0
