--[[
Unit tests: koassistant/chat/notebook_join.lua: how two versions of a notebook become one
(the sync between devices, a backup that is merged, a file sync's copy). What each side wrote,
changed, deleted and moved since the version both had; that a line stays under the entry it was
written in; that a text only one side changed stays byte for byte. And many lives at random:
three devices that write, change, delete and arrange on their own and sync now and then end up
with the same notebook, with everything in it that nobody took out, each at its place.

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
    if not numbers[text] then numbers[text], n_texts = string.format("%016x", n_texts):rep(2), n_texts + 1 end
    return numbers[text]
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
local function head(day) return "**[2026-12-" .. day .. " 10:00:00]**" end
local function answer(day, text) return head(day) .. "\n\nPage 4 (2%)\n\n" .. text .. "\n\n---\n" end
local function passage(day, text) return "\n---\n\n*Note (2026-12-" .. day .. " 10:00):*\n\n" .. text .. "\n" end
local function join(mine, theirs, base) return NotebookJoin.join(mine, theirs, base and NotebookJoin.prints(base)) end
-- Both ways round, since either device can be the one that joins
local function bothWays(a, b, base, wanted, wanted_b, note)
    TestRunner:assertEqual(join(a, b, base), wanted, note)
    TestRunner:assertEqual(join(b, a, base), wanted_b or wanted, (note or "") .. " (the other way round)")
end

TestRunner:test("only one side did something: its text as it stands, to the last blank line", function()
    local base = answer("01", "one") .. passage("02", "two")
    for _idx, there in ipairs({ base .. answer("03", "three") .. "\n\n", "\n" .. answer("01", "eins\n\nand more"), "",
            passage("02", "two") .. answer("01", "one"), "Words above.\n\n" .. base }) do
        bothWays(base, there, base, there)
        bothWays(base .. "\n\n---\n\n", there, base, there, nil, "blank lines and rules at the end are no change")
    end
    TestRunner:assertEqual(join(base:gsub("\n", "\r\n"), base, nil), (base:gsub("\n", "\r\n")), "nor are other line ends")
end)

TestRunner:test("both wrote at the end: each entry once, by its date, and every byte as it was", function()
    local base = answer("01", "one") .. passage("02", "two")
    local mine, theirs = base .. answer("05", "five"), base .. passage("03", "three") .. answer("07", "seven")
    bothWays(mine, theirs, base,
        base .. passage("03", "three") .. "\n---\n\n" .. answer("05", "five") .. answer("07", "seven"),
        base .. passage("03", "three") .. "\n---\n\n" .. answer("05", "five") .. answer("07", "seven"))
end)

TestRunner:test("an entry that was changed on one side is there once, changed; one that was deleted is gone", function()
    local base = answer("01", "one") .. answer("02", "two") .. answer("03", "three")
    local changed = answer("01", "one") .. answer("02", "zwei") .. answer("03", "three")
    local grown = base .. answer("04", "four")
    bothWays(changed, grown, base, changed .. answer("04", "four"))
    local shorter = answer("01", "one") .. answer("03", "three")
    bothWays(shorter, grown, base, shorter .. answer("04", "four"))
    bothWays("", grown, base, answer("04", "four"), nil, "all of it was taken out: only what is new")
    bothWays(answer("01", "one") .. answer("03", "three"), changed, base, changed, nil,
        "deleted here and changed there: it stays")
end)

TestRunner:test("the same entry changed on both sides: the lines of both, what they share once", function()
    local base = answer("01", "one") .. answer("02", "First.\n\n---\n\nSecond.\n\n---\n\nThird.") .. answer("03", "three")
    local function with(second, third)
        return answer("01", "one") .. answer("02", "First.\n\n---\n\n" .. second .. "\n\n---\n\n" .. third) .. answer("03", "three")
    end
    bothWays(with("Second, longer.", "Third."), with("Second.", "Third, changed."), base, with("Second, longer.", "Third, changed."),
        nil, "at two places: each change at its own")
    bothWays(with("Mine.", "Third."), with("Theirs.", "Third."), base, with("Mine.\n\n---\n\nTheirs.", "Third."),
        with("Theirs.\n\n---\n\nMine.", "Third."), "a whole part of it: one after the other")
    bothWays(with("Second.", "Third.\nMine."), with("Second.", "Third.\nTheirs."), base, with("Second.", "Third.\nMine.\nTheirs."),
        with("Second.", "Third.\nTheirs.\nMine."), "the same place in a part")
    bothWays(with("Second.\nA remark.", "Third."), with("Second.", "Third.\n\n---\n\nMore."), base,
        with("Second.\nA remark.", "Third.\n\n---\n\nMore."), nil, "what was added")
    local function without_second(third) return answer("01", "one") .. answer("02", "First.\n\n---\n\n" .. third) .. answer("03", "three") end
    bothWays(without_second("Third."), with("Second.", "Third, changed."), base, without_second("Third, changed."), nil,
        "a part taken out of it, another one changed")
end)

TestRunner:test("nobody knows what both came from: all of both, what they share once", function()
    local mine, theirs = answer("01", "one") .. answer("03", "three"), answer("02", "two") .. answer("03", "three")
    bothWays(mine, theirs, nil, answer("01", "one") .. answer("02", "two") .. answer("03", "three"))
    bothWays(mine, "", nil, mine)
    TestRunner:assertEqual(join("", ""), "")
    bothWays(mine .. passage("04", "same") .. passage("04", "same"), passage("04", "same"), nil,
        mine .. passage("04", "same") .. passage("04", "same"), nil, "one that stands there twice stays so")
    TestRunner:assertEqual(join(answer("01", "one\n\nMine."), answer("01", "one\n\nTheirs.")), answer("01", "one\n\nMine.\n\nTheirs."))
    TestRunner:assertEqual(join("One line", "Another line"), "One line\n\n---\n\nAnother line")
    TestRunner:assertEqual(join("My notes.\n", answer("01", "one")), "My notes.\n\n---\n\n" .. answer("01", "one"))
    -- (as an earlier version remembered it: nothing was said of the entries)
    TestRunner:assertEqual(NotebookJoin.join(mine, theirs, "0123456789abcdef fedcba9876543210"), join(mine, theirs))
end)

TestRunner:test("a reader's own words stay with the entry they were written under", function()
    local base = answer("01", "one") .. answer("02", "two")
    local remark, grown = base .. "\nMy remark on two.\n", base .. answer("05", "five")
    bothWays(remark, grown, base, remark .. "\n---\n" .. answer("05", "five"))
    base = remark
    local longer = base:gsub("on two%.", "on two, longer.")
    bothWays(longer, base .. "\n" .. answer("05", "five"), base, longer .. "\n" .. answer("05", "five"), nil,
        "one changed it, the other has a new entry behind it")
    base = answer("01", "one") .. answer("05", "five")
    local long = answer("02", "First part.\n\n---\n\nSecond part.")
    TestRunner:assertEqual(join(answer("01", "one") .. "My thought.\n" .. answer("05", "five") .. "At the end.\n",
        answer("01", "one") .. long .. answer("05", "five") .. answer("06", "six"), base),
        answer("01", "one") .. "My thought.\n\n---\n" .. long .. answer("05", "five") .. "At the end.\n\n---\n" .. answer("06", "six"))
end)

TestRunner:test("sections that say the same in every entry are told apart by their entries", function()
    local C = "\n\n---\n\n*Vocabulary: none.*"
    local base = answer("01", "one" .. C) .. answer("02", "two" .. C) .. answer("03", "three" .. C)
    local shorter = answer("02", "two" .. C) .. answer("03", "three" .. C)
    bothWays(shorter, base .. answer("04", "four" .. C), base, shorter .. answer("04", "four" .. C))
    bothWays(base:gsub("two\n\n%-%-%-\n\n%*Vocabulary: none%.%*", "two"), base .. answer("04", "four" .. C), base,
        (base:gsub("two\n\n%-%-%-\n\n%*Vocabulary: none%.%*", "two")) .. answer("04", "four" .. C))
end)

TestRunner:test("text without a date: two things that share lines never mix; two versions of one do", function()
    -- (as the results of a quiz were saved until 2026-12-29)
    local function quiz(n, right)
        return "# Results\n**Date:** 2026-12-0" .. n .. " 10:00\n\n**1.** Question " .. n .. "a\n- A) left\n- B) right\n"
            .. "Your answer: " .. right .. "\nResult: Correct\n\n**2.** Question " .. n .. "b\nYour answer: B\nResult: Correct\n"
    end
    local one, two, three = quiz(1, "A"), quiz(2, "A"), quiz(3, "B")
    -- neither has anything else, and nobody knows what was there before
    TestRunner:assertEqual(join(one, two), one .. "\n---\n\n" .. two)
    TestRunner:assertEqual(join(one, two, ""), one .. "\n---\n\n" .. two)
    TestRunner:assertEqual(join(one .. "\n---\n\n" .. two, two .. "\n---\n\n" .. three), one .. "\n---\n\n" .. two .. "\n---\n\n" .. three)
    -- each was saved under the same entry since
    local base = answer("01", "one")
    TestRunner:assertEqual(join(base .. "\n---\n\n" .. one, base .. "\n---\n\n" .. two, base),
        base .. "\n---\n\n" .. one .. "\n---\n\n" .. two)
    -- the reader wrote something into one of them: it is there once
    local more = one:gsub("(Question 1a\n)", "%1My guess: left.\n")
    bothWays(more .. "\n---\n\n" .. two, one, nil, more .. "\n---\n\n" .. two)
    -- where both changed the first line of the same one, no rule comes between the two
    base = "Top\n\n---\n\nOne\nTwo\nThree\n"
    TestRunner:assertEqual(join((base:gsub("One", "Uno")), (base:gsub("One", "Eins")), base), (base:gsub("One", "Uno\n\nEins")))
    -- and new ones on both sides, before one that was there
    TestRunner:assertEqual(join((base:gsub("One", "Mine\n\n---\n\nOne")), (base:gsub("One", "Theirs\n\n---\n\nOne")), base),
        (base:gsub("One", "Mine\n\n---\n\nTheirs\n\n---\n\nOne")))
end)

TestRunner:test("entries in another order: it holds, from whichever side; where both moved something, this side's", function()
    local one, two, three, four = answer("01", "one"), answer("02", "two"), answer("03", "three"), answer("04", "four")
    local base = one .. two .. three
    local sorted = "## People\n\n" .. three .. "\n## Places\n\n" .. one .. two
    bothWays(sorted, base .. four, base, sorted .. four)
    bothWays(sorted, one .. two:gsub("two", "zwei") .. three, base, (sorted:gsub("two", "zwei")))
    bothWays(three .. two .. one, two .. one .. three, base, three .. two .. one, two .. one .. three, "both")
    -- a new one in the middle stays behind the one it was put after
    local new = answer("09", "nine")
    TestRunner:assertEqual(join(base .. four, one .. new .. two .. three, base), one .. new .. two .. three .. four)
end)

TestRunner:test("what is a rule, and what a heading's line; a text without a line end", function()
    -- (right under a text a line of dashes makes a heading of it, and is a line like any other)
    local base = answer("01", "one") .. "My notes\n---\nabout it.\n"
    local changed = base:gsub("about it", "about them")
    bothWays(changed, base .. "\n" .. answer("02", "two"), base, changed .. "\n" .. answer("02", "two"))
    TestRunner:assertEqual(join("One.\n\n---", answer("02", "two")), "One.\n\n---\n" .. answer("02", "two"))
    TestRunner:assertEqual(join(answer("01", "one") .. "Last words", answer("02", "two")),
        answer("01", "one") .. "Last words\n\n---\n\n" .. answer("02", "two"))
    -- (a rule needs its blank line before it, wherever it comes to stand)
    base = "A\n\n---\n\nB\n"
    TestRunner:assertEqual(join("A2\n\n---\n\nB\n", "A\n\nC\n", base), "A2\n\n---\n\nC\n")
end)

TestRunner:test("a very long text without a date, changed all over on both sides", function()
    local base, mine, theirs, wanted = {}, {}, {}, {}
    for i = 1, 1500 do
        local line = "Line " .. i .. "\n"
        base[i], mine[i], theirs[i], wanted[i] = line, line, line, line
        if i % 7 == 0 then mine[i], wanted[i] = "Mine " .. i .. "\n", "Mine " .. i .. "\n" end
        if i % 11 == 0 then
            theirs[i] = "Theirs " .. i .. "\n"
            wanted[i] = i % 7 == 0 and wanted[i] .. theirs[i] or theirs[i]
        end
    end
    TestRunner:assertTrue(join(table.concat(mine), table.concat(theirs), table.concat(base)) == table.concat(wanted))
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

-- What a text holds, read without the code under test: its entries in their order, each with its
-- head ("" = what stands before the first) and its lines
local function read(text)
    local entries = { { head = "", lines = {} } }
    for line in text:gmatch("[^\n]+") do
        if NotebookJoin.dateOf(line) then entries[#entries + 1] = { head = line, lines = {} } end
        table.insert(entries[#entries].lines, line)
    end
    return entries
end

-- @param opts table no_tags = a cloud that lets two devices write over each other;
--   only_added = nothing but new entries; moves = the reader puts entries into another order too;
--   blocks = new entries, and text without a date that says the same in part
-- @return table { the notebook's text in the end, on each device }, table words = { [word] = { head
--   = of the entry it was written in, gone = its line was taken out } }, table { [head] = true }
--   of the entries somebody deleted, table the words in their order, table the blocks
local function life(seed, opts)
    math.randomseed(seed)
    local cloud, version = nil, 0
    local clock, n = 0, 0
    local words, deleted, in_order, blocks = {}, {}, {}, {}
    local function newWord(at)
        n = n + 1
        local word = "w" .. n .. "."
        words[word], in_order[n] = { head = at }, word
        return word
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
    local function live(device)
        clock = clock + 1
        local date = string.format("2026-12-%02d %02d:%02d", 1 + math.floor(clock / 1440) % 28, math.floor(clock / 60) % 24, clock % 60)
        local what, has = math.random(100), {}
        for word in device.text:gmatch("w%d+%.") do has[#has + 1] = word end
        if what <= 40 and not (opts.blocks and what > 20) or #has == 0 and not opts.blocks then
            local at = "**[" .. date .. ":00]**"
            -- (an answer can have a rule of its own, and say the same as others behind it)
            device.text = device.text .. at .. "\n\n" .. newWord(at) .. (what % 2 == 0 and "\n\n---\n\nNo new words." or "") .. "\n\n---\n"
            return
        elseif what <= 55 and not opts.blocks then
            local at = "*Note (" .. date .. "):*"
            device.text = device.text .. "\n---\n\n" .. at .. "\n\n" .. newWord(at) .. "\n"
            return
        elseif opts.blocks then
            local at = ""
            for line in device.text:gmatch("[^\n]+") do
                if NotebookJoin.dateOf(line) then at = line end
            end
            local block = "# Results\n" .. newWord(at) .. "\nResult: Correct\n" .. newWord(at) .. "\nResult: Correct\n"
            blocks[#blocks + 1] = block
            device.text = device.text .. (device.text ~= "" and "\n---\n\n" or "") .. block
            return
        elseif opts.only_added then
            return
        end
        -- The lines of the text, each with the head it stands under
        local lines, at = {}, ""
        for line in device.text:gmatch("([^\n]*)\n") do
            if NotebookJoin.dateOf(line) then at = line end
            lines[#lines + 1] = { line, at }
        end
        local word = has[math.random(#has)]
        local place
        for i, line in ipairs(lines) do
            if line[1] == word then place = i end
        end
        at = lines[place][2]
        local function firstOf(which)
            for i, line in ipairs(lines) do
                if line[2] == which then return i end
            end
        end
        if what <= 67 then
            words[word].gone = true
            lines[place][1] = newWord(at)  -- (changed)
        elseif what <= 72 then
            words[word].gone = true
            table.remove(lines, place)  -- (a line deleted)
        elseif what <= 80 then
            table.insert(lines, place + 1, { newWord(at), at })  -- (more, right under it)
        elseif what <= 88 then
            -- (a remark at the entry's end, behind its rule)
            while lines[place + 1] and lines[place + 1][2] == at do place = place + 1 end
            table.insert(lines, place + 1, { "", at })
            table.insert(lines, place + 2, { newWord(at), at })
        elseif what <= 90 then
            table.insert(lines, 1, { newWord(""), "" })  -- (above everything)
            table.insert(lines, 2, { "", "" })
        elseif what <= 95 and at ~= "" then
            -- (an entry deleted)
            deleted[at] = true
            for i = #lines, 1, -1 do
                if lines[i][2] == at then table.remove(lines, i) end
            end
        elseif opts.moves and at ~= "" then
            -- (an entry put before another one)
            local mine, i = {}, firstOf(at)
            while lines[i] and lines[i][2] == at do mine[#mine + 1] = table.remove(lines, i) end
            local others = {}
            for _idx, line in ipairs(lines) do
                if line[2] ~= "" and others[#others] ~= line[2] then others[#others + 1] = line[2] end
            end
            local to = others[1] and firstOf(others[math.random(#others)]) or #lines + 1
            for k = #mine, 1, -1 do table.insert(lines, to, mine[k]) end
        end
        for i, line in ipairs(lines) do lines[i] = line[1] .. "\n" end
        device.text = table.concat(lines)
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
    for i = 1, 3 do out[i] = devices[i].text end
    return out, words, deleted, in_order, blocks
end

local function runs(times, opts, check)
    for seed = SEED + 1, SEED + times * MORE do
        local texts, words, deleted, in_order, blocks = life(seed, opts)
        local ok, why = pcall(function()
            for i = 2, 3 do
                assert(NotebookJoin.prints(texts[i]) == NotebookJoin.prints(texts[1]), "the devices do not have the same")
            end
            local under = {}  -- { [word] = { the heads it stands under } }
            for _idx, entry in ipairs(read(texts[1])) do
                for _i, line in ipairs(entry.lines) do
                    for word in line:gmatch("w%d+%.") do
                        under[word] = under[word] or {}
                        table.insert(under[word], entry.head)
                    end
                end
            end
            for word, one in pairs(words) do
                local there = under[word] or {}
                -- (without tags nobody knows what was there before: two versions of a few lines can stay two)
                assert(#there <= (opts.no_tags and 2 or 1), word .. " is there " .. #there .. " times")
                assert(not there[1] or there[1] == one.head, word .. " stands under " .. tostring(there[1]) .. ", not under " .. one.head)
                -- (one that is gone may be there where another device changed its entry before it heard of that)
                assert(there[1] or one.gone or deleted[one.head], word .. " is lost")
                if one.gone and not deleted[one.head] and not opts.no_tags then assert(not there[1], word .. " came back") end
            end
            if check then check(texts[1], in_order, blocks) end
        end)
        if not ok then error("seed " .. seed .. ": " .. tostring(why) .. "\n--\n" .. table.concat(texts, "\n--\n")) end
    end
    math.randomseed()  -- (chance again, for whoever comes after)
end

TestRunner:test("three devices, many lives: all have the same, each line once and in its entry, and only what somebody took out is gone", function()
    runs(50, {})
end)

TestRunner:test("the same where entries are put into another order too", function()
    runs(40, { moves = true })
end)

TestRunner:test("where nothing but new entries was written they stand by their dates", function()
    runs(25, { only_added = true }, function(text, in_order)
        local i = 0
        for word in text:gmatch("w%d+%.") do
            i = i + 1
            assert(in_order[i] == word, "at " .. i .. " stands " .. word)
        end
        assert(i == #in_order)
    end)
end)

TestRunner:test("text without a date that says the same in part: each piece of it stays whole", function()
    runs(40, { blocks = true }, function(text, _in_order, blocks)
        for _idx, block in ipairs(blocks) do assert(text:find(block, 1, true), "torn apart: " .. block) end
    end)
end)

TestRunner:test("a cloud that lets two devices write over each other: what was deleted can come back, nothing is lost", function()
    runs(40, { no_tags = true, moves = true })
end)

package.loaded["ffi/sha2"], package.loaded["dump"] = saved_sha2, saved_dump
package.loaded["koassistant.storage.sync_join"] = saved_join
package.loaded["koassistant.chat.notebook_join"] = nil

TestRunner:summary()
return TestRunner.failed == 0
