--[[--
How two versions of a notebook become one: in the sync between devices, when a backup is
merged, for a copy a file sync put aside. Pure: texts in, a text out.

A notebook is one text that grows at its end, and that the reader edits and arranges as they
like. It is made of ENTRIES: one goes from a line with a date that KOAssistant wrote to the
next such line, with all that stands in between (the sections of an answer, what the reader
wrote under it, a heading they put there). What stands before the first is the top, an entry
without a date. An entry is the same one on both sides by its first line, and is compared
line by line. Blank lines, spaces at a line's end and the rules ("---") behind an entry do
not count.

With the marks of the version both came from (`prints`) it can be told who did something:

  * What only one side did holds: a change, a deletion, another order of the entries.
  * An entry that one side deleted and the other changed stays, all of it.
  * Of an entry that both changed, the lines of both are there. Where they changed the same
    line, mine and then theirs.
  * Where both have new entries at one place, they stand by their dates. Where both have
    another order, mine holds.

Without the marks nothing counts as deleted, and of what differs both are there.

Text without a date is told apart by the rules in it: what stands between two of them is a
SECTION. Two sections that are not versions of one stay whole, one after the other, though
they may share lines (the results of two quizzes).

@module koassistant.chat.notebook_join
]]

local NotebookJoin = {}

-- ── A text as entries ────────────────────────────────────────────────────────

-- The date in the first line of an entry of ours (notebook.lua: formatEntry, formatSnippet)
local DATE = "%d%d%d%d%-%d%d%-%d%d %d%d:%d%d"
local HEADS = { "^%*%*%[(" .. DATE .. ":%d%d)%]%*%*", "^%*Note %((" .. DATE .. ")%):%*",
    "^%*Highlight %(.*(" .. DATE .. ")%):%*" }

--- The date of the entry that begins with this line, or nil where none does.
function NotebookJoin.dateOf(line)
    if line:byte() ~= 42 then return nil end  -- ("*")
    for _idx, head in ipairs(HEADS) do
        local date = line:match(head)
        if date then return date end
    end
    return nil
end

-- What a line says: without the spaces and the line end behind it
local function wordsOf(line)
    local n = #line
    while n > 0 and line:find("^%s", n) do n = n - 1 end
    return line:sub(1, n)
end

local function markOf(says) return (require("koassistant.storage.sync_join").fingerprint(says):sub(-8)) end
-- (a rule's)
local RULE = "ffffffff"

-- @return table the entries, the top first (it can be without a line): { id = what makes it the
--   same one, date, lines = { { raw = the line and the blank ones before it, says, is_rule,
--   first = nothing stands before it in its text } }, tail = the blank lines and rules behind
--   them, closed = whether there is a rule, at = its place } }: all `raw` and `tail` one after
--   the other are the text again
local function entriesOf(text)
    local entries, times = {}, {}
    local entry, gap, after_blank
    local function begin(id, date)
        times[id] = (times[id] or 0) + 1
        entry = { id = id .. "\n" .. times[id], date = date, lines = {}, at = #entries + 1 }
        entries[#entries + 1] = entry
    end
    local function done()
        local tail, closed = { gap }, false
        while #entry.lines > 0 and entry.lines[#entry.lines].is_rule do
            table.insert(tail, 1, table.remove(entry.lines).raw)
            closed = true
        end
        entry.tail, entry.closed, gap = table.concat(tail), closed, ""
    end
    begin("")
    gap, after_blank = "", true
    for line in text:gmatch("[^\n]*\n?") do
        if line == "" then break end
        local says = wordsOf(line)
        if says == "" then
            gap, after_blank = gap .. line, true
        else
            local date = NotebookJoin.dateOf(line)
            if date then
                done()
                begin(says, date)
            end
            -- (right under a line of text "---" makes a heading of that)
            local is_rule = says == "---" and after_blank
            entry.lines[#entry.lines + 1] = { raw = gap .. line, says = says, is_rule = is_rule,
                first = #entry.lines == 0 or nil }
            gap, after_blank = "", is_rule
        end
    end
    done()
    entry.is_last = true
    return entries
end

-- What an entry says, in marks: of what makes it the same one, then one for each line
local function marksOf(entry)
    if not entry.marks then
        local out = {}
        for i, line in ipairs(entry.lines) do
            line.mark = line.is_rule and RULE or markOf(line.says)
            out[i] = line.mark
        end
        entry.marks = table.concat(out)
    end
    return entry.marks
end

local function idMark(entry)
    entry.id_mark = entry.id_mark or markOf(entry.id)
    return entry.id_mark
end

local function printsOf(entries)
    local out = {}
    for _idx, entry in ipairs(entries) do
        if #entry.lines > 0 then out[#out + 1] = idMark(entry) .. ":" .. marksOf(entry) end
    end
    return table.concat(out, " ")
end

-- Whether two entries, or two whole notebooks, say the same
local function areSame(a, b)
    if #a.lines ~= #b.lines then return false end
    for i, line in ipairs(a.lines) do
        if line.says ~= b.lines[i].says then return false end
    end
    return true
end
local function areAllSame(own, other)
    if #own ~= #other then return false end
    for i, entry in ipairs(own) do
        if entry.id ~= other[i].id or not areSame(entry, other[i]) then return false end
    end
    return true
end

--- What a text says, entry by entry, to be remembered for a later join.
--- @return string
function NotebookJoin.prints(text) return printsOf(entriesOf(text)) end

-- The version both came from. (What was remembered before entries were told apart has no ":")
-- @return table|nil { [the mark of an entry's id] = { at = its place, marks } }
local function basisOf(prints)
    if not prints or (prints ~= "" and not prints:find(":", 1, true)) then return nil end
    local out, at = {}, 0
    for id, marks in prints:gmatch("(%x+):(%x*)") do
        at = at + 1
        out[id] = { at = at, marks = marks }
    end
    return out
end

-- ── Line by line ─────────────────────────────────────────────────────────────

-- As many steps as looking at every line of the one with every line of the other may take
local STEPS = 250000

-- Which lines of two lists are the same, in the order of both.
-- @param a table, b table lists of strings
-- @return table { [place in a] = place in b }
local function samePlaces(a, b)
    local same = {}
    local function look(a1, a2, b1, b2)
        while a1 <= a2 and b1 <= b2 and a[a1] == b[b1] do
            same[a1], a1, b1 = b1, a1 + 1, b1 + 1
        end
        while a1 <= a2 and b1 <= b2 and a[a2] == b[b2] do
            same[a2], a2, b2 = b2, a2 - 1, b2 - 1
        end
        local n, m = a2 - a1 + 1, b2 - b1 + 1
        if n < 1 or m < 1 then return end
        if n * m <= STEPS then
            -- longest[i][j]: how many can be the same from the i-th and the j-th on
            local longest = { [n + 1] = {} }
            for j = 1, m + 1 do longest[n + 1][j] = 0 end
            for i = n, 1, -1 do
                local row, below, line = {}, longest[i + 1], a[a1 + i - 1]
                row[m + 1] = 0
                for j = m, 1, -1 do
                    if line == b[b1 + j - 1] then
                        row[j] = below[j + 1] + 1
                    else
                        row[j] = below[j] >= row[j + 1] and below[j] or row[j + 1]
                    end
                end
                longest[i] = row
            end
            local i, j = 1, 1
            while i <= n and j <= m do
                if a[a1 + i - 1] == b[b1 + j - 1] then
                    same[a1 + i - 1], i, j = b1 + j - 1, i + 1, j + 1
                elseif longest[i + 1][j] >= longest[i][j + 1] then
                    i = i + 1
                else
                    j = j + 1
                end
            end
            return
        end
        -- Too long for that: the lines each of them has once hold the rest in place
        local in_a, in_b = {}, {}
        for i = a1, a2 do in_a[a[i]] = in_a[a[i]] and 0 or i end
        for j = b1, b2 do in_b[b[j]] = in_b[b[j]] and 0 or j end
        local ends = {}  -- the longest rows of them that rise in both, each by its last one
        for i = a1, a2 do
            local j = in_a[a[i]] == i and in_b[a[i]] or 0
            if j > 0 then
                local low, high = 1, #ends + 1
                while low < high do
                    local mid = math.floor((low + high) / 2)
                    if ends[mid].b < j then low = mid + 1 else high = mid end
                end
                ends[low] = { a = i, b = j, before = ends[low - 1] }
            end
        end
        local one = ends[#ends]
        while one do
            same[one.a] = one.b
            look(one.a + 1, a2, one.b + 1, b2)
            a2, b2, one = one.a - 1, one.b - 1, one.before
            if not one then look(a1, a2, b1, b2) end
        end
    end
    look(1, #a, 1, #b)
    return same
end

-- Two lists as one: what is the same once, and of the rest mine and then theirs, but where one of
-- theirs follows an earlier line of what was there before
-- @param same table { [place in mine] = place in theirs }, in the order of both
-- @param add function(one, other) other = the same one on their side
local function together(mine, theirs, same, add)
    local is_shared, i, j = {}, 1, 1
    for _i, at in pairs(same) do is_shared[at] = true end
    while mine[i] or theirs[j] do
        local one, other = mine[i], theirs[j]
        if one and same[i] == j then
            add(one, other)
            i, j = i + 1, j + 1
        elseif other and not is_shared[j] and (not one or same[i] or (other.follows or 0) < (one.follows or 0)) then
            add(other)
            j = j + 1
        else
            add(one)
            i = i + 1
        end
    end
end

-- How often each line is among these
-- @param by string what tells one line from another: "says" or "mark"
local function timesOf(lines, by)
    local times = {}
    for _idx, line in ipairs(lines) do times[line[by]] = (times[line[by]] or 0) + 1 end
    return times
end

-- Lines as sections: one goes to the next rule, which is its `rule`; `from` = the place of its first line
local function sectionsOf(lines, by)
    local out, times, open = {}, timesOf(lines, by), nil
    for i, line in ipairs(lines) do
        if not open then
            open = { lines = {}, words = {}, single = {}, has = {}, from = i, follows = line.follows }
            out[#out + 1] = open
        end
        if line.is_rule then
            open.rule, open = line, nil
        else
            local word = line[by]
            open.lines[#open.lines + 1], open.words[#open.words + 1] = line, word
            -- (one that is there again and again says nothing of where it is from)
            if times[word] == 1 then open.single[#open.single + 1], open.has[word] = word, true end
            -- (the results of a quiz say when it was)
            open.date = open.date or line.says and line.says:match("^%*%*.*(" .. DATE .. ")")
        end
    end
    for _idx, section in ipairs(out) do section.all = table.concat(section.words, "\n") end
    return out
end

-- Whether two sections are versions of one, and how much of it is the same
-- @return number the lines that tell them from others and that both have; 0 where that is less than half
local function likeness(a, b)
    if a.all == b.all then return #a.single + 1 end
    if a.date and b.date and a.date ~= b.date then return 0 end
    local shorter, other, n = a, b, 0
    if #a.single > #b.single then shorter, other = b, a end
    for _idx, word in ipairs(shorter.single) do
        if other.has[word] then n = n + 1 end
    end
    return 2 * n >= #shorter.single and n or 0
end

-- Which sections of two lists are the same one, in the order of both: those that have the most in common
-- @param first boolean whether the first ones of both are, and last = the last ones, where no rule ends them
-- @return table { [place in a] = place in b }
local function sameSections(a, b, first, last)
    local same, a1, a2, b1, b2 = {}, 1, #a, 1, #b
    if first and a2 > 0 and b2 > 0 then same[1], a1, b1 = 1, 2, 2 end
    if last and a1 <= a2 and b1 <= b2 and not (a[a2].rule or b[b2].rule) then
        same[a2], a2, b2 = b2, a2 - 1, b2 - 1
    end
    while a1 <= a2 and b1 <= b2 and a[a1].all == b[b1].all do same[a1], a1, b1 = b1, a1 + 1, b1 + 1 end
    while a1 <= a2 and b1 <= b2 and a[a2].all == b[b2].all do same[a2], a2, b2 = b2, a2 - 1, b2 - 1 end
    local n_lines = 0
    for i = a1, a2 do n_lines = n_lines + #a[i].single + 1 end
    if n_lines * (b2 - b1 + 1) > STEPS then
        -- Too many for that: those that are equal
        local ours, others = {}, {}
        for i = a1, a2 do ours[#ours + 1] = a[i].all end
        for j = b1, b2 do others[#others + 1] = b[j].all end
        for i, j in pairs(samePlaces(ours, others)) do same[a1 + i - 1] = b1 + j - 1 end
        return same
    end
    -- most[i][j]: how much can be the same from the i-th and the j-th on
    local most, like = { [a2 + 1] = {} }, {}
    for j = b1, b2 + 1 do most[a2 + 1][j] = 0 end
    for i = a2, a1, -1 do
        most[i], like[i] = { [b2 + 1] = 0 }, {}
        for j = b2, b1, -1 do
            like[i][j] = likeness(a[i], b[j])
            most[i][j] = math.max(most[i + 1][j], most[i][j + 1], most[i + 1][j + 1] + like[i][j])
        end
    end
    while a1 <= a2 and b1 <= b2 do
        if like[a1][b1] > 0 and most[a1][b1] == most[a1 + 1][b1 + 1] + like[a1][b1] then
            same[a1], a1, b1 = b1, a1 + 1, b1 + 1
        elseif most[a1 + 1][b1] >= most[a1][b1 + 1] then
            a1 = a1 + 1
        else
            b1 = b1 + 1
        end
    end
    return same
end

-- What both have at one place of an entry: section by section, and line by line in one that both
-- have a version of
-- @param goes_on boolean whether a section goes on there: the first ones of both belong to it.
--   is_before = whether one goes on after them: the last ones belong to that
local function both(out, mine, theirs, goes_on, is_before)
    local ours, others = sectionsOf(mine, "says"), sectionsOf(theirs, "says")
    local is_first = true
    together(ours, others, sameSections(ours, others, goes_on, is_before), function(section, its)
        if not (is_first or out[#out].is_rule) then
            out[#out + 1] = { raw = "\n---\n", says = "---", is_rule = true }
        end
        is_first = false
        together(section.lines, its and its.lines or {}, its and samePlaces(section.words, its.words) or {},
            function(line) out[#out + 1] = line end)
        out[#out + 1] = section.rule or its and its.rule
    end)
end

-- Where the lines of an entry as it was before are in one of its versions
-- @return table { [place then] = place now }
local function placesIn(entry, before)
    local was, now, out = sectionsOf(before, "mark"), sectionsOf(entry.lines, "mark"), {}
    -- (an entry's first line is what makes it the same one)
    for i, j in pairs(sameSections(was, now, entry.date ~= nil)) do
        for k, l in pairs(samePlaces(was[i].words, now[j].words)) do out[was[i].from + k - 1] = now[j].from + l - 1 end
        if was[i].rule and now[j].rule then out[was[i].from + #was[i].lines] = now[j].from + #now[j].lines end
    end
    -- In between, in sections that were changed beyond that: the lines there is one of, then and now
    local times, times_now = timesOf(before, "mark"), timesOf(entry.lines, "mark")
    local function single(lines, from, to)
        local marks, places = {}, {}
        for i = from, to do
            local mark = lines[i].mark
            if mark ~= RULE and times[mark] == 1 and times_now[mark] == 1 then
                marks[#marks + 1], places[#places + 1] = mark, i
            end
        end
        return marks, places
    end
    local i, j = 1, 1
    for at = 1, #before + 1 do
        local to = at > #before and #entry.lines + 1 or out[at]
        if to then
            local marks, places = single(before, i, at - 1)
            local marks_now, places_now = single(entry.lines, j, to - 1)
            for k, l in pairs(samePlaces(marks, marks_now)) do out[places[k]] = places_now[l] end
            i, j = at + 1, to + 1
        end
    end
    return out
end

-- An entry that both have and that is not the same: a line that was there before stays while
-- both have it, and one that is new on one side stays
-- @param was string|nil its lines' marks in the version both came from
local function merged(mine, theirs, was)
    local lines = {}
    if was then
        marksOf(mine)
        marksOf(theirs)
        local before = {}
        for mark in was:gmatch("%x%x%x%x%x%x%x%x") do before[#before + 1] = { mark = mark, is_rule = mark == RULE } end
        -- @return table where the lines of before are in it; table { [place] = true }: the ones that are new
        local function look(entry)
            local places, was_at, new, follows = placesIn(entry, before), {}, {}, 0
            for at, i in pairs(places) do was_at[i] = at end
            for i, line in ipairs(entry.lines) do
                if was_at[i] then follows = was_at[i] else new[i], line.follows = true, follows end
            end
            return places, new
        end
        local in_mine, new_mine = look(mine)
        local in_theirs, new_theirs = look(theirs)
        local function newFrom(entry, is_new, from, to)
            local out = {}
            for i = from, to do
                if is_new[i] then out[#out + 1] = entry.lines[i] end
            end
            return out
        end
        local i, j = 1, 1
        local function upTo(i_end, j_end, is_before)
            both(lines, newFrom(mine, new_mine, i, i_end), newFrom(theirs, new_theirs, j, j_end),
                #lines > 0 and not lines[#lines].is_rule, is_before)
        end
        for at = 1, #before do
            local line = in_mine[at] and in_theirs[at] and mine.lines[in_mine[at]]
            if line then
                upTo(in_mine[at] - 1, in_theirs[at] - 1, not line.is_rule)
                lines[#lines + 1] = line
                i, j = in_mine[at] + 1, in_theirs[at] + 1
            end
        end
        upTo(#mine.lines, #theirs.lines)
    else
        both(lines, mine.lines, theirs.lines, mine.date ~= nil)
    end
    return { id = mine.id, date = mine.date, lines = lines }
end

-- ── The two as one ───────────────────────────────────────────────────────────

-- Whether the entries that were there before stand in another order now
local function isMoved(entries, was)
    local last = 0
    for _idx, entry in ipairs(entries) do
        local before = was[idMark(entry)]
        if before then
            if before.at < last then return true end
            last = before.at
        end
    end
    return false
end

-- Both sides' new entries at one place
local function byDate(out, mine, theirs)
    local i, j = 1, 1
    while mine[i] or theirs[j] do
        local a, b = mine[i], theirs[j]
        if a and not (b and b.date < a.date) then
            out[#out + 1], i = a, i + 1
        else
            out[#out + 1], j = b, j + 1
        end
    end
end

-- The entries one after the other, as text. Between two of them stands what stood there where they
-- followed each other; two that never did have a rule between them
-- @param sides table { { [id] = entry }, ... } where to look, one after the other
local function textOf(entries, sides)
    local parts, last = {}, ""  -- (last = the last line that says something, and all behind it)
    local function add(text)
        if text == "" then return end
        parts[#parts + 1], last = text, text:find("%S") and text or last .. text
    end
    -- (what follows a line needs its end; and a blank line where they did not stand together)
    local function parted(by_blank)
        if not last:find("%S") then return end
        if last:sub(-1) ~= "\n" then add("\n") end
        if by_blank and not last:find("\n[ \t\r]*\n$") then add("\n") end
    end
    -- @return table the entry as a side has it that knows what stands behind it; boolean whether it does
    local function behind(entry, following)
        local other
        -- (first the side its last line is from)
        for round = 1, 2 do
            for _idx, side in ipairs(sides) do
                local here, there = side[entry.id], following and side[following.id]
                -- (a top without a line says nothing of what stands behind one that has some)
                if here and (#here.lines > 0 or #entry.lines == 0)
                        and (round == 2 or here.lines[#here.lines] == entry.lines[#entry.lines]) then
                    if there and there.at == here.at + 1 or not following and here.is_last then return here, true end
                    if not (other and other.closed) then other = here end
                end
            end
        end
        return other, not following
    end
    for i, entry in ipairs(entries) do
        for k, line in ipairs(entry.lines) do
            -- (a rule and the first line of an entry need a blank line before them; for an entry a rule does)
            parted((line.first or line.is_rule) and not line.raw:find("^[ \t\r]*\n")
                and not (k == 1 and last:find("%-%-%-[ \t\r]*\n$")))
            add(line.raw)
        end
        local side, is_known = behind(entry, entries[i + 1])
        if side.tail ~= "" and (is_known or #entry.lines > 0) then
            parted(false)
            add(side.tail)
        end
        if not is_known and #entry.lines > 0 then
            parted(not side.closed)
            if not side.closed then add("---\n\n") end
        end
    end
    return table.concat(parts)
end

--- @param mine string a notebook's text, without the lines at its top that name the book
--- @param theirs string the other version's
--- @param base string|nil `prints` of the version both came from
--- @return string
function NotebookJoin.join(mine, theirs, base)
    local own, other, was = entriesOf(mine), entriesOf(theirs), basisOf(base)
    -- (as it stands, to the last blank line, where only one side did something)
    if areAllSame(own, other) or was and printsOf(other) == base then return mine end
    if was and printsOf(own) == base then return theirs end

    local ours, others, stays = {}, {}, {}
    for _idx, entry in ipairs(own) do ours[entry.id] = entry end
    for _idx, entry in ipairs(other) do others[entry.id] = entry end
    -- What an entry said in the version both came from, nil where it was not there. (A top without
    -- a line is not remembered)
    local function marksBefore(entry)
        local before = was and was[idMark(entry)]
        return before and before.marks or was and entry.at == 1 and "" or nil
    end
    local function isAsBefore(entry) return was ~= nil and marksBefore(entry) == marksOf(entry) end
    for id, entry in pairs(ours) do
        local there = others[id]
        if not there then
            if not isAsBefore(entry) then stays[id] = entry end
        elseif areSame(entry, there) or isAsBefore(there) then
            stays[id] = entry
        elseif isAsBefore(entry) then
            stays[id] = there
        else
            stays[id] = merged(entry, there, marksBefore(entry))
        end
    end
    for id, entry in pairs(others) do
        if not ours[id] and not isAsBefore(entry) then stays[id] = entry end
    end

    -- In the order of the side that moved something; the entries it does not have after those
    -- they follow on their own side
    local first, second, in_first, in_second = own, other, ours, others
    if was and isMoved(other, was) and not isMoved(own, was) then
        first, second, in_first, in_second = other, own, others, ours
    end
    local after, last = {}, first[1].id  -- (the top: both have one)
    after[last] = {}
    for i = 2, #second do
        local id = second[i].id
        if stays[id] and in_first[id] then
            after[id], last = {}, id
        elseif stays[id] then
            table.insert(after[last], stays[id])
        end
    end
    -- (what stands at the end there stands at the end here)
    local at_end = after[last]
    after[last] = {}
    local out, run, new = { stays[first[1].id] }, {}, after[first[1].id]
    for i = 2, #first do
        local id = first[i].id
        if stays[id] and in_second[id] then
            byDate(out, run, new)
            out[#out + 1] = stays[id]
            run, new = {}, after[id]
        elseif stays[id] then
            run[#run + 1] = stays[id]
        end
    end
    for _idx, entry in ipairs(at_end) do new[#new + 1] = entry end
    byDate(out, run, new)
    return textOf(out, { first == own and ours or others, first == own and others or ours })
end

return NotebookJoin
