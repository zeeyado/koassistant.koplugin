--[[
Unit tests: koassistant/chat/notebook_join.lua: how two versions of a notebook become one
(the sync between devices, a backup that is merged, a file sync's copy). What each side wrote,
changed and deleted since the version both had; where what is new goes; that a text nobody
changed there stays byte for byte. And many lives at random: three devices that write, change
and delete on their own and sync now and then end up with the same notebook, with everything
in it that nobody took out.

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
local numbers, n_texts = {}, 0
package.loaded["ffi/sha2"] = { md5 = function(text)
    if not numbers[text] then numbers[text], n_texts = string.format("%032x", n_texts), n_texts + 1 end
    return numbers[text]:sub(-16) .. numbers[text]:sub(1, 16)
end }
local saved_dump = package.loaded["dump"]
local saved_join = package.loaded["koassistant.storage.sync_join"]
package.loaded["koassistant.storage.sync_join"] = nil
local SyncJoin = require("koassistant.storage.sync_join")
local NotebookJoin = require("koassistant.chat.notebook_join")

local TestRunner = require("test_runner"):new()
print("")
print("  [two versions of a notebook as one]")

-- As notebook.lua writes them: an answer, a passage; and a reader's own words
local function answer(day, text) return "**[2026-12-" .. day .. " 10:00:00]**\n\nPage 4 (2%)\n\n" .. text .. "\n\n---\n" end
local function passage(day, text) return "\n---\n\n*Note (2026-12-" .. day .. " 10:00):*\n\n" .. text .. "\n" end
local function join(mine, theirs, base) return NotebookJoin.join(mine, theirs, base and NotebookJoin.prints(base)) end
-- The words of a text in their order: "one two"
local function order(text, ...)
    local found = {}
    for _idx, word in ipairs({ ... }) do
        local at = text:find(word, 1, true)
        if at then found[#found + 1] = { at, word } end
        if at and text:find(word, at + 1, true) then found[#found + 1] = { at + 0.5, word } end
    end
    table.sort(found, function(a, b) return a[1] < b[1] end)
    for i, one in ipairs(found) do found[i] = one[2] end
    return table.concat(found, " ")
end

TestRunner:test("both wrote at the end: each entry once, by its date, and every byte as it was", function()
    local base = answer("01", "one") .. passage("02", "two")
    local mine, theirs = base .. answer("05", "five"), base .. passage("03", "three") .. answer("07", "seven")
    TestRunner:assertEqual(join(mine, theirs, base),
        base .. passage("03", "three") .. "\n---\n\n" .. answer("05", "five") .. answer("07", "seven"))
    TestRunner:assertEqual(order(join(theirs, mine, base), "one", "two", "three", "five", "seven"), "one two three five seven")
end)

TestRunner:test("an entry that was changed on one side is there once, changed; one that was deleted is gone", function()
    local base = answer("01", "one") .. answer("02", "two") .. answer("03", "three")
    local changed = answer("01", "one") .. answer("02", "zwei") .. answer("03", "three")
    local grown = base .. answer("04", "four")
    for _idx, pair in ipairs({ { changed, grown }, { grown, changed } }) do
        TestRunner:assertEqual(join(pair[1], pair[2], base), changed .. answer("04", "four"))
    end
    local shorter = answer("01", "one") .. answer("03", "three")
    for _idx, pair in ipairs({ { shorter, grown }, { grown, shorter } }) do
        TestRunner:assertEqual(join(pair[1], pair[2], base), shorter .. answer("04", "four"))
    end
    TestRunner:assertEqual(join("", grown, base), answer("04", "four"), "all of it was taken out: only what is new")
end)

TestRunner:test("the same entry changed on both sides: both versions, one after the other; a deleted one that was changed stays", function()
    local base = answer("01", "one") .. answer("02", "two") .. answer("03", "three")
    local mine = answer("01", "one") .. answer("02", "zwei") .. answer("03", "three")
    local theirs = answer("01", "one") .. answer("02", "deux") .. answer("03", "three")
    TestRunner:assertEqual(join(mine, theirs, base),
        answer("01", "one") .. answer("02", "zwei") .. answer("02", "deux") .. answer("03", "three"))
    TestRunner:assertEqual(join(answer("01", "one") .. answer("03", "three"), theirs, base), theirs)
end)

TestRunner:test("nobody knows what both came from: all of both, what they share once", function()
    local mine, theirs = answer("01", "one") .. answer("03", "three"), answer("02", "two") .. answer("03", "three")
    TestRunner:assertEqual(join(mine, theirs), answer("01", "one") .. answer("02", "two") .. answer("03", "three"))
    TestRunner:assertEqual(join(mine, ""), mine)
    TestRunner:assertEqual(join("", theirs), theirs)
    TestRunner:assertEqual(join("", ""), "")
    TestRunner:assertEqual(join(mine .. passage("04", "same") .. passage("04", "same"), passage("04", "same")),
        mine .. passage("04", "same") .. passage("04", "same"), "one that stands there twice stays so")
end)

TestRunner:test("where a reader's own words go: after what they follow there, never into the middle of an entry", function()
    local long = "**[2026-12-02 10:00:00]**\n\nFirst part.\n\n---\n\nSecond part.\n\n---\n"
    local base = answer("01", "one") .. answer("05", "five")
    local mine = answer("01", "one") .. "My thought.\n\n---\n" .. answer("05", "five") .. "At the end.\n"
    local theirs = answer("01", "one") .. long .. answer("05", "five") .. answer("06", "six")
    local out = join(mine, theirs, base)
    TestRunner:assertEqual(order(out, "one", "My thought", "First part", "Second part", "five", "At the end", "six"),
        "one My thought First part Second part five At the end six")
    TestRunner:assertTrue(out:find(long, 1, true) ~= nil, "an answer with a rule of its own is whole")
    out = join(answer("01", "one") .. answer("03", "three"), answer("01", "one") .. long, answer("01", "one"))
    TestRunner:assertEqual(out, answer("01", "one") .. long .. answer("03", "three"), "by the date of the entry it belongs to")
end)

TestRunner:test("a line of dashes right under a text is a heading's, and one in a text that ends without a line break", function()
    local base = "My notes\n---\nabout it.\n"
    TestRunner:assertEqual(NotebookJoin.prints(base):find(" "), nil, "one piece")
    TestRunner:assertEqual(join("One line", "Another line"), "One line\n\n---\n\nAnother line")
    TestRunner:assertEqual(join("One.\n\n---", answer("02", "two"), nil), "One.\n\n---\n" .. answer("02", "two"))
    -- (as a computer with other line ends writes them)
    TestRunner:assertEqual(select(2, NotebookJoin.prints("One.\r\n\r\n---\r\n\r\nTwo.\r\n"):gsub("%x+", "")), 2)
end)

TestRunner:test("blank lines are no change; a moved entry is one, and is never doubled", function()
    local base = answer("01", "one") .. answer("02", "two") .. answer("03", "three")
    TestRunner:assertEqual(NotebookJoin.prints("\n" .. base .. "\n\n---\n\n"), NotebookJoin.prints(base))
    local moved = answer("03", "three") .. answer("01", "one") .. answer("02", "two")
    TestRunner:assertTrue(NotebookJoin.prints(moved) ~= NotebookJoin.prints(base))
    TestRunner:assertEqual(join(moved, base .. answer("04", "four"), base), moved .. answer("04", "four"), "what is new at the end is at the end")
    TestRunner:assertEqual(order(join(base .. answer("04", "four"), moved, base), "one", "two", "three", "four"), "one two three four")
end)

-- ── Many lives ───────────────────────────────────────────────────────────────

-- As the sync joins them (BookSync: Parts.notebooks), with the engine that does it
local how = {
    print = function(_id, record) return SyncJoin.fingerprint(NotebookJoin.prints(record.text)) end,
    row = function(_id, record) return NotebookJoin.prints(record.text) end,
    settle = function(_id, a, b, row) return { text = NotebookJoin.join(a.text, b.text, row[3]) } end,
}
package.loaded["dump"] = function(value)
    local function write(v)
        if type(v) == "table" then
            local out = {}
            for k, x in pairs(v) do out[#out + 1] = "[" .. write(k) .. "]=" .. write(x) end
            return "{" .. table.concat(out, ",") .. "}"
        end
        return type(v) == "string" and string.format("%q", v) or tostring(v)
    end
    return write(value)
end

-- KOA_LIVES = so many times more of them, KOA_SEED = where they begin
local MORE, SEED = tonumber(os.getenv("KOA_LIVES")) or 1, tonumber(os.getenv("KOA_SEED")) or 0

-- @param opts table no_tags = a cloud that lets two devices write over each other
-- @return table { what is in the notebook in the end, on each device }, table written, table taken_out
local function life(seed, opts)
    math.randomseed(seed)
    local cloud, version = nil, 0
    local clock, words = 0, 0
    local written, taken_out = {}, {}
    local function newWord()
        words = words + 1
        written[#written + 1] = "w" .. words .. "."
        return written[#written]
    end
    local devices = {}
    for i = 1, 3 do devices[i] = { text = "" } end
    local meanwhile  -- what another device does while one is at it
    local function door()
        return {
            get = function()
                if not cloud then return "absent" end
                return "there", cloud, not opts.no_tags and tostring(version) or nil
            end,
            put = function(_name, text, tag)
                if meanwhile then
                    local one = meanwhile
                    meanwhile = nil
                    one()
                end
                text = type(text) == "function" and text() or text
                if tag and tag ~= tostring(version) then return "changed" end
                cloud, version = text, version + 1
                return "done"
            end,
        }
    end
    local function sync(device)
        local store = { how = how, memory = device.memory }
        function store.read() return device.text ~= "" and { notebook = { text = device.text } } or {} end
        function store.apply(changes)
            if changes.notebook ~= nil then device.text = changes.notebook and changes.notebook.text or "" end
            return true
        end
        function store.remember(mark, held) device.memory = { mark = mark, held = held } end
        assert(SyncJoin.exchange(door(), "file", store))
    end
    -- The pieces of a device's text as their words
    local function pieces(text)
        local out = {}
        for word in text:gmatch("w%d+%.") do out[#out + 1] = word end
        return out
    end
    local function live(device)
        clock = clock + 1
        local date = string.format("2026-12-%02d %02d:%02d", 1 + math.floor(clock / 1440) % 28, math.floor(clock / 60) % 24, clock % 60)
        local what, has = math.random(100), pieces(device.text)
        if what <= 45 or #has == 0 then
            device.text = device.text .. "**[" .. date .. ":00]**\n\n" .. newWord() .. "\n\n---\n"
        elseif what <= 65 then
            device.text = device.text .. "\n---\n\n*Note (" .. date .. "):*\n\n" .. newWord() .. "\n"
        elseif not opts.only_added then
            local word = has[math.random(#has)]
            local from, to = device.text:find(word, 1, true)
            if what <= 80 then
                -- (changed: another text in the same entry)
                device.text = device.text:sub(1, from - 1) .. newWord() .. device.text:sub(to + 1)
                taken_out[word] = true
            elseif what <= 90 then
                -- (deleted: its entry, or a thought that stands by itself)
                local rest = device.text:sub(to + 1)
                local before = device.text:sub(1, from - 1)
                before = before:gsub("%*%*%[[^\n]*%]%*%*\n\n$", ""):gsub("%*Note [^\n]*\n\n$", "")
                device.text = before .. rest
                taken_out[word] = true
            else
                -- (a thought of the reader's own, between two others)
                device.text = device.text:sub(1, to) .. "\n\n---\n\n" .. newWord() .. device.text:sub(to + 1)
            end
        end
    end
    for _i = 1, 50 do
        local device = devices[math.random(3)]
        if math.random(3) > 1 then
            live(device)
        else
            local other = devices[math.random(3)]
            if other ~= device and math.random(4) == 1 then meanwhile = function() sync(other) end end
            sync(device)
            meanwhile = nil
        end
    end
    for _round = 1, 3 do
        for i = 1, 3 do sync(devices[i]) end
    end
    local out = {}
    for i = 1, 3 do out[i] = pieces(devices[i].text) end
    return out, written, taken_out, devices
end

local function runs(n, opts, check)
    for seed = SEED + 1, SEED + n * MORE do
        local has, written, taken_out, devices = life(seed, opts)
        local first = table.concat(has[1], " ")
        for i = 2, 3 do
            if table.concat(has[i], " ") ~= first then
                error("seed " .. seed .. ": device " .. i .. " has another notebook:\n" .. first .. "\n" .. table.concat(has[i], " "))
            end
        end
        local count = {}
        for _idx, word in ipairs(has[1]) do count[word] = (count[word] or 0) + 1 end
        local ok, why = pcall(check, count, written, taken_out, devices[1].text, has[1])
        if not ok then error("seed " .. seed .. ": " .. tostring(why) .. "\n" .. first .. "\n" .. devices[1].text) end
    end
    math.randomseed()  -- (chance again, for whoever comes after)
end

TestRunner:test("three devices, many lives: all have the same, each piece once, and only what somebody took out is gone", function()
    runs(50, {}, function(count, written, taken_out)
        for _idx, word in ipairs(written) do
            assert((count[word] or 0) == (taken_out[word] and 0 or 1), word .. " is there " .. (count[word] or 0) .. " times"
                .. (taken_out[word] and ", though it was taken out" or ""))
        end
    end)
end)

TestRunner:test("where nothing but new entries was written they stand by their dates", function()
    runs(25, { only_added = true }, function(count, written, _taken_out, _text, order_of)
        for _idx, word in ipairs(written) do assert(count[word] == 1, word) end
        for i, word in ipairs(order_of) do assert(written[i] == word, "at " .. i .. " stands " .. word) end
    end)
end)

TestRunner:test("a cloud that lets two devices write over each other: what was deleted can come back, nothing is lost", function()
    runs(40, { no_tags = true }, function(count, written, taken_out)
        for _idx, word in ipairs(written) do
            assert(taken_out[word] or count[word] == 1, word .. " is there " .. (count[word] or 0) .. " times")
        end
    end)
end)

package.loaded["ffi/sha2"], package.loaded["dump"] = saved_sha2, saved_dump
package.loaded["koassistant.storage.sync_join"] = saved_join
package.loaded["koassistant.chat.notebook_join"] = nil

TestRunner:summary()
return TestRunner.failed == 0

