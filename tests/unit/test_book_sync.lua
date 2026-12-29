--[[
Unit tests: koassistant/storage/book_sync.lua (sync between devices, B506): what
becomes of a saved result, an X-Ray, a corrected name that two devices changed
before they synced. Nothing a reader made or paid for goes. And a sync that goes on
beside the app: a book that is deleted, a chat that is open, something written while a
file is on its way. (The chats' rule: test_sync_join.lua. The stores on disk and the
whole way: tests/scenarios/s75.)

Run: lua tests/run_tests.lua --unit
]]

do
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
require("mock_koreader")

-- A stand-in that tells one text from another, put back at the end
local saved_sha2 = package.loaded["ffi/sha2"]
package.loaded["ffi/sha2"] = { md5 = function(s)
    local a, b = 7, 11
    for i = 1, #s do
        a = (a * 31 + s:byte(i)) % 4294967291
        b = (b * 131 + s:byte(i)) % 4294967279
    end
    return string.format("%08x%08x%016x", a, b, #s)
end }
local LOADED = { "docsettings", "luasettings", "util", "koassistant.storage.sync_join", "koassistant.storage.book_sync",
    "koassistant.storage.sync_choice", "koassistant.artifacts.action_cache", "koassistant.storage.doc_settings" }
local saved = {}
for _idx, name in ipairs(LOADED) do saved[name], package.loaded[name] = package.loaded[name], nil end
package.loaded["docsettings"], package.loaded["luasettings"], package.loaded["util"] = {}, {}, {}
package.loaded["koassistant.storage.doc_settings"] = {
    resolve = function() return { readSetting = function() return { title = "The Ferry" } end } end,
    effectiveProps = function(props) return props end,
}
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSync = require("koassistant.storage.book_sync")
local results, ahead = BookSync._parts.results, BookSync._parts.ahead

local TestRunner = require("test_runner"):new()
print("")
print("  [sync between devices: what both devices changed]")

local CTX = { path = "/books/ferry.epub", left = {} }
local function only(t)
    local id, record = next(t or {})
    TestRunner:assertEqual(next(t or {}, id), nil, "one record beside")
    return id, record
end

TestRunner:test("a result made twice: the one that reaches further stays, the other becomes a pinned answer", function()
    local mine = { result = "Until the landing.", progress_decimal = 0.4, timestamp = 900 }
    local theirs = { result = "Until the ferry.", progress_decimal = 0.2, timestamp = 950, model = "m", used_book_text = true,
        used_highlights = true }
    for _i, order in ipairs({ { mine, theirs }, { theirs, mine } }) do
        local stays, beside = results.settle(CTX, "r:recap", order[1], order[2])
        TestRunner:assertEqual(stays, mine)
        local id, pin = only(beside)
        TestRunner:assertEqual(id:sub(1, 2), "p:")
        TestRunner:assertEqual(pin.result, "Until the ferry.")
        TestRunner:assertEqual(pin.name, ActionCache.ARTIFACT_NAMES.recap .. " (other version)")
        -- what it was made of goes with it: a later question to an AI asks by it
        TestRunner:assertTrue(pin.used_book_text and pin.used_highlights, "its stamps")
    end
    -- equal reach: the newer one
    theirs.progress_decimal = 0.4
    TestRunner:assertEqual((results.settle(CTX, "r:recap", mine, theirs)), theirs)
end)

TestRunner:test("a section made twice: two sections. A quiz and an AI Wiki entry: the newer one alone", function()
    local a = { result = "A", full_document = true, timestamp = 2, scope_label = "Chapter 1" }
    local b = { result = "B", full_document = true, timestamp = 1, scope_label = "Chapter 1" }
    local key = "r:" .. ActionCache.SECTION_PREFIXES.summary .. "Chapter 1"
    local stays, beside = results.settle(CTX, key, a, b)
    local id, second = only(beside)
    TestRunner:assertEqual(stays, a)
    TestRunner:assertEqual(id:sub(1, #key + 1), key .. "-")
    TestRunner:assertEqual(second.scope_label, "Chapter 1 (other version)")
    TestRunner:assertEqual(b.scope_label, "Chapter 1", "the record itself is untouched")
    for _i, other in ipairs({ "r:quiz", "r:" .. ActionCache.WIKI_PREFIX .. "characters:Ada" }) do
        stays, beside = results.settle(CTX, other, b, a)
        TestRunner:assertEqual(stays, a)
        TestRunner:assertEqual(beside, nil)
    end
end)

TestRunner:test("an X-Ray that replaces this device's own keeps that one among the earlier versions", function()
    local mine = { result = "{}", progress_decimal = 0.3, timestamp = 5 }
    local theirs = { result = "{}", progress_decimal = 0.6, timestamp = 4 }
    local ctx = { path = CTX.path, left = {} }
    TestRunner:assertEqual(results.settle(ctx, "x:xray", mine, theirs), theirs)
    TestRunner:assertEqual(ctx.replaces_own, true)
    ctx = { path = CTX.path, left = {} }
    TestRunner:assertEqual(results.settle(ctx, "x:xray", theirs, mine), theirs)
    TestRunner:assertEqual(ctx.replaces_own, nil)
end)

TestRunner:test("an X-Ray is the same X-Ray whatever the books of a group gave it, and whenever it was written", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local json = require("json")
    local function xray(text, carried, time)
        return { progress_decimal = 0.5, timestamp = time, result = json.encode({ type = "fiction",
            characters = { { name = "Ada", description = text } }, [XrayParser.DORMANT_KEY] = carried }) }
    end
    local a = results.print("x:xray", xray("The ferryman's sister.", nil, 1))
    TestRunner:assertEqual(results.print("x:xray", xray("The ferryman's sister.", { { name = "Bo" } }, 2)), a)
    TestRunner:assertTrue(results.print("x:xray", xray("The keeper of the lamp.", nil, 1)) ~= a, "an entry's text")
    local further = xray("The ferryman's sister.", nil, 1)
    further.progress_decimal = 0.7
    TestRunner:assertTrue(results.print("x:xray", further) ~= a, "how far it reaches")
end)

TestRunner:test("which version built ahead shows is each device's own matter", function()
    local ladder = { { result = "{\"v\":1}", progress_decimal = 0.2, timestamp = 1 },
        { result = "{\"v\":2}", progress_decimal = 0.4, timestamp = 2 } }
    local saved_ladder = ActionCache.getXrayLadder
    ActionCache.getXrayLadder = function() return ladder end
    TestRunner:assertTrue(results.same(CTX, "x:xray", ladder[1], ladder[2]), "both have them all")
    TestRunner:assertEqual(results.same(CTX, "x:xray", ladder[1], { result = "{\"v\":3}", progress_decimal = 0.5, timestamp = 3 }), false)
    TestRunner:assertEqual(results.same(CTX, "x:xray", ladder[1], { result = "{\"v\":9}", progress_decimal = 0.4, timestamp = 9 }), false,
        "one that was corrected since is news")
    TestRunner:assertEqual(results.same(CTX, "r:recap", ladder[1], ladder[2]), false)
    ActionCache.getXrayLadder = saved_ladder
end)

TestRunner:test("two lists of versions built ahead: the longer one, and what the other has before and after it", function()
    local function list(who, ...)
        local rungs = {}
        for i, at in ipairs({ ... }) do rungs[i] = { progress_decimal = at, result = who .. at, timestamp = 1 } end
        return { rungs = rungs }
    end
    -- Both devices come to the same one, whichever is asked
    local function joined(a, b)
        local out = {}
        for i, pair in ipairs({ { a, b }, { b, a } }) do
            local names = {}
            for _idx, rung in ipairs(ahead.settle(CTX, "ladder", pair[1], pair[2]).rungs) do names[#names + 1] = rung.result end
            out[i] = table.concat(names, " ")
        end
        TestRunner:assertEqual(out[1], out[2])
        return out[1]
    end
    TestRunner:assertEqual(joined(list("a", 0.2), list("b", 0.2, 0.6)), "b0.2 b0.6")
    TestRunner:assertEqual(joined(list("a", 0.3, 0.4, 0.5), list("b", 0.2, 0.6)), "b0.2 a0.3 a0.4 a0.5 b0.6")
    TestRunner:assertEqual(joined(list("a", 0.2, 0.4), list("b", 0.3, 0.6)), "a0.2 b0.3 b0.6", "as many: the one that goes further")
    TestRunner:assertEqual(joined(list("a", 0.2, 0.4), list("b", 0.201, 0.404)), "b0.201 b0.404", "one at the same place is no other one")
end)

TestRunner:test("a name corrected in two places: both corrections, this device's word where one can count", function()
    local both = results.settle(CTX, "n:Ada", { add = { "Miss A" }, capitals = true }, { add = { "Adie", "Miss A" }, capitals = false, ignore = { "Ad" } })
    TestRunner:assertEqual(table.concat(both.add, ","), "Miss A,Adie")
    TestRunner:assertEqual(both.capitals, true)
    TestRunner:assertEqual(both.ignore[1], "Ad")
end)

TestRunner:test("a kind of record this version does not know is left alone", function()
    local store = BookSync.store(BookSync.GENERAL, "results", { parts = {} }, {})
    TestRunner:assertEqual(store.how.leave("p:pin_1"), false)
    TestRunner:assertEqual(store.how.leave("z:from-a-newer-version"), true)
    TestRunner:assertEqual(BookSync.thing("results", "n:Ada"), nil, "and what goes along unnamed is not counted")
end)

-- ── How a record names a book ───────────────────────────────────────────────

local HOME = os.tmpname()
os.remove(HOME)
HOME = HOME .. "_names"
os.execute("mkdir -p '" .. HOME .. "'")
local function put(name, text)
    local f = assert(io.open(HOME .. "/" .. name, "w"))
    f:write(text)
    f:close()
    return HOME .. "/" .. name
end
local json = require("json")
local PinnedManager = require("koassistant.artifacts.pinned_manager")
local NONE = HOME .. "/no such file"
local held = { chats = {}, entries = {}, rungs = {}, pins = {} }  -- what the book has on this device
local stood = {}
local function stand(t, name, value) stood[#stood + 1] = { t, name, t[name] }; t[name] = value end
for _idx, name in ipairs({ "getPath", "getUserAliasesPath", "getXrayLadderPath" }) do
    stand(ActionCache, name, function() return NONE end)
end
stand(ActionCache, "allEntries", function()
    local out = {}
    for key, entry in pairs(held.entries) do out[key] = entry end
    return out
end)
stand(ActionCache, "getUserAliases", function() return {} end)
stand(ActionCache, "getXrayLadder", function() return held.rungs end)
stand(ActionCache, "saveXrayLadder", function(_path, rungs) held.rungs = rungs; return true end)
stand(ActionCache, "putEntries", function(_path, entries)
    for key, entry in pairs(entries) do held.entries[key] = entry end
    return true
end)
stand(PinnedManager, "getPath", function() return NONE end)
stand(PinnedManager, "getPinnedForDocument", function() return held.pins end)
stand(package.loaded, "koassistant.chat.chat_history_manager", {
    new = function(self) return self end,
    storeFile = function() return NONE end,
    readStore = function() return held.chats end,
    writeStore = function(_self, _path, chats_now) held.chats = chats_now; return true end,
})
stand(package.loaded, "datastorage", { getSettingsDir = function() return HOME end })
local written
stand(package.loaded, "dump", function(t) written = t; return "{}" end)
stand(package.loaded["util"], "makePath", function() end)
stand(package.loaded["util"], "partialMD5", function(path)
    local f = assert(io.open(path))
    local text = f:read("*a")
    f:close()
    return "md5" .. text
end)
BookSync.forgetDevice()

local TOKEN = "/koassistant.book/"
local VOL2 = put("Vol 2.epub", "two")
local GONE = HOME .. "/Shelf/Vol 1.epub"  -- deleted before this device ever looked at it

-- As KOReader's encoder writes it, "/" as "\/"
-- @param lines_only boolean|nil without the carried list, as an older version sent it in a chat
local function xrayJSON(file, lines_only)
    file = file:gsub('["\\]', "\\%0"):gsub("/", "\\/")
    return '{"type":"fiction","characters":[{"name":"Ada","aliases":["\\/\\u02c8e\\u026ad\\u0259\\/"],"description":"See \\"\\/etc\\/hosts\\".",'
        .. '"background": [{"source":"Vol 1","text":"She rowed.","file": "' .. file .. '"}]}]' .. (lines_only and "}"
        or ',"__dormant":[{"name":"\\/etc\\/hosts","category":"characters","source":"Vol 1","file":"' .. file .. '"}]}')
end
-- All it says, as text
local function words(value)
    if type(value) ~= "table" then return (tostring(value):gsub("\\/", "/")) end
    local out = {}
    for key, v in pairs(value) do out[#out + 1] = words(key) .. "=" .. words(v) end
    table.sort(out)
    return table.concat(out, "\n")
end
local function sent(part) return BookSync.store(VOL2, part, { parts = {} }, {}).read() end
local function received(part, records) return BookSync.store(VOL2, part, { parts = {} }, {}).apply(records) end
local function deleted(name, text)
    local path = put(name, text)
    BookSync.codeOf(path)
    os.remove(path)
    return path
end
local function chatFrom(file)
    return { title = "Ada", timestamp = 1, messages = { { role = "user", content = "Who is she?" } },
        launch_context = { title = "Vol 1", file = file } }
end

TestRunner:test("nothing that goes to the cloud folder has a path in it, whether the books are there or not", function()
    for _idx, file in ipairs({ GONE, VOL2, deleted("Vol 3.epub", "three") }) do
        local chat = chatFrom(file)
        chat.metadata = { launch_context = { file = file }, books_info = { { title = "Vol 2", file = VOL2 }, { title = "Vol 1", file = file } } }
        held = { chats = { c = chat }, pins = { { id = "p", result = xrayJSON(file), document_path = file } },
            entries = { [ActionCache.XRAY_CACHE_KEY] = { result = xrayJSON(file), merged_from = { { title = "Vol 1", file = file } } },
                [ActionCache.SECTION_PREFIXES.xray .. "One"] = { result = xrayJSON(file, true) } },
            rungs = { { result = xrayJSON(file), progress_decimal = 0.2, merged_from = { { file = file } } } } }
        -- (a notebook's text without the lines that have one: test_notebook_sync.lua)
        for _jdx, part in ipairs({ "chats", "ahead", "results" }) do
            local records = sent(part)
            TestRunner:assertTrue(next(records) ~= nil, part .. ": something goes")
            TestRunner:assertEqual(words(records):find(HOME, 1, true), nil, part .. ": no path of this device's")
        end
        -- one book has one name everywhere, and an X-Ray's JSON is whole
        local token = sent("chats").c.launch_context.file
        TestRunner:assertEqual(token:sub(1, #TOKEN), TOKEN)
        local xray = sent("results")["x:xray"]
        TestRunner:assertEqual(xray.merged_from[1].file, token)
        local data = json.decode(xray.result)
        TestRunner:assertEqual(data.__dormant[1].file, token)
        TestRunner:assertEqual(data.characters[1].background[1].file, token)
        TestRunner:assertEqual(json.decode(sent("ahead").ladder.rungs[1].result).__dormant[1].file, token)
        TestRunner:assertEqual(xray.result, xrayJSON(token), "nothing else of the text changed")
        TestRunner:assertEqual(sent("results")["r:" .. ActionCache.SECTION_PREFIXES.xray .. "One"].result, xrayJSON(token, true))
    end
end)

TestRunner:test("a deleted book keeps the name it had: another device with that book finds its own copy", function()
    local file = put("Vol 4.epub", "four")
    held = { chats = { c = chatFrom(file) } }
    local before = sent("chats").c
    TestRunner:assertEqual(before.launch_context.file, TOKEN .. "md5four")
    os.remove(file)
    TestRunner:assertEqual(sent("chats").c.launch_context.file, TOKEN .. "md5four", "gone since the last look")
    BookSync.saveDevice({ [VOL2] = true })
    TestRunner:assertEqual(written.codes[file], nil, "a look at every book lets go of it")
    TestRunner:assertEqual(written.gone[file], "md5four")
    TestRunner:assertEqual(BookSync._parts.chats.print("c", sent("chats").c), BookSync._parts.chats.print("c", before),
        "so an unchanged chat stays an unchanged chat")
    -- what comes back names it by the path it had here
    held.chats = {}
    TestRunner:assertTrue(received("chats", { c = before }))
    TestRunner:assertEqual(held.chats.c.launch_context.file, file)
    -- the book again, under another name: that is the one
    local copy = put("Vol 4 (copy).epub", "four")
    BookSync.codeOf(copy)
    received("chats", { c = before })
    TestRunner:assertEqual(held.chats.c.launch_context.file, copy)
    -- another book under the old name: what names that place means this one now
    put("Vol 4.epub", "another")
    TestRunner:assertEqual(BookSync.codeOf(file), "md5another")
    TestRunner:assertEqual(BookSync.device().gone[file], nil)
    -- a look in a child process says so too
    os.remove(file)
    BookSync.saveDevice({ [VOL2] = true })
    TestRunner:assertEqual(BookSync.device().gone[file], "md5another")
    BookSync.learn({ [file] = { "md5five", 1, 1 } })
    TestRunner:assertEqual(BookSync.device().gone[file], nil)
end)

TestRunner:test("a book that comes back under its real code changes no chat and no pin: one deleted elsewhere stays deleted", function()
    local file = HOME .. "/Vol 5.epub"
    local function records()
        held = { entries = {}, chats = { c = chatFrom(file) }, pins = { { id = "p", result = xrayJSON(file), document_path = VOL2 } } }
        held.chats.c.metadata = { books_info = { { title = "Vol 5", file = file } } }
        return { chats = sent("chats"), results = sent("results") }
    end
    local before = records()
    TestRunner:assertEqual(before.chats.c.launch_context.file:sub(1, #TOKEN + 5), TOKEN .. "gone-", "never seen here")
    put("Vol 5.epub", "five")
    local after = records()
    TestRunner:assertEqual(after.chats.c.launch_context.file, TOKEN .. "md5five")
    for part, id in pairs({ chats = "c", results = "p:p" }) do
        local kind = BookSync._parts[part]
        local old, new = kind.print(id, before[part][id]), kind.print(id, after[part][id])
        TestRunner:assertEqual(old, new, part)
        local how = { print = kind.print, settle = function() error("nothing to settle") end }
        local r = require("koassistant.storage.sync_join").join({ [id] = after[part][id] }, {}, { [id] = { old, old } }, how)
        TestRunner:assertEqual(r.apply[id], false, part .. ": deleted there, so it goes here")
    end
    -- what an earlier version sent with a path in it is another one still: it is sent anew
    local kind = BookSync._parts.chats
    TestRunner:assertTrue(kind.print("c", chatFrom(file)) ~= kind.print("c", chatFrom(TOKEN .. "md5five")))
end)

TestRunner:test("a book that is there and was only not looked at is not taken for a deleted one", function()
    local file = put("Card.epub", "card")
    BookSync.codeOf(file)
    BookSync.saveDevice({ [VOL2] = true })
    TestRunner:assertEqual(BookSync.device().codes[file], nil)
    TestRunner:assertEqual(BookSync.device().gone[file], nil)
    TestRunner:assertEqual(BookSync.codeOf(file), "md5card")
end)

TestRunner:test("a book of another device that is not here keeps its token, there and back", function()
    local token = TOKEN .. "md5of-another-device"
    held = { chats = {}, entries = {} }
    received("chats", { c = chatFrom(token) })
    TestRunner:assertEqual(held.chats.c.launch_context.file, token)
    TestRunner:assertEqual(sent("chats").c.launch_context.file, token)
    received("results", { ["r:recap"] = { result = xrayJSON(token) } })
    TestRunner:assertEqual(held.entries.recap.result, xrayJSON(token))
end)

TestRunner:test("a text that only looks like a path stays word for word, though such a file is there", function()
    local place = "/body/DocFragment[3]/body/p[2]/text().5"
    local answer = 'Put it there: {"file": "/etc/hosts", "background": "/etc/hosts"}, or say "/etc/hosts".'
    held = { rungs = {}, pins = { { id = "p", result = "/etc/hosts", user_prompt = "/etc/hosts" } },
        chats = { c = { timestamp = 1, original_highlighted_text = "/etc/hosts", title = "/etc/hosts",
            messages = { { role = "user", content = "/etc/hosts" }, { role = "assistant", content = answer } } } },
        entries = { recap = { result = answer, progress_xpointer = place },
            [ActionCache.XRAY_CACHE_KEY] = { result = xrayJSON(VOL2), progress_xpointer = place } } }
    local chat = sent("chats").c
    TestRunner:assertEqual(words(chat), words(held.chats.c))
    local got = sent("results")
    TestRunner:assertEqual(got["r:recap"].result, answer)
    TestRunner:assertEqual(got["r:recap"].progress_xpointer, place)
    TestRunner:assertEqual(got["x:xray"].progress_xpointer, place)
    TestRunner:assertEqual(words(got["p:p"]), words(held.pins[1]))
end)

TestRunner:test("a chat of an older version about an X-Ray: the paths in its first message stay here", function()
    local function first(file)
        return 'What the X-Ray says ("so far"/"as read"):\n' .. xrayJSON(file, true) .. "\n\nThe text: \"/etc/hosts\"."
    end
    -- (whether this device knows the book or not, and on another one that got it from here)
    for _idx, file in ipairs({ GONE, VOL2, "/mnt/other/Vol 1.epub" }) do
        held = { chats = { c = { timestamp = 1, messages = { { role = "user", content = first(file), is_context = true },
            { role = "assistant", content = "She rowed." } } } } }
        TestRunner:assertEqual(sent("chats").c.messages[1].content, first(""))
        TestRunner:assertEqual(held.chats.c.messages[1].content, first(file), "here it stays as it is")
    end
    -- gone on with on another device and back here; then an older backup has it with the path
    local back, older = sent("chats").c, held.chats.c
    back.timestamp = 2
    back.messages[3], back.messages[4] = { role = "user", content = "And then?" }, { role = "assistant", content = "Home." }
    local stays, beside = BookSync._parts.chats.settle({}, "c", back, older, {})
    TestRunner:assertEqual(#stays.messages, 4)
    TestRunner:assertEqual(beside, nil, "one chat, not two")
    older.messages[1].content = "Something else."
    stays, beside = BookSync._parts.chats.settle({}, "c", back, older, {})
    TestRunner:assertTrue(stays and beside ~= nil, "two that say different things stay two")
end)

TestRunner:test("a quote or a backslash in a file's name: the X-Ray's JSON stays whole, both ways", function()
    local odd = put('The "Best" \\ of.epub', "odd")
    held = { rungs = { { result = xrayJSON(odd), progress_decimal = 0.2 } } }
    local records = sent("ahead")
    TestRunner:assertEqual(records.ladder.rungs[1].result, xrayJSON(TOKEN .. "md5odd"))
    held.rungs = {}
    TestRunner:assertTrue(received("ahead", records))
    TestRunner:assertEqual(json.decode(held.rungs[1].result).__dormant[1].file, odd)
    TestRunner:assertEqual(held.rungs[1].result, xrayJSON(odd))
end)

TestRunner:test("a backup is this device's: a book that is gone keeps its path in it, a message every word", function()
    local first = "X-Ray: " .. xrayJSON(GONE)
    held = { rungs = {}, chats = { c = { timestamp = 1, messages = { { role = "user", content = first } }, launch_context = { file = GONE } } },
        entries = { [ActionCache.XRAY_CACHE_KEY] = { result = xrayJSON(GONE) } }, pins = {} }
    local records = BookSync.records(VOL2, "chats")
    TestRunner:assertEqual(records.c.launch_context.file, GONE)
    TestRunner:assertEqual(records.c.messages[1].content, first)
    TestRunner:assertEqual(BookSync.records(VOL2, "results")["x:xray"].result, xrayJSON(GONE))
end)

-- ── A sync goes on beside the app ───────────────────────────────────────────

local SyncJoin, SyncChoice = require("koassistant.storage.sync_join"), require("koassistant.storage.sync_choice")
local function dumped(v)
    if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
    local out = {}
    for key, value in pairs(v) do out[#out + 1] = "[" .. dumped(key) .. "]=" .. dumped(value) end
    return "{" .. table.concat(out, ",") .. "}"
end
stand(package.loaded, "dump", dumped)
-- What this device is doing: chats open in a window, chats with an answer on its way, the book
-- whose X-Ray is being built or updated
local doing = { open = {}, waits = {} }
stand(package.loaded["ui/uimanager"], "_window_stack", setmetatable({}, { __index = function(_t, i)
    return doing.open[i] and { widget = { original_history = { chat_id = doing.open[i] } } } or nil
end }))
stand(package.loaded, "koassistant.ui.background_tasks", { held = function() return doing.waits end })
stand(package.loaded, "koassistant.xray.xray_auto", {
    ladderBuild = function() return doing.builds and { file = doing.builds } or nil end,
    isInFlight = function() return doing.updates ~= nil end, inFlightFile = function() return doing.updates end,
})
stand(package.loaded["koassistant.storage.doc_settings"], "samePath", function(a, b) return a == b end)
local called = 0
stand(package.loaded, "koassistant.storage.auto_sync", { saved = function() called = called + 1 end })
local kept = {}
stand(_G, "G_reader_settings", {
    readSetting = function(_self, key, default) if kept[key] == nil then return default end return kept[key] end,
    saveSetting = function(_self, key, value) kept[key] = value end, flush = function() end,
})
local out_of_it = {}  -- { [path or kind] = true }: what the reader does not sync
stand(SyncChoice, "goes", function(path, kind) return not (out_of_it[path] or out_of_it[kind]) end)
stand(SyncChoice, "goesOfKind", function(kind) return not out_of_it[kind] end)

-- One file in the cloud folder. `meanwhile` is what happens here while it is on its way
local function cloudOf(records)
    local cloud = { text = SyncJoin.encode({ mark = "m0", seen = { "m0" }, records = records }) }
    local function comes()
        local happens = cloud.meanwhile
        cloud.meanwhile = nil
        if happens then happens() end
    end
    function cloud.get()
        comes()
        return "there", cloud.text
    end
    function cloud.put(_name, text)
        cloud.text = text()
        comes()
        return "done"
    end
    function cloud.has(id) return SyncJoin.decode(cloud.text).records[id] end
    return cloud
end
local function chat(...)
    local messages = {}
    for i, text in ipairs({ ... }) do messages[i] = { role = i % 2 == 1 and "user" or "assistant", content = text } end
    return { title = "Ada", timestamp = #messages, messages = messages }
end
local function count(records)
    local n = 0
    for _id in pairs(records) do n = n + 1 end
    return n
end
local memory  -- what the device remembers of the book
local function exchange(cloud, path, part)
    local store = BookSync.store(path or VOL2, part or "chats", memory, { features = {} })
    local r, why = SyncJoin.exchange(cloud, "file", store)
    return r, why, store
end

TestRunner:test("a book that is deleted while its file is on the way: nothing in the cloud looks deleted for it", function()
    local file = put("Vol 6.epub", "six")
    held, memory = { chats = { c = chat("Who?", "Ada.") } }, { parts = {} }
    local cloud = cloudOf({})
    exchange(cloud, file)
    TestRunner:assertTrue(cloud.has("c"), "it is there")
    cloud.meanwhile = function() os.remove(file); held.chats = {} end
    local r, why = exchange(cloud, file)
    TestRunner:assertEqual(tostring(r) .. " " .. tostring(why), "nil in_use")
    TestRunner:assertTrue(cloud.has("c"), "it is there still")
    -- what was to be remembered of it makes no folder for it again
    local made = {}
    stand(package.loaded["util"], "makePath", function(path) made[#made + 1] = path end)
    stand(require("koassistant.storage.book_store"), "pathFor", function(path, name) return path .. ".sdr/" .. name end)
    BookSync.saveMemory(file, memory)
    TestRunner:assertEqual(#made, 0)
    BookSync.saveMemory(VOL2, memory)
    TestRunner:assertEqual(table.concat(made, " "), VOL2 .. ".sdr", "one that is there")
end)

TestRunner:test("a chat that is open in a window: what was said in it goes, what is new for it comes once it is closed", function()
    held, memory, doing.open = { chats = { c = chat("Who?", "Ada.") } }, { parts = {} }, { "c" }
    local cloud = cloudOf({ d = chat("Where?", "On the river.") })
    local _r, _why, store = exchange(cloud)
    TestRunner:assertEqual(count(cloud.has("c").messages) .. " " .. count(held.chats) .. " " .. tostring(store.in_use), "2 2 false")
    -- gone on with on the other device; and one more message here, in the window
    local there = SyncJoin.decode(cloud.text).records
    there.c = chat("Who?", "Ada.", "And then?", "Home.")
    local other = cloudOf(there)
    other.text = SyncJoin.encode({ mark = "m9", seen = { "m9", SyncJoin.decode(cloud.text).mark }, records = there })
    _r, _why, store = exchange(other)
    TestRunner:assertEqual(#held.chats.c.messages .. " " .. tostring(store.in_use) .. " " .. memory.parts.chats.stamp, "2 true again")
    doing.open = {}
    _r, _why, store = exchange(other)
    TestRunner:assertEqual(#held.chats.c.messages .. " " .. tostring(store.in_use), "4 false")
    -- the same where an answer is on its way behind the page
    there.c = chat("Who?", "Ada.", "And then?", "Home.", "Why?", "It rained.")
    other.text = SyncJoin.encode({ mark = "m10", seen = { "m10", "m9" }, records = there })
    doing.waits = { c = "waiting" }
    exchange(other)
    TestRunner:assertEqual(#held.chats.c.messages, 4)
    doing.waits = {}
    exchange(other)
    TestRunner:assertEqual(#held.chats.c.messages, 6)
end)

TestRunner:test("a chat that is opened while the file is on its way counts as open", function()
    held, memory = { chats = { c = chat("Who?", "Ada.") } }, { parts = {} }
    local cloud = cloudOf({ c = chat("Who?", "Ada.") })
    exchange(cloud)
    cloud.text = SyncJoin.encode({ mark = "m1", seen = { "m1", "m0" }, records = { c = chat("Who?", "Ada.", "And then?", "Home.") } })
    cloud.meanwhile = function() doing.open = { "c" } end
    local _r, _why, store = exchange(cloud)
    TestRunner:assertEqual(#held.chats.c.messages .. " " .. tostring(store.in_use), "2 true")
    -- the same where another device writes in between, and the file comes a second time
    doing.open, memory = {}, { parts = {} }
    held.chats = { c = chat("Who?", "Ada."), d = chat("Where?", "Here.") }
    cloud.text = SyncJoin.encode({ mark = "m2", seen = { "m2" }, records = { c = chat("Who?", "Ada.") } })
    local put = cloud.put
    cloud.put = function()
        cloud.put, doing.open = put, { "c" }
        cloud.text = SyncJoin.encode({ mark = "m3", seen = { "m3", "m2" }, records = { c = chat("Who?", "Ada.", "And then?", "Home.") } })
        return "changed"
    end
    _r, _why, store = exchange(cloud)
    TestRunner:assertEqual(#held.chats.c.messages .. " " .. tostring(store.in_use) .. " " .. tostring(cloud.has("d") ~= nil), "2 true true")
    doing.open = {}
end)

TestRunner:test("what is written here while the file is on its way: seen by this sync, or looked at again by the next", function()
    BookSync.device().folder = {}
    held, memory = { chats = {} }, { parts = {} }
    local cloud = cloudOf({})
    local function write(id)
        return function()
            held.chats[id] = chat(id, "Yes.")
            BookSync.touched(VOL2, "chats")
        end
    end
    cloud.meanwhile = write("a")  -- (before it has arrived)
    exchange(cloud)
    TestRunner:assertEqual(tostring(cloud.has("a") ~= nil) .. " " .. tostring(memory.parts.chats.stamp), "true nil")
    held.chats.b = chat("b", "Yes.")
    cloud.get = function() return "there", cloud.text end
    cloud.meanwhile = write("c")  -- (while it goes up)
    exchange(cloud)
    TestRunner:assertEqual(tostring(cloud.has("b") ~= nil) .. " " .. tostring(cloud.has("c")) .. " " .. memory.parts.chats.stamp, "true nil again")
    exchange(cloud)
    TestRunner:assertTrue(cloud.has("c"))
    TestRunner:assertEqual(memory.parts.chats.stamp, nil, "nothing is left to do")
    -- what the sync itself brings here is no news of this device's
    cloud.text = SyncJoin.encode({ mark = "m5", seen = { "m5", SyncJoin.decode(cloud.text).mark },
        records = { a = chat("a", "Yes."), b = chat("b", "Yes."), c = chat("c", "Yes."), d = chat("d", "Yes.") } })
    local manager = package.loaded["koassistant.chat.chat_history_manager"]
    local writeStore = manager.writeStore
    manager.writeStore = function(...) BookSync.touched(VOL2, "chats"); return writeStore(...) end
    exchange(cloud)
    manager.writeStore = writeStore
    TestRunner:assertEqual(count(held.chats) .. " " .. tostring(memory.parts.chats.stamp), "4 nil")
    BookSync.device().folder = nil
end)

TestRunner:test("an X-Ray is left alone while one of the book is made: built, updated, or an answer for it on its way", function()
    local cases = { none = {}, build = { builds = VOL2 }, update = { updates = VOL2 }, ["another book's"] = { builds = GONE, updates = GONE },
        answer = { VOL2, "xray" }, ["an answer for another book's"] = { GONE, "xray" }, ["an answer for another result"] = { VOL2, "quiz" } }
    for name, case in pairs(cases) do
        held = { entries = { [ActionCache.XRAY_CACHE_KEY] = { result = xrayJSON(VOL2), progress_decimal = 0.2, timestamp = 1 } }, pins = {},
            rungs = { { result = xrayJSON(VOL2), progress_decimal = 0.2, timestamp = 1 } } }
        memory, doing.builds, doing.updates = { parts = {} }, case.builds, case.updates
        local letGo = case[1] and BookSync.holdResults(case[1], { case[2] }) or function() end
        local cloud = cloudOf({ ["r:recap"] = { result = "Until the landing.", progress_decimal = 0.4, timestamp = 1 } })
        local _r, _why, store = exchange(cloud, VOL2, "results")
        local is_left = case.builds == VOL2 or case.updates == VOL2 or name == "answer"
        TestRunner:assertEqual(tostring(cloud.has("x:xray") == nil) .. " " .. tostring(store.in_use), tostring(is_left) .. " " .. tostring(is_left), name)
        TestRunner:assertTrue(held.entries.recap ~= nil, name .. ": the other results come")
        local versions = cloudOf({})
        exchange(versions, VOL2, "ahead")
        TestRunner:assertEqual(versions.has("ladder") == nil, is_left, name .. ": its versions built ahead go with it")
        letGo()
        doing.builds, doing.updates = nil, nil
        exchange(cloud, VOL2, "results")
        TestRunner:assertTrue(cloud.has("x:xray") ~= nil, name .. ": and after it")
    end
end)

TestRunner:test("an EPUB and a PDF of one name have one folder: what is made of the one, and written into it, counts for the other", function()
    local epub, pdf, other = HOME .. "/Two.epub", HOME .. "/Two.pdf", HOME .. "/Two.more.pdf"
    local codes = BookSync.device().codes
    local store = require("koassistant.storage.book_store")
    local pathFor = store.pathFor
    store.pathFor = function(path, name) return path:gsub("%.%a+$", ".sdr") .. "/" .. name end
    for i, path in ipairs({ epub, pdf, other, HOME .. "/more/Two.pdf" }) do codes[path] = { "t" .. i, 1, 1 } end
    TestRunner:assertEqual(table.concat(BookSync.withTwins(epub), " "), epub .. " " .. pdf)
    TestRunner:assertEqual(table.concat(BookSync.withTwins(other), " "), other)
    -- An X-Ray of the one that is being built
    doing.builds = pdf
    TestRunner:assertTrue(results.inUse(epub)["x:xray"])
    doing.builds = other
    TestRunner:assertEqual(results.inUse(epub)["x:xray"], nil)
    doing.builds = nil
    -- Something was saved
    BookSync.device().folder, kept = {}, {}
    BookSync.touched(pdf, "chats")
    TestRunner:assertEqual(count(kept.koassistant_sync_waiting) .. " " .. tostring(kept.koassistant_sync_waiting[epub]), "2 true")
    BookSync.device().folder, store.pathFor = nil, pathFor
    for _idx, path in ipairs({ epub, pdf, other, HOME .. "/more/Two.pdf" }) do codes[path] = nil end
end)

TestRunner:test("a result an answer is on its way for: what another device made of it comes when it is saved, and both stay", function()
    held = { entries = { recap = { result = "To 10.", progress_decimal = 0.1, timestamp = 1 } }, pins = {}, rungs = {} }
    memory = { parts = {} }
    local cloud = cloudOf({})
    exchange(cloud, VOL2, "results")
    local function there(text, progress, mark)
        local records = SyncJoin.decode(cloud.text).records
        records["r:recap"] = { result = text, progress_decimal = progress, timestamp = 5 }
        cloud.text = SyncJoin.encode({ mark = mark, seen = { mark, SyncJoin.decode(cloud.text).mark }, records = records })
    end
    there("The other device's, to 90.", 0.9, "m5")
    local letGo = BookSync.holdResults(VOL2, { "recap" })
    local _r, _why, store = exchange(cloud, VOL2, "results")
    TestRunner:assertEqual(held.entries.recap.result .. " " .. tostring(store.in_use) .. " " .. memory.parts.results.stamp, "To 10. true again")
    TestRunner:assertEqual(cloud.has("r:recap").result, "The other device's, to 90.", "and nothing is written over there")
    -- the answer, made from what lay here
    held.entries.recap = { result = "To 60.", progress_decimal = 0.6, timestamp = 6 }
    letGo()
    exchange(cloud, VOL2, "results")
    TestRunner:assertEqual(held.entries.recap.result .. " " .. held.pins[1].result, "The other device's, to 90. To 60.")
    -- one whose run ended without a word holds nothing for long
    BookSync.holdResults(VOL2, { "recap" })
    collectgarbage(); collectgarbage()
    TestRunner:assertEqual(next(results.inUse(VOL2)), nil)
end)

TestRunner:test("a book, or its folder, is moved or renamed: what was noted by its path goes along", function()
    local device, saves = BookSync.device(), 0
    local dir = HOME .. "/Series"
    os.execute("mkdir -p '" .. dir .. "/deep'")
    stand(BookSync, "saveDevice", function() saves = saves + 1 end)
    local movedPath = function(path, old, new)
        if path == old then return new end
        return path:sub(1, #old + 1) == old .. "/" and new .. path:sub(#old + 1) or nil
    end
    stand(package.loaded["koassistant.storage.doc_settings"], "movedPath", movedPath)
    local one, two, other = dir .. "/one.epub", dir .. "/deep/two.epub", HOME .. "/Series 2/three.epub"
    device.codes[one], device.codes[two], device.codes[other] = { "c1", 1, 1 }, { "c2", 1, 1 }, { "c3", 1, 1 }
    -- the codes alone can be looked up again: for them the file is not written
    BookSync.followMove(one, dir .. "/One.epub")
    TestRunner:assertEqual(saves .. " " .. device.codes[dir .. "/One.epub"][1] .. " " .. tostring(device.codes[one]) .. " " .. device.gone[one],
        "0 c1 nil c1", "what still names it by the old path means this book")
    one = dir .. "/One.epub"
    device.notebooks[two] = { "deleted" }
    device.choice = { mode = "chosen", books = { [one] = true, [other] = true }, picked = { [one] = { true }, [dir] = true, [other] = { false } } }
    device.gone[HOME .. "/New/deep/two.epub"] = "of another book that lay there"
    BookSync.followMove(dir, HOME .. "/New")
    TestRunner:assertEqual(saves, 1)
    local new_one, new_two = HOME .. "/New/One.epub", HOME .. "/New/deep/two.epub"
    TestRunner:assertEqual(device.notebooks[new_two][1] .. " " .. tostring(device.notebooks[two]), "deleted nil")
    TestRunner:assertEqual(tostring(device.choice.books[new_one]) .. " " .. tostring(device.choice.books[one]), "true nil")
    TestRunner:assertEqual(tostring(device.choice.picked[new_one][1]) .. " " .. tostring(device.choice.picked[HOME .. "/New"])
        .. " " .. tostring(device.choice.picked[one]), "true true nil")
    TestRunner:assertEqual(device.codes[new_two][1] .. " " .. tostring(device.gone[new_two]) .. " " .. device.gone[two], "c2 nil c2")
    TestRunner:assertEqual(device.codes[other][1] .. " " .. tostring(device.choice.picked[other][1]), "c3 false", "a folder named alike")
    device.notebooks, device.choice = {}, nil
end)

TestRunner:test("a book whose file alone is away, with what is kept beside it still there: what was noted of it stays", function()
    local device, store = BookSync.device(), require("koassistant.storage.book_store")
    local pathFor, away, gone = store.pathFor, HOME .. "/Away.epub", HOME .. "/Deleted.epub"
    store.pathFor = function(path, name) return path:gsub("%.%a+$", ".sdr") .. "/" .. name end
    os.execute("mkdir -p '" .. HOME .. "/Away.sdr'")
    assert(io.open(store.pathFor(away, BookSync.MEMORY_FILE), "w")):close()
    kept.koassistant_sync_waiting = { [away] = true, [gone] = true }
    device.notebooks = { [away] = { "deleted" }, [gone] = { "deleted" } }
    BookSync.forgetGone()
    store.pathFor = pathFor
    TestRunner:assertEqual(count(BookSync.written()) .. " " .. tostring(BookSync.written()[away]), "1 true")
    TestRunner:assertEqual(tostring(device.notebooks[away] ~= nil) .. " " .. tostring(device.notebooks[gone]), "true nil")
    device.notebooks = {}
end)

TestRunner:test("a card that is out during a sync of all books: what waits for its books waits on; a book that is gone is forgotten", function()
    local device = BookSync.device()
    local card, gone = HOME .. "/card", HOME .. "/Deleted.epub"
    os.execute("mkdir -p '" .. card .. "'")  -- (the place it is put at, empty)
    local on_it = { card .. "/on.epub", card .. "/Books/deep.epub" }
    kept.koassistant_sync_waiting = { [on_it[1]] = true, [on_it[2]] = true, [gone] = true }
    device.notebooks = { [on_it[1]] = { "deleted" }, [gone] = { "deleted" } }
    device.choice = { picked = { [on_it[2]] = { true }, [card .. "/Books"] = true, [gone] = { true }, [VOL2] = { true } } }
    device.choice_changed = "m1"
    BookSync.forgetGone()
    SyncChoice.settled("m1")
    TestRunner:assertEqual(count(BookSync.written()) .. " " .. tostring(BookSync.written()[gone]), "2 nil")
    TestRunner:assertEqual(tostring(device.notebooks[on_it[1]] ~= nil) .. " " .. tostring(device.notebooks[gone]), "true nil")
    TestRunner:assertEqual(count(device.choice.picked) .. " " .. tostring(device.choice.picked[on_it[2]][1]) .. " "
        .. tostring(device.choice.picked[VOL2]) .. " " .. tostring(device.choice_changed), "2 true nil nil")
    device.choice_changed = "m2"
    device.choice.picked = { [VOL2] = { true } }
    SyncChoice.settled("m2")
    TestRunner:assertEqual(device.choice.picked, nil, "all of it was heard")
    device.notebooks, device.choice = {}, nil
end)

TestRunner:test("something was saved: noted for the book, and the sync by itself hears of what is synced", function()
    local device = BookSync.device()
    local function touched(path, kind)
        called, kept = 0, {}
        BookSync.touched(path, kind)
        local marked = kept.koassistant_sync_waiting or {}
        return called .. " " .. tostring(marked[path] == true) .. " " .. count(marked)
    end
    TestRunner:assertEqual(touched(VOL2, "chats"), "0 false 0", "no cloud folder")
    device.folder = { backups_only = true }
    TestRunner:assertEqual(touched(VOL2, "chats"), "0 false 0", "one for backups")
    device.folder = {}
    TestRunner:assertEqual(touched(VOL2, "chats"), "1 true 1")
    TestRunner:assertEqual(touched(BookSync.LIBRARY, "chats"), "1 false 0", "of the stores that are no book's the files are asked")
    TestRunner:assertEqual(touched(nil, "chats"), "1 false 0")
    out_of_it = { [VOL2] = true }
    TestRunner:assertEqual(touched(VOL2, "chats"), "0 true 1", "a book that is off waits for its turn, and calls for no sync")
    out_of_it = { results = true }
    TestRunner:assertEqual(touched(VOL2, "results"), "0 false 0")
    out_of_it = {}
    -- a book that is gone waits for nothing
    local gone = HOME .. "/Gone.epub"
    kept.koassistant_sync_waiting = { [VOL2] = true, [gone] = true }
    BookSync.forgetGone()
    TestRunner:assertEqual(tostring(BookSync.written()[VOL2]) .. " " .. tostring(BookSync.written()[gone]), "true nil")
    device.folder = nil
end)

TestRunner:test("what the list says of a book is news until a sync has nothing left to do there", function()
    BookSync.codeOf(VOL2)
    TestRunner:assertEqual(BookSync.isNews(VOL2, nil), false, "nothing of it is there")
    TestRunner:assertEqual(BookSync.isNews(VOL2, { chats = "m1" }), true)
    TestRunner:assertEqual(BookSync.noteDone(VOL2, { chats = "m1" }), true)
    TestRunner:assertEqual(BookSync.isNews(VOL2, { chats = "m1" }), false)
    TestRunner:assertEqual(BookSync.noteDone(VOL2, { chats = "m1" }), false, "nothing to write down")
    TestRunner:assertEqual(BookSync.isNews(VOL2, { chats = "m1", results = "m2" }), true)
    TestRunner:assertEqual(BookSync.isNews(VOL2, nil), true, "taken out by another device")
    TestRunner:assertEqual(BookSync.isNews(GONE, { chats = "m1" }), false, "a book this device has not looked at")
end)

os.execute("rm -rf '" .. HOME .. "'")
for i = #stood, 1, -1 do stood[i][1][stood[i][2]] = stood[i][3] end
BookSync.forgetDevice()

-- ── A backup's books on this device (BookSync.find) ─────────────────────────

local ROOT = os.tmpname()
os.remove(ROOT)
ROOT = ROOT .. "_find"
os.execute("mkdir -p '" .. ROOT .. "/deep'")
local function file(name, text)
    local f = assert(io.open(ROOT .. "/" .. name, "w"))
    f:write(text)
    f:close()
    return ROOT .. "/" .. name
end
local books, codeOf, saved_settings, time = BookSync.books, BookSync.codeOf, _G.G_reader_settings, os.time
local saved_scanner = package.loaded["koassistant.books.library_scanner"]
local known, read, home, walk = {}, {}, ROOT, nil
BookSync.books = function() return known end
BookSync.codeOf = function(path)
    read[#read + 1] = path:match("[^/]+$")
    local f = assert(io.open(path))
    local text = f:read("*a")
    f:close()
    return "code of " .. text
end
_G.G_reader_settings = { readSetting = function(_self, key) return key == "home_dir" and home or nil end }
package.loaded["koassistant.books.library_scanner"] = { scanFolder = function(folder, files, _seen, _exclude, _depth, opts)
    return walk(folder, files, opts)
end }
local function find(wanted)
    read = {}
    return BookSync.find(wanted)
end

TestRunner:test("a backup's books here: the file it was made of, opened here or not, under whatever name", function()
    local same, opened = file("Same place.epub", "aaaa"), file("Opened.epub", "bbbb")
    local copied, other = file("deep/Under another name.epub", "cccccc"), file("Of the same size.epub", "dddddd")
    local longer = file("Longer.epub", "eeeeeeeeee")
    known = { opened }
    walk = function(folder, files)
        TestRunner:assertEqual(folder, ROOT)
        for _idx, path in ipairs({ same, opened, longer, other, copied }) do files[#files + 1] = path end
        return true
    end
    local found = find({
        [same] = { code = "code of aaaa", size = 4 },
        ["/there/Opened.epub"] = { code = "code of bbbb", size = 4 },
        ["/there/Copied.epub"] = { code = "code of cccccc", size = 6 },
        ["/there/A copy of it.epub"] = { code = "code of cccccc", size = 6 },
        ["/there/Not here.epub"] = { code = "code of ffffff", size = 6 },
        ["/there/Not here either.epub"] = { code = "code of ggg", size = 3 },
    })
    TestRunner:assertEqual(found[same], same)
    TestRunner:assertEqual(found["/there/Opened.epub"], opened)
    TestRunner:assertEqual(found["/there/Copied.epub"], copied)
    TestRunner:assertEqual(found["/there/A copy of it.epub"], copied, "two there that are one file")
    TestRunner:assertEqual(found["/there/Not here.epub"], nil)
    TestRunner:assertEqual(found["/there/Not here either.epub"], nil)
    TestRunner:assertEqual(table.concat(read, "|"), "Same place.epub|Opened.epub|Of the same size.epub|Under another name.epub",
        "of all the files only the ones of a wanted size are read")
end)

TestRunner:test("nothing is looked through when every book is known, or when the backup is an older one", function()
    walk = function() error("no walk") end
    local opened = ROOT .. "/Opened.epub"
    known = { opened }
    TestRunner:assertEqual(find({ ["/there/Opened.epub"] = { code = "code of bbbb", size = 4 } })["/there/Opened.epub"], opened)
    -- (it has the paths alone)
    known = {}
    local found = find({ [opened] = {}, ["/there/Opened.epub"] = {} })
    TestRunner:assertEqual(found[opened], opened)
    TestRunner:assertEqual(found["/there/Opened.epub"], nil)
    TestRunner:assertEqual(#read, 0)
end)

TestRunner:test("a large folder is looked through for a minute at the most; what was found until then counts", function()
    local now = 1000
    os.time = function() return now end -- luacheck: ignore 122
    walk = function(_folder, files, opts)
        TestRunner:assertEqual(opts.stop(), false)
        files[1] = ROOT .. "/deep/Under another name.epub"
        now = now + 61
        TestRunner:assertEqual(opts.stop(), true)
        return true
    end
    local found = find({ ["/there/Copied.epub"] = { code = "code of cccccc", size = 6 } })
    os.time = time -- luacheck: ignore 122
    TestRunner:assertEqual(found["/there/Copied.epub"], ROOT .. "/deep/Under another name.epub")
end)

-- ── What a file sync puts aside (takeCopies; the join itself: tests/scenarios/s82) ──

TestRunner:test("a file sync's copies are known by the names those apps give; no other file is one", function()
    os.execute("mkdir -p '" .. ROOT .. "/book.sdr'")
    local dir = ROOT .. "/book.sdr/"
    local names = {
        "koassistant_chats.lua", "koassistant_cache.lua",
        "koassistant_chats.sync-conflict-20261228-170312-ABCDEFG.lua",  -- Syncthing
        "koassistant_chats (conflicted copy 2026-12-28 170312).lua",  -- Nextcloud
        "koassistant_chats_conflict-20261228-170312.lua",  -- ownCloud, older
        "koassistant_chats (Reader's conflicted copy 2026-12-28).lua",  -- Dropbox
        "koassistant_chats (In Konflikt stehende Kopie 2026-12-28).lua",
        "koassistant_chats (Copie en conflit 2026-12-28).lua",
        -- a reader's own copy, a file being written, KOReader's own file: none of them is one
        "koassistant_chats copy.lua", "koassistant_chats.lua.old",
        "koassistant_chats.sync-conflict-20261228-170312-ABCDEFG.lua.tmp",
        "metadata.epub.sync-conflict-20261228-170312-ABCDEFG.lua",
    }
    for _idx, name in ipairs(names) do file("book.sdr/" .. name, "return {}") end
    local copies = BookSync._copiesOf({ dir .. "koassistant_chats.lua", dir .. "koassistant_cache.lua",
        dir .. "koassistant_pinned.lua" })
    local got = {}
    for _idx, copy in ipairs(copies[dir .. "koassistant_chats.lua"]) do got[copy:sub(#dir + 1)] = true end
    for i, name in ipairs(names) do TestRunner:assertEqual(got[name], (i >= 3 and i <= 8) or nil, name) end
    TestRunner:assertEqual(copies[dir .. "koassistant_cache.lua"], nil)
    TestRunner:assertEqual(next(BookSync._copiesOf({ ROOT .. "/none.sdr/koassistant_chats.lua" })), nil, "a book without a folder")
end)

os.execute("rm -rf '" .. ROOT .. "'")
os.time = time -- luacheck: ignore 122
BookSync.books, BookSync.codeOf, _G.G_reader_settings = books, codeOf, saved_settings
package.loaded["koassistant.books.library_scanner"] = saved_scanner

for _idx, name in ipairs(LOADED) do package.loaded[name] = saved[name] end
package.loaded["ffi/sha2"] = saved_sha2

TestRunner:summary()
return TestRunner.failed == 0
