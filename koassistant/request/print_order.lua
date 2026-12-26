--[[--
The letters of a PDF's page in the order they are read, where its lines run from right to left
(Arabic, Persian, Urdu, Hebrew).

A PDF draws shapes at places on a page; which letters they are and in which order they are read
is not in it. KOReader's engine hands the letters over in the order the file draws them, and turns
a run that was drawn from the left round, letter by letter. That breaks words:

- One shape can be two letters. Turned round letter by letter they change places: "األرض" for
  "الأرض".
- A vowel sign lands on the letter beside its own.
- A file draws the parts of a line in any order (all its spaces first, a number last), and the line
  comes in parts, or with its words in the wrong places.
- A file may give a text beside what it draws ("this shape is that letter", PDF's ActualText).
  Such letters come without a width, at the wrong place, twice, or not at all.

So a line is put together anew from where each of its shapes STANDS, and then read: from the right,
its numbers and its words of another script from the left. Where the file gives such texts, the page
is read a second time without them (`stands`): the places are taken from there, the letters from
the engine's own reading (`said`).

A line without right-to-left letters is never touched, nor is a page whose letters are printed over
each other (its file calls its signs letters, and nothing here holds).

What it was measured on, with numbers: docs/research/2026-12-26/arabic_pdf_order/README.md.

Programs that read a scan (Tesseract, and what is made with it) put their text under the picture in
a mirror: from the right, in the order it is read, each letter as wide as the next one. There the
places are made up and the order is right.

Pure: tables in, tables out. A letter is { c = its code, b = the engine's mark for its direction
(3: the engine turned its run round), x0, x1, y0, y1 = its box, y = the line it stands on, size,
back = it is written in a mirror, made = a space the engine made up from a gap }.

@module koassistant.request.print_order
]]

local PrintOrder = {}

-- Letters ---------------------------------------------------------------------------------------

-- A sign that is drawn on a letter: vowels, points
local function isMark(c)
    return c >= 0x610 and c <= 0x61a or c >= 0x64b and c <= 0x65f or c == 0x670
        or c >= 0x6d6 and c <= 0x6dc or c >= 0x6df and c <= 0x6e4 or c == 0x6e7 or c == 0x6e8
        or c >= 0x6ea and c <= 0x6ed or c >= 0x8d3 and c <= 0x8ff and c ~= 0x8e2
        or c >= 0x591 and c <= 0x5bd or c == 0x5bf or c == 0x5c1 or c == 0x5c2 or c == 0x5c4
        or c == 0x5c5 or c == 0x5c7 or c == 0xfb1e or c >= 0x300 and c <= 0x36f
end
local function isEasternDigit(c) return c >= 0x660 and c <= 0x669 or c >= 0x6f0 and c <= 0x6f9 end
local function isDigit(c) return c >= 0x30 and c <= 0x39 or isEasternDigit(c) end
-- (their comma, semicolon, question mark and full stop take the direction of what is around them)
local function isRight(c)
    return (c >= 0x590 and c <= 0x8ff or c >= 0xfb1d and c <= 0xfdff or c >= 0xfe70 and c <= 0xfefc)
        and not isDigit(c) and c ~= 0x60c and c ~= 0x61b and c ~= 0x61f and c ~= 0x66a
        and c ~= 0x66b and c ~= 0x66c and c ~= 0x6d4 and c ~= 0xfd3e and c ~= 0xfd3f
end
local function isLeft(c)
    return c >= 0x41 and c <= 0x5a or c >= 0x61 and c <= 0x7a or c == 0xaa or c == 0xb5 or c == 0xba
        or c >= 0xc0 and c <= 0x2ff and c ~= 0xd7 and c ~= 0xf7 or c >= 0x370 and c <= 0x58f
        or c >= 0x900 and c <= 0x1fff or c >= 0x2c00 and c <= 0x2dff or c >= 0x3040 and c <= 0xd7ff
        or c >= 0xfb00 and c <= 0xfb06
end
local function isSpace(c)
    return c == 0x20 or c == 0xa0 or c >= 0x2000 and c <= 0x200a or c == 0x202f or c == 0x3000 or c == 9
end
-- What stands between two digits of one number
local function isSeparator(c)
    return c == 0x2e or c == 0x2c or c == 0x3a or c == 0x2f or c == 0x66b or c == 0x66c or c == 0x60c
end

local LAM, UNKNOWN, JOINER = 0x644, 0xfffd, 0x200c
-- The letters that are one shape with a lam before them; true: with a sign of their own
local ALEFS = { [0x627] = false, [0x622] = true, [0x623] = true, [0x625] = true, [0x671] = true }

-- Letters that are not joined to the one that follows them in their word
local ENDS = {}
for _i, c in ipairs({ 0x621, 0x622, 0x623, 0x624, 0x625, 0x627, 0x629, 0x62f, 0x630, 0x631, 0x632, 0x648, 0x649,
        0x671, 0x688, 0x691, 0x698, 0x6c0, 0x6d2, 0x6d5 }) do
    ENDS[c] = true
end
local function joinsOn(c) return c >= 0x600 and c <= 0x6ff and isRight(c) and not ENDS[c] end

-- Letters whose joined forms are drawn alike: a file may name one of them for another
local ALIKE = {}
for _i, set in ipairs({ { 0x64a, 0x649, 0x6cc, 0x6d0 }, { 0x647, 0x6be, 0x6c1, 0x6d5 }, { 0x643, 0x6a9, 0x6aa } }) do
    for _j, c in ipairs(set) do ALIKE[c] = set[1] end
end
for d = 0, 9 do ALIKE[0x6f0 + d] = 0x660 + d end
local function alike(a, b) return (ALIKE[a] or a) == (ALIKE[b] or b) end

-- Brackets, each with the one that is its picture in a mirror
local OPENS = { [0x28] = 0x29, [0x5b] = 0x5d, [0x7b] = 0x7d, [0xab] = 0xbb, [0x2039] = 0x203a, [0x3c] = 0x3e }
local CLOSES = {}
for open, close in pairs(OPENS) do CLOSES[close] = open end

-- Two places that are one, in points
local EPS = 0.05
-- How far apart two shapes of one line may stand, in shares of the letters' size (the engine's own
-- measure), and where the first of them has no width
local NEAR, NEAR_BARE = 0.8, 1.3

local function wide(o) return o.x1 - o.x0 > 0.01 end

-- Shapes ----------------------------------------------------------------------------------------

-- The engine's lines with their letters in the order the file draws them, its turning undone.
-- A sign hangs on what was drawn before it, as the engine of 2026 has it. An older one leaves it where
-- it stands: in front of a line, and one that stands high on a line of its own.
-- @return table the lines, each a new table; `from` = the one it was made of, `head` = signs that were
--   drawn before anything else on the page
local function asDrawn(lines)
    local out, last = {}, nil
    for _i, line in ipairs(lines) do
        local drawn, turned = { block = line.block, across = line.across, from = line }, false
        for _k, ch in ipairs(line) do if ch.b == 3 then turned = true break end end
        local function put(ch)
            local before = last and last[#last]
            if not drawn[1] and ch.made then
                -- (a gap between two of them)
                return
            elseif not before and not drawn[1] and isMark(ch.c) then
                drawn.head = drawn.head or {}
                table.insert(drawn.head, ch.c)
            elseif before and not drawn[1] and isMark(ch.c) then
                last[#last + 1] = { c = ch.c, b = ch.b, x0 = before.x1, x1 = before.x1, y0 = before.y0,
                    y1 = before.y1, y = before.y, size = before.size }
            else
                drawn[#drawn + 1] = ch
            end
        end
        local i, n = 1, #line
        while i <= n do
            local j = i
            if turned and line[i].b ~= 0 then
                while j < n and line[j + 1].b ~= 0 do j = j + 1 end
            end
            for k = j, i, -1 do put(line[k]) end
            i = j + 1
        end
        if drawn[1] then out[#out + 1], last = drawn, drawn end
    end
    return out
end

-- Of further letters of a shape that a file gives twice in a row, once
local function once(codes)
    for length = math.floor(#codes / 2), 1, -1 do
        for first = 1, #codes - 2 * length + 1 do
            local same, letter = true, false
            for k = first, first + length - 1 do
                if codes[k] ~= codes[k + length] then same = false break end
                if not isMark(codes[k]) then letter = true end
            end
            -- ("لله" is one shape)
            if same and letter and not (length == 1 and codes[first] == LAM) then
                for _i = 1, length do table.remove(codes, first) end
                return once(codes)
            end
        end
    end
end

-- One entry for each shape: { codes = its letters, with the signs among them, signs = those drawn
-- behind it, and its box }. A further letter of a shape has no width and stands at one end of it.
local function shapesOf(line)
    local shapes, last = {}, nil
    for _i, ch in ipairs(line) do
        if ch.made or isSpace(ch.c) and not wide(ch) then
            -- (gaps are looked at anew; the second is what is left of a sign the file names apart)
        elseif last and (isMark(ch.c) or not wide(ch) and not last.space and math.abs(ch.y - last.y) < EPS
                and (math.abs(ch.x0 - last.x1) < EPS or math.abs(ch.x0 - last.x0) < EPS)) then
            last.signs[#last.signs + 1] = ch.c
            last.with_sign = last.space and isMark(ch.c)
        else
            last = { codes = { ch.c }, signs = {}, space = isSpace(ch.c), back = ch.back,
                x0 = math.min(ch.x0, ch.x1), x1 = math.max(ch.x0, ch.x1), y0 = ch.y0, y1 = ch.y1,
                y = ch.y, size = ch.size or 10 }
            shapes[#shapes + 1] = last
        end
    end
    -- (in a mirror a sign takes as much room as a letter: that is no gap)
    for i, shape in ipairs(shapes) do
        local after = shapes[i + 1]
        if shape.back and shape.signs[1] and after and after.back then
            local gap = shape.x0 - after.x1
            if gap > 0 and gap < (#shape.signs + 0.3) * (shape.x1 - shape.x0) then shape.x0 = after.x1 end
        end
    end
    for _i, shape in ipairs(shapes) do
        local further = 0
        for k, c in ipairs(shape.signs) do if not isMark(c) then further = k end end
        if further > 0 then
            local more = {}
            for _k = 1, further do more[#more + 1] = table.remove(shape.signs, 1) end
            once(more)
            for _k, c in ipairs(more) do shape.codes[#shape.codes + 1] = c end
        end
    end
    return shapes
end

local function lettersOf(shape)
    local letters = {}
    for _i, c in ipairs(shape.codes) do if not isMark(c) then letters[#letters + 1] = c end end
    return letters
end

-- The lines of a page as they are printed ----------------------------------------------------------

-- Do two parts have letters at the same places (a text printed twice, or one over another)? They
-- are no parts of one line.
local function collide(a, b)
    if b.x0 >= a.x1 - EPS or a.x0 >= b.x1 - EPS then return false end
    local shown, hit = 0, 0
    for _i, part in ipairs(b.parts) do
        for _j, ch in ipairs(part) do
            if wide(ch) and not isSpace(ch.c) then
                shown = shown + 1
                local middle, found = (ch.x0 + ch.x1) / 2, false
                for _k, other in ipairs(a.parts) do
                    for _m, o in ipairs(other) do
                        if o.x0 < middle and o.x1 > middle and not isSpace(o.c) then found = true break end
                    end
                    if found then hit = hit + 1 break end
                end
            end
        end
    end
    return hit > 0.3 * shown
end

-- The parts of a printed line that the engine broke in several, together again. `right` = it has
-- right-to-left letters; `firm` = the height it stands on is a letter's own (one without a width,
-- and a sign, may stand higher or lower than the line).
local function printedLines(lines)
    local out = {}
    for _i, line in ipairs(lines) do
        local first = line[1]
        if first then
            local new = { block = line.block, last = line.block, across = line.across, right = false, parts = { line },
                x0 = math.huge, x1 = -math.huge, y = first.y, size = first.size or 10 }
            for _j, ch in ipairs(line) do
                new.x0, new.x1 = math.min(new.x0, ch.x0, ch.x1), math.max(new.x1, ch.x0, ch.x1)
                if isRight(ch.c) or isEasternDigit(ch.c) then new.right = true end
                if not new.firm and wide(ch) and not isMark(ch.c) then new.y, new.firm = ch.y, true end
            end
            local home
            for k = #out, math.max(1, #out - 80), -1 do
                local old = out[k]
                local firm = old.firm and new.firm
                if (old.right or new.right) and new.across and old.across
                        and new.block - old.last <= 1
                        and math.abs(old.y - new.y) < (firm and 0.12 or 0.5) * new.size
                        and math.abs(old.size - new.size) < 0.35 * new.size
                        and math.max(new.x0 - old.x1, old.x0 - new.x1) < (firm and NEAR or NEAR_BARE) * new.size
                        and not collide(old, new) then
                    old.x0, old.x1, old.right = math.min(old.x0, new.x0), math.max(old.x1, new.x1), old.right or new.right
                    old.last = math.max(old.last, new.last)
                    if new.firm then old.y, old.firm = new.y, true end
                    for _j, part in ipairs(new.parts) do old.parts[#old.parts + 1] = part end
                    if home then table.remove(out, home) end
                    new, home = old, k
                end
            end
            if not home then out[#out + 1] = new end
        end
    end
    return out
end

-- Two readings of one page -------------------------------------------------------------------------

-- Some of a shape's letters and signs, from its letter number `first` to number `last`; a sign that comes
-- twice in a row once
local function partOf(shape, first, last)
    local part, n = {}, 0
    for _i, list in ipairs({ shape.codes, shape.signs }) do
        for _k, c in ipairs(list) do
            if not isMark(c) then n = n + 1 end
            if n >= first and n <= last and not (isMark(c) and part[#part] == c) then part[#part + 1] = c end
        end
    end
    return part
end

-- A file can give a text for a letter and its sign together, and the engine then has the two once more,
-- where the letter before them ends: `own`, its reading of `shape`, has letters of the next one, `after`,
-- behind the shape's own `letters`. What it says of that one is kept with it (`told`: the sign is right
-- there; a letter's own text can have the sign it had where the file used it first).
-- @return table|nil the shape's own letters and signs, where it is so
local function withoutNext(own, letters, after)
    local more = lettersOf(own)
    if #more <= letters or not after or after.space then return nil end
    local next_letters = lettersOf(after)
    for k = letters + 1, #more do
        if more[k] ~= next_letters[k - letters] then return nil end
    end
    after.told = partOf(own, letters + 1, #more)
    return partOf(own, 1, letters)
end

-- The letters and signs of the engine's own reading for the shapes of the other. A letter that has
-- its width in both is the same shape; one without stands about where its shape begins.
local function nameShapes(shapes, said)
    for i, t in ipairs(said) do
        local bare, after = not wide(t), said[i + 1]
        if bare and after and wide(after) and math.abs(after.x0 - t.x0) < EPS and withoutNext(t, 0, after) then
            -- (that copy by itself: the letter before it stood at another height)
            t.placed = true
        elseif not t.space then
            local letters = lettersOf(t)
            local best, best_rank, best_far
            for _k, shape in ipairs(shapes) do
                local known, rank = shape.codes[1] ~= UNKNOWN, nil
                if shape.space or shape.whole then
                    rank = nil
                elseif not bare then
                    if math.abs(t.x0 - shape.x0) < EPS and math.abs(t.x1 - shape.x1) < EPS then rank = 1 end
                elseif not wide(shape) then
                    -- (a shape whose width the file does not know)
                    if not known and math.abs(t.x0 - shape.x0) < EPS then rank = 4 end
                elseif t.x0 > shape.x0 - 0.2 * shape.size and t.x0 < shape.x1 + EPS then
                    if not known then
                        rank = t.x0 > shape.x0 - EPS and 2 or 3
                        -- (one that has its letter only where no other is near)
                        if shape.names then rank = rank + 2 end
                    else
                        shape.letters = shape.letters or lettersOf(shape)
                        local got = shape.got or 0
                        if #shape.letters > got and #letters <= 4 then
                            rank = 1
                            for k = 1, math.min(#letters, #shape.letters - got) do
                                if not alike(letters[k], shape.letters[got + k]) then rank = nil break end
                            end
                        end
                    end
                end
                local far = math.abs(t.x0 - shape.x0)
                if rank and (not best or rank < best_rank or rank == best_rank and far < best_far) then
                    best, best_rank, best_far = shape, rank, far
                end
            end
            if best then
                t.placed = true
                local codes = best.codes[1] ~= UNKNOWN and not best.got and withoutNext(t, #lettersOf(best), after)
                codes = not bare and t.told or codes
                if codes then
                    best.codes, best.signs, best.named = codes, {}, true
                elseif not bare and not best.got and best.codes[1] ~= UNKNOWN then
                    best.twin = best.twin or t
                else
                    best.names = best.names or {}
                    best.names[#best.names + 1] = t
                    best.got = (best.got or 0) + #letters
                    if best.letters and best.got >= #best.letters then best.whole = true end
                end
            end
        end
    end
    for _i, shape in ipairs(shapes) do
        if shape.names and (shape.whole or shape.codes[1] == UNKNOWN) then
            local codes, had = {}, {}
            for _k, t in ipairs(shape.names) do
                local all = {}
                for _j, c in ipairs(t.codes) do all[#all + 1] = c end
                once(all)
                for _j, c in ipairs(t.signs) do all[#all + 1] = c end
                for _j, c in ipairs(all) do
                    if not isMark(c) then had = {} end
                    if not had[c] then codes[#codes + 1] = c end
                    if isMark(c) then had[c] = true end
                end
            end
            shape.codes, shape.named = codes, true
        elseif shape.twin then
            if #lettersOf(shape.twin) >= #lettersOf(shape) then shape.codes = shape.twin.codes
            else shape.codes[1] = shape.twin.codes[1] end
        end
    end
    -- The signs behind a shape: as the engine's own reading has them, unless the next shape is in the
    -- other one alone (the engine loses a letter now and then)
    local kept, after = {}, nil
    for i = #shapes, 1, -1 do
        local shape = shapes[i]
        if (shape.named or shape.twin) and not (after and not after.named and not after.twin and not after.space) then
            shape.signs = not shape.named and shape.twin.signs or {}
        end
        -- (a sign's own shape has no width: it is none)
        if wide(shape) or shape.named then after = shape end
    end
    for _i, shape in ipairs(shapes) do
        if wide(shape) or shape.named then
            kept[#kept + 1] = shape
        elseif kept[1] then
            for _k, c in ipairs(shape.signs) do table.insert(kept[#kept].signs, c) end
        end
    end
    return kept
end

-- From how it is drawn to how it stands --------------------------------------------------------------

-- A line's shapes in the pieces that were drawn one way: way = 1 to the right, -1 to the left
local function piecesOf(shapes)
    local pieces, piece = {}, nil
    for i, shape in ipairs(shapes) do
        local before, way = shapes[i - 1], nil
        if before then
            local slack = 0.5 * math.min(shape.x1 - shape.x0, before.x1 - before.x0) + EPS
            local near = (wide(before) and NEAR or NEAR_BARE) * shape.size
            local right, left = shape.x0 - before.x1, before.x0 - shape.x1
            if right >= -slack and right < near then way = 1
            elseif left >= -slack and left < near then way = -1
            elseif right >= near or left >= near then way = 0 end
        end
        if not piece or way == 0 or way and piece.way and way ~= piece.way then
            piece = { x0 = shape.x0, x1 = shape.x1, n = #pieces + 1, shape }
            pieces[#pieces + 1] = piece
        else
            piece.way = piece.way or way
            piece[#piece + 1] = shape
            piece.x0, piece.x1 = math.min(piece.x0, shape.x0), math.max(piece.x1, shape.x1)
        end
    end
    return pieces
end

-- A dot in or over a Hebrew letter: fonts have the two as one shape. So has a vav its o
local function isDot(c, letter)
    return c == 0x5bc or c == 0x5bf or c == 0x5c1 or c == 0x5c2 or c == 0x5b9 and letter == 0x5d5
end

-- Whose sign is one that was drawn between two shapes? From left to right a sign is drawn before its
-- letter, unless the file has letter and sign as one. No sign stands on a space: that tells.
-- Returns how many signs speak for the shape before them, and how many for the one behind.
local function signsSpeak(pieces)
    local before, behind = 0, 0
    for _i, piece in ipairs(pieces) do
        for k, shape in ipairs(piece) do
            if shape.signs[1] and not isDot(shape.signs[#shape.signs], shape.codes[#shape.codes]) then
                if shape.space then behind = behind + 1
                elseif piece[k + 1] and piece[k + 1].space then before = before + 1 end
            end
        end
    end
    return before, behind
end

-- The signs a letter has one of: its vowel, or that it has none
local function isVowel(c)
    return c >= 0x64b and c <= 0x650 or c == 0x652 or c == 0x656 or c == 0x657 or c == 0x65e or c == 0x6e1
        or c >= 0x8f0 and c <= 0x8f2 or c >= 0x5b0 and c <= 0x5bb
end

-- (a plain alef, a stretching line and a comma have none)
local function takesVowel(c) return isRight(c) and c ~= 0x627 and c ~= 0x649 and c ~= 0x640 end

-- How many of the signs behind a shape that is drawn with signs of its own are its last letter's: one
-- vowel, and what goes with it
local function ownSigns(signs)
    local own
    for k, c in ipairs(signs) do
        if isVowel(c) then
            if own then return own end
            own = k
        end
    end
    return #signs
end

-- How many vowels a shape has no letter for (below zero: how many of its letters have none)
local function tooMany(shape)
    local n = 0
    for _i, c in ipairs(shape.codes) do if isVowel(c) then n = n + 1 elseif not isMark(c) then n = n - 1 end end
    for _i, c in ipairs(shape.signs) do if isVowel(c) then n = n + 1 end end
    return n
end

-- Are the signs of a piece drawn before their letters?
local function signsFirst(piece, to_before) return piece.way ~= -1 and not to_before end

-- @param heads for a line of the engine's, the signs that were drawn for its first shape: it hangs a
--   sign on what was drawn before, and that is the end of the line it drew before, wherever that stands
local function giveSigns(pieces, to_before, heads)
    -- (the signs at a piece's end are for the first letter of the next)
    local waiting, last = {}, nil
    for _i, piece in ipairs(pieces) do
        if not signsFirst(piece, to_before) then
            waiting, last = {}, nil
        else
            for _k, shape in ipairs(piece) do
                waiting = heads[shape.begins] or waiting
                local signs, had, inside = {}, {}, 0
                while not shape.named and shape.signs[1] and isDot(shape.signs[1], shape.codes[#shape.codes]) do
                    signs[#signs + 1] = table.remove(shape.signs, 1)
                end
                for _j, c in ipairs(shape.codes) do
                    if isMark(c) then had[c], inside = (had[c] or 0) + 1, inside + 1 end
                end
                if shape.space and last and tooMany(last) < 0 then
                    -- (none stands on a space: what was drawn before it is the letter's, for once)
                    for _j, c in ipairs(waiting) do last.signs[#last.signs + 1] = c end
                    waiting = {}
                end
                for j = #waiting, 1, -1 do
                    local c = waiting[j]
                    if (had[c] or 0) > 0 then had[c], inside = had[c] - 1, inside - 1
                    elseif not shape.named then signs[#signs + 1] = c end
                end
                waiting, shape.signs = shape.signs, signs
                if inside > 0 and not shape.named then
                    -- (a joined shape the font has with its signs: nobody drew them before it)
                    local own, others = ownSigns(waiting), {}
                    for j, c in ipairs(waiting) do
                        local to = j <= own and signs or others
                        to[#to + 1] = c
                    end
                    waiting = others
                end
                -- (a sign now and then is drawn behind its letter: a letter with two vowels has one of the
                -- letter's that was drawn before it, if that has none)
                while signs[2] and tooMany(shape) > 0 and last and takesVowel(last.codes[#last.codes])
                        and tooMany(last) < 0 do
                    local c = table.remove(signs)
                    last.signs[#last.signs + 1] = c
                end
                last = shape
            end
        end
    end
end

-- The shapes as they stand on the page, from the left. Returns also how many letters were looked at
-- and how many of them are printed over their neighbour.
local function asPrinted(pieces)
    for _i, piece in ipairs(pieces) do
        if piece.way == -1 then
            for k = 1, math.floor(#piece / 2) do piece[k], piece[#piece + 1 - k] = piece[#piece + 1 - k], piece[k] end
        end
    end
    -- the widest first, each of the others put in where its middle lies (a space that was drawn by
    -- itself between two words of a run): letters only where there is room for them, else beside the
    -- word they lie over (the words of a scan's text can overlap a little)
    table.sort(pieces, function(a, b)
        local width_a, width_b = a.x1 - a.x0, b.x1 - b.x0
        if width_a ~= width_b then return width_a > width_b end
        return a.n < b.n
    end)
    local row = {}
    for _i, piece in ipairs(pieces) do
        local middle, at = (piece.x0 + piece.x1) / 2, #row + 1
        for k, shape in ipairs(row) do if (shape.x0 + shape.x1) / 2 > middle then at = k break end end
        local letters = false
        for _k, shape in ipairs(piece) do
            shape.piece = piece
            if not shape.space then letters = true end
        end
        if letters then
            local function open(k)
                local left, right = row[k - 1], row[k]
                return not left or not right or left.space or right.space or left.piece ~= right.piece
                    or right.x0 - left.x1 > math.min(0.5 * (piece.x1 - piece.x0), 0.3 * right.size)
            end
            local down, up = at, at
            while not open(down) do down = down - 1 end
            while not open(up) do up = up + 1 end
            local to_left = row[down] and middle - row[down].x0 or math.huge
            local to_right = row[up - 1] and row[up - 1].x1 - middle or math.huge
            at = to_left < to_right and down or up
        end
        local longer = {}
        for k = 1, at - 1 do longer[k] = row[k] end
        for _k, shape in ipairs(piece) do longer[#longer + 1] = shape end
        for k = at, #row do longer[#longer + 1] = row[k] end
        row = longer
    end
    local shown, covered = 0, 0
    local function letter(shape) return shape and not shape.space and wide(shape) and shape.codes[1] ~= UNKNOWN end
    for i, shape in ipairs(row) do
        if letter(shape) then
            shown = shown + 1
            local after = row[i + 1]
            if letter(after) and math.min(shape.x1, after.x1) - math.max(shape.x0, after.x0)
                    > 0.5 * math.min(shape.x1 - shape.x0, after.x1 - after.x0) then
                covered = covered + 1
            end
        end
    end
    return row, shown, covered
end

-- A row's gaps as spaces, measured as the engine measures one: from the end of all before it. A line
-- with spaces of its own has another one only where a gap is nearly as wide as they are.
local function withSpaces(row)
    local narrowest
    for i, shape in ipairs(row) do
        if shape.space then
            local width, before, after = shape.x1 - shape.x0, row[i - 1], row[i + 1]
            local covered = before and after and not after.space and after.x0 - shape.x0 < 0.3 * width
            local between = covered and isRight(before.codes[1]) and isRight(after.codes[1])
            if covered and (between or shape.with_sign) then
                -- A letter is printed over it, so no gap is seen there. What the file writes as a space is a
                -- sign's own shape (the engine takes one apart into a space and the sign), or the joiner
                -- that keeps two letters of one word from being joined.
                shape.covered = true
                shape.joins = not shape.with_sign and joinsOn(after.codes[1])
            else
                narrowest = math.min(narrowest or math.huge, width)
            end
        end
    end
    local out, reach = {}, nil
    for i, shape in ipairs(row) do
        if shape.joins then shape.codes, shape.space, shape.x1 = { JOINER }, false, shape.x0 end
        -- (a shape without a letter, over a letter the file gives by itself: that letter)
        local left_out = shape.covered and not shape.joins
        if shape.codes[1] == UNKNOWN then
            for j = math.max(1, i - 4), math.min(#row, i + 4) do
                local o = row[j]
                if not wide(o) and o.codes[1] ~= UNKNOWN and o.x0 >= shape.x0 - EPS and o.x0 <= shape.x1 + EPS then
                    left_out = true
                    break
                end
            end
        end
        if not left_out then
            local last = out[#out]
            if last and not last.space and not wide(last) and shape.x0 > last.x0
                    and shape.x0 - last.x0 < NEAR_BARE * shape.size then
                -- (behind a letter without a width the gap is its shape)
                last.x1 = shape.x0
            elseif last and not shape.space and not last.space
                    and shape.x0 - reach > math.max(0.15 * shape.size, 0.7 * (narrowest or 0)) then
                out[#out + 1] = { codes = { 0x20 }, signs = {}, space = true, x0 = reach, x1 = shape.x0,
                    y0 = shape.y0, y1 = shape.y1 }
            end
            out[#out + 1] = shape
            reach = math.max(reach or shape.x1, shape.x1)
        end
    end
    return out
end

-- From how it stands to how it is read -----------------------------------------------------------------

local RIGHT, LEFT, NUMBER = 1, 2, 3

local function kindOf(shape)
    local c = shape.codes[1]
    if isRight(c) or shape.back and not shape.space then return RIGHT end
    return isLeft(c) and LEFT or isDigit(c) and NUMBER or nil
end

-- How many letters of a row run from the right, and how many from the left
local function countSides(row)
    local rights, lefts = 0, 0
    for _i, shape in ipairs(row) do
        if isRight(shape.codes[1]) then rights = rights + #lettersOf(shape)
        elseif isLeft(shape.codes[1]) then lefts = lefts + 1 end
    end
    return rights, lefts
end

-- Wider than this, a gap makes two lines of a printed one (the cells of a table's row, the halves of
-- a verse), as the engine has it in a line that runs from the left: in shares of the type's size,
-- and its own figure (SPACE_MAX_DIST)
local CELL_GAP = 0.8

-- A printed row in its cells, in the order they are read, each with `from_left`: a cell with letters
-- of one direction alone is read that way whatever the row is, all others as the row. A phrase that
-- goes against the row is not cut in two: its halves would change places.
-- @param beside other lines of its paragraph stand at its height: it is a cell itself
local function cellsOf(row, from_left, size, beside)
    local cells, cell, reach, side = {}, nil, nil, nil
    local against = from_left and RIGHT or LEFT
    local function sideFrom(k)
        for j = k, #row do
            local kind = kindOf(row[j])
            if kind == RIGHT or kind == LEFT then return kind end
        end
    end
    for k, shape in ipairs(row) do
        if not cell or not shape.space and reach and shape.x0 - reach > CELL_GAP * size
                and not (side == against and sideFrom(k) == against) then
            cell = {}
            table.insert(cells, from_left and #cells + 1 or 1, cell)
        end
        cell[#cell + 1] = shape
        if not shape.space then
            local kind = kindOf(shape)
            reach = math.max(reach or shape.x1, shape.x1)
            if kind == RIGHT or kind == LEFT then side = kind end
        end
    end
    for _i, one in ipairs(cells) do
        local rights, lefts = countSides(one)
        one.from_left = from_left
        if (cells[2] or beside) and (rights == 0) ~= (lefts == 0) then one.from_left = rights == 0 end
    end
    return cells
end

-- A printed row as it is read.
-- @param from_left its paragraph is written from the left
-- @return the row's shapes in that order; those among them that are brackets inside right-to-left
--   text (their picture is turned there)
local function asRead(row, from_left)
    local n, kind = #row, {}
    for i, shape in ipairs(row) do kind[i] = kindOf(shape) end
    for i = 2, n - 1 do
        if not kind[i] and kind[i - 1] == NUMBER and kind[i + 1] == NUMBER and isSeparator(row[i].codes[1]) then
            kind[i] = NUMBER
        end
    end
    -- the runs that go against the line, each from one of its letters to the last one
    local along, against = from_left and LEFT or RIGHT, from_left and RIGHT or LEFT
    local run_of = {}
    local i = 1
    while i <= n do
        local last
        if kind[i] == against then
            last = i
            local j = i + 1
            while j <= n and kind[j] ~= along do
                if kind[j] == against or kind[j] == NUMBER and not from_left then last = j end
                j = j + 1
            end
        elseif kind[i] == NUMBER and not from_left then
            last = i
            while kind[last + 1] == NUMBER do last = last + 1 end
        end
        if last then
            local run = { first = i, last = last }
            for k = i, last do run_of[k] = run end
        end
        i = (last or i) + 1
    end
    local out, brackets = {}, {}
    local function read(k, from_right)
        local shape = row[k]
        if from_right and not shape.named and not shape.back and (OPENS[shape.codes[1]] or CLOSES[shape.codes[1]]) then
            brackets[#brackets + 1] = shape
        end
        out[#out + 1] = shape
    end
    -- from the right: shape by shape, but what is read from the left (a run against the line, and in
    -- it or by itself a number) in its own order
    local function fromRight(first, last, inside)
        local k = last
        while k >= first do
            local begin = k
            if inside then
                if kind[k] == NUMBER then while begin > first and kind[begin - 1] == NUMBER do begin = begin - 1 end end
            elseif run_of[k] then
                begin = run_of[k].first
            end
            for m = begin, k do read(m, begin == k and (inside or not run_of[k])) end
            k = begin - 1
        end
    end
    if from_left then
        -- Brackets at a run's ends. A pair around it that is given as it is read in it is the run's; so
        -- is one alone whose partner stands in it ("(رسل) رسول": the word, then what is said of it).
        local function partnerIn(k, run, step)
            local c, depth = row[k] and row[k].codes[1], 0
            local other = OPENS[c] or CLOSES[c]
            if not other then return false end
            for m = k + step, step > 0 and run.last or run.first, step do
                local o = row[m].codes[1]
                if o == c then depth = depth + 1
                elseif o == other then
                    if depth == 0 then return true end
                    depth = depth - 1
                end
            end
            return false
        end
        for k = 1, n do
            local run = run_of[k]
            if run and not run.looked then
                run.looked = true
                local before, behind = row[run.first - 1], row[run.last + 1]
                local around = before and behind and OPENS[behind.codes[1]] ~= nil and OPENS[behind.codes[1]] == before.codes[1]
                local first, last = run.first, run.last
                if around or partnerIn(first - 1, run, 1) then first = first - 1 end
                if around or partnerIn(last + 1, run, -1) then last = last + 1 end
                run.first, run.last = first, last
                run_of[first], run_of[last] = run, run
            end
        end
        i = 1
        while i <= n do
            local run = run_of[i]
            if run then fromRight(run.first, run.last, true) else read(i, false) end
            i = (run and run.last or i) + 1
        end
    else
        fromRight(1, n, false)
    end
    return out, brackets
end

-- Brackets in right-to-left text are given as they are drawn, or as they are read: how many pairs
-- of a line say the one, and how many the other
local function bracketsSpeak(brackets)
    local as_given, as_turned = 0, 0
    local open, turned_open = {}, {}
    for _i, shape in ipairs(brackets) do
        local c = shape.codes[1]
        if OPENS[c] then
            open[#open + 1] = c
            if turned_open[#turned_open] == c then
                turned_open[#turned_open] = nil
                as_turned = as_turned + 1
            end
        else
            turned_open[#turned_open + 1] = CLOSES[c]
            if open[#open] == CLOSES[c] then
                open[#open] = nil
                as_given = as_given + 1
            end
        end
    end
    return as_given, as_turned
end

-- A shape of several letters and as many vowels, all of them drawn behind it: one for each, in their order
local function eachItsVowel(codes, signs)
    local letters, vowels = #codes, 0
    for _i, c in ipairs(codes) do if isMark(c) or not takesVowel(c) then return codes, signs end end
    for _i, c in ipairs(signs) do if isVowel(c) then vowels = vowels + 1 end end
    if letters < 2 or vowels ~= letters then return codes, signs end
    local out, at = {}, 1
    for i, c in ipairs(codes) do
        out[#out + 1] = c
        while i < letters and signs[at] do
            out[#out + 1] = signs[at]
            at = at + 1
            if isVowel(signs[at - 1]) then break end
        end
    end
    local rest = {}
    for k = at, #signs do rest[#rest + 1] = signs[k] end
    return out, rest
end

-- The letters of a line that is read, each { c, x0, x1, y0, y1 }
local function lettersIn(shapes)
    local out = {}
    for _i, shape in ipairs(shapes) do
        local codes = shape.codes
        local signs = shape.signs
        if codes[1] == LAM and #codes == 2 and ALEFS[codes[2]] ~= nil and signs[1] then
            -- One shape, two letters: which of its signs is whose? The second letter has one only where
            -- it brings a sign of its own and the first is served.
            local vowels = 0
            local function doubles(c) return c == 0x651 or c == 0x652 or c == 0x6e1 end
            for _k, c in ipairs(signs) do if not doubles(c) then vowels = vowels + 1 end end
            local first, second = {}, {}
            for _k, c in ipairs(signs) do
                if not ALEFS[codes[2]] or doubles(c) or vowels > 1 then
                    first[#first + 1] = c
                    if not doubles(c) then vowels = vowels - 1 end
                else
                    second[#second + 1] = c
                end
            end
            codes = { LAM }
            for _k, c in ipairs(first) do codes[#codes + 1] = c end
            codes[#codes + 1] = shape.codes[2]
            signs = second
        end
        codes, signs = eachItsVowel(codes, signs)
        for k, c in ipairs(codes) do
            out[#out + 1] = { c = c, x0 = k == 1 and shape.x0 or shape.x1, x1 = shape.x1, y0 = shape.y0, y1 = shape.y1 }
        end
        for _k, c in ipairs(signs) do
            out[#out + 1] = { c = c, x0 = shape.x1, x1 = shape.x1, y0 = shape.y0, y1 = shape.y1 }
        end
    end
    return out
end

-- Letters named for one that is drawn alike when it is joined ("ی" for "ي", "ھ" for "ه"): which of
-- the two is meant tells the page, by the letters only one language has
local function rightTwins(lines)
    local n = setmetatable({}, { __index = function() return 0 end })
    for _i, line in ipairs(lines) do for _k, ch in ipairs(line) do n[ch.c] = n[ch.c] + 1 end end
    local persian = n[0x67e] + n[0x686] + n[0x698] + n[0x6af]
    local urdu = n[0x6c1] + n[0x6d2] + n[0x6ba] + n[0x679] + n[0x688] + n[0x691]
    local arabic = n[0x64a] + n[0x629]
    local instead = {}
    if urdu == 0 then instead[0x6be] = 0x647 end
    if arabic > 0 and arabic > 4 * (persian + urdu) then instead[0x6cc], instead[0x6a9] = 0x64a, 0x643 end
    for _i, line in ipairs(lines) do
        for k, ch in ipairs(line) do
            if instead[ch.c] then
                local j = k + 1
                while line[j] and isMark(line[j].c) do j = j + 1 end
                -- (at a word's end "ی" has a look of its own)
                if ch.c ~= 0x6cc or line[j] and isRight(line[j].c) then ch.c = instead[ch.c] end
            end
        end
    end
end

-- A page --------------------------------------------------------------------------------------------

--- Where a page's letters say that the file gives texts beside what it draws, and that the page
--- should be read once more without them: a letter that stands alone without a width, and a shape of
--- several letters behind which none begins (the engine takes a letter that follows for the same one
--- printed twice).
--- @param said table the engine's own reading: its lines
--- @return table|nil what `settled` is to look at
function PrintOrder.doubts(said)
    local alone, ends = 0, {}
    for _i, line in ipairs(said) do
        for k, ch in ipairs(line) do
            if isRight(ch.c) and not wide(ch) and not isMark(ch.c) then
                local further, followed = false, false
                for step = -1, 1, 2 do
                    local j = k + step
                    while line[j] and (not wide(line[j]) or line[j].made or isMark(line[j].c)) do j = j + step end
                    local o = line[j]
                    if o and not isSpace(o.c) and (math.abs(o.x1 - ch.x0) < 0.01 or math.abs(o.x0 - ch.x0) < 0.01) then
                        further = true
                    end
                    if o and math.abs(o.x0 - ch.x0) < EPS then followed = true end
                end
                if not further then alone = alone + 1
                elseif not followed then ends[#ends + 1] = ch end
            end
        end
    end
    return (alone > 0 or ends[1]) and { alone = alone, ends = ends } or nil
end

-- How often the letter `ch` stands at its place
local function timesThere(lines, ch)
    local n = 0
    for _i, line in ipairs(lines) do
        for _j, o in ipairs(line) do
            if o.c == ch.c and math.abs(o.x0 - ch.x0) < EPS and math.abs(o.y - ch.y) < EPS then n = n + 1 end
        end
    end
    return n
end

--- Does the second reading settle them? It does where the letters without a width are gone from it
--- (a font can also put its letters together from pieces: they stay), or where it has a letter that
--- is missing in the engine's own.
function PrintOrder.settled(doubts, said, stands)
    if doubts.alone > 0 then
        local again = PrintOrder.doubts(stands)
        if (again and again.alone or 0) <= 0.3 * doubts.alone then return true end
    end
    for _i, ch in ipairs(doubts.ends) do
        if timesThere(stands, ch) > timesThere(said, ch) then return true end
    end
    return false
end

--- A page's lines in the order they are read.
--- @param said table the engine's own reading: a list of lines, each a list of letters with
---   `block` = the number of its block, `across` = it is written across the page
--- @param stands table|nil the page read without the texts its file gives beside the shapes
--- @return table|nil the lines: the caller's own where nothing was to be done, else { letters,
---   read = true }. Nil: the page has no right-to-left letters, or they are not what is printed
function PrintOrder.page(said, stands)
    said, stands = asDrawn(said), stands and asDrawn(stands)
    local printed = printedLines(stands or said)
    local home = {}
    if stands then
        -- what the engine reads on each printed line, in the order it was drawn
        for _i, line in ipairs(said) do
            if line[1] and line.across then
                local x0, x1, y0, y1, right = math.huge, -math.huge, math.huge, -math.huge, false
                for _k, ch in ipairs(line) do
                    x0, x1 = math.min(x0, ch.x0, ch.x1), math.max(x1, ch.x0, ch.x1)
                    if wide(ch) then y0, y1 = math.min(y0, ch.y), math.max(y1, ch.y) end
                    if isRight(ch.c) or isEasternDigit(ch.c) then right = true end
                end
                local y = y0 <= y1 and (y0 + y1) / 2 or line[1].y
                local best, off
                for _k, p in ipairs(printed) do
                    if p.across and x1 > p.x0 - 0.3 * p.size and x0 < p.x1 + 0.3 * p.size
                            and math.abs(y - p.y) < 0.5 * p.size and (not best or math.abs(y - p.y) < off) then
                        best, off = p, math.abs(y - p.y)
                    end
                end
                if best then
                    home[line] = best
                    best.right = best.right or right
                    best.said = best.said or {}
                    for _k, shape in ipairs(shapesOf(line)) do
                        shape.from = line
                        best.said[#best.said + 1] = shape
                    end
                end
            end
        end
    end
    local any, before, behind = false, 0, 0
    local rights, lefts, page_rights, page_lefts = {}, {}, 0, 0
    for _i, p in ipairs(printed) do
        if p.right and p.across then
            any = true
            local shapes = {}
            for _k, part in ipairs(p.parts) do
                local own = shapesOf(part)
                if own[1] then own[1].begins, own[#own].ends = part, part end
                for _j, shape in ipairs(own) do shapes[#shapes + 1] = shape end
            end
            if p.said then shapes = nameShapes(shapes, p.said) end
            p.pieces = piecesOf(shapes)
            p.before, p.behind = signsSpeak(p.pieces)
            before, behind = before + p.before, behind + p.behind
        end
        for _k, part in ipairs(p.parts) do
            if not stands then home[part] = p end
            for _j, ch in ipairs(part) do
                if isRight(ch.c) and not isMark(ch.c) then
                    rights[p.block], page_rights = (rights[p.block] or 0) + 1, page_rights + 1
                elseif isLeft(ch.c) then
                    lefts[p.block], page_lefts = (lefts[p.block] or 0) + 1, page_lefts + 1
                end
            end
        end
    end
    if not any then return nil end
    -- A line none of whose letters has a shape (the words of a picture, given as a text): it stays
    if stands then
        local placed = {}
        for _i, p in ipairs(printed) do
            for _k, shape in ipairs(p.said or {}) do if shape.placed then placed[shape.from] = true end end
        end
        for line, p in pairs(home) do if p.pieces and not placed[line] then home[line] = nil end end
    end
    local left_over, heads = {}, {}
    for _i, p in ipairs(printed) do
        if p.pieces then
            -- (a line that says it clearly by itself; the page for the others)
            p.to_before = before > behind
            if p.before + p.behind > 2 and p.before ~= p.behind then p.to_before = p.before > p.behind end
            for _k, piece in ipairs(p.pieces) do
                for _j, shape in ipairs(piece) do
                    if shape.ends and signsFirst(piece, p.to_before) then left_over[shape.ends] = shape.signs end
                end
            end
        end
    end
    local lines = stands or said
    for i, line in ipairs(lines) do heads[line] = line.head or i > 1 and left_over[lines[i - 1]] or nil end
    local shown, covered = 0, 0
    for _i, p in ipairs(printed) do
        if p.pieces then
            giveSigns(p.pieces, p.to_before, heads)
            local s, c
            p.row, s, c = asPrinted(p.pieces)
            shown, covered = shown + s, covered + c
        end
    end
    if covered > 4 and covered > 0.08 * shown then return nil end
    local given, turned = 0, 0
    for _i, p in ipairs(printed) do
        if p.row then
            local row = withSpaces(p.row)
            local more, right, left = (rights[p.block] or 0) - (lefts[p.block] or 0), countSides(row)
            local beside = false
            for _j, q in ipairs(printed) do
                if q ~= p and q.block == p.block and math.abs(q.y - p.y) < 0.5 * p.size then beside = true end
            end
            -- (a word in each script, as a table of words has them: the way the page goes)
            local from_left = more < 0 or right < left or more == 0 and page_rights < page_lefts
            p.cells, p.brackets = cellsOf(row, from_left, p.size, beside), {}
            for k, cell in ipairs(p.cells) do
                local brackets
                p.cells[k], brackets = asRead(cell, cell.from_left)
                for _j, shape in ipairs(brackets) do p.brackets[#p.brackets + 1] = shape end
            end
            p.given, p.turned_pairs = bracketsSpeak(p.brackets)
            given, turned = given + p.given, turned + p.turned_pairs
        end
    end
    local out, read = {}, {}
    for _i, line in ipairs(said) do
        local p = home[line]
        if not (p and p.row) then
            out[#out + 1] = line.from
        elseif not p.done then
            p.done = true
            local as_turned = turned > given
            if p.given ~= p.turned_pairs then as_turned = p.turned_pairs > p.given end
            if as_turned then
                for _k, shape in ipairs(p.brackets) do
                    local c = shape.codes[1]
                    shape.codes = { OPENS[c] or CLOSES[c] }
                end
            end
            for _k, cell in ipairs(p.cells) do
                local letters = lettersIn(cell)
                letters.read = true
                out[#out + 1], read[#read + 1] = letters, letters
            end
        end
    end
    rightTwins(read)
    return out
end

-- Words ---------------------------------------------------------------------------------------------

local function utf8(c)
    if c < 0x80 then return string.char(c) end
    if c < 0x800 then return string.char(0xc0 + math.floor(c / 64), 0x80 + c % 64) end
    if c < 0x10000 then
        return string.char(0xe0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
    end
    return string.char(0xf0 + math.floor(c / 262144), 0x80 + math.floor(c / 4096) % 64,
        0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
end

-- Does a word end behind this sign? KOReader ends one behind every sign of general punctuation. Not
-- here behind a joiner (Persian writes one inside its words) or a quote: it would put a space there.
local function endsWord(c)
    return c >= 0x2000 and c <= 0x206f and c ~= JOINER and c ~= 0x200d
        and not (c >= 0x2018 and c <= 0x201f) and c ~= 0x2039 and c ~= 0x203a
end

-- The stretch most of a word stands on. A bracket or a comma can stand away from its word, at the
-- other end of a phrase that runs against its line: a finger there does not mean the word.
local function stretchOf(boxes, height)
    table.sort(boxes, function(a, b) return a.x0 < b.x0 end)
    local widest, stretch
    for _i, box in ipairs(boxes) do
        if stretch and box.x0 - stretch.x1 <= 0.3 * height then
            stretch.x1 = math.max(stretch.x1, box.x1)
        else
            stretch = { x0 = box.x0, x1 = box.x1 }
        end
        if not widest or stretch.x1 - stretch.x0 > widest.x1 - widest.x0 then widest = stretch end
    end
    return widest
end

--- A line that was read, in words, as KOReader has the words of a page: { word, x0, y0, x1, y1 }
--- each, with the line's own box.
function PrintOrder.words(letters)
    local line, word = {}, nil
    local function stop()
        local on = word and word.boxes[1] and word.y0 < word.y1 and stretchOf(word.boxes, word.y1 - word.y0)
        if on then
            line[#line + 1] = { word = table.concat(word), x0 = on.x0, y0 = word.y0, x1 = on.x1, y1 = word.y1 }
            line.y0, line.y1 = math.min(line.y0 or word.y0, word.y0), math.max(line.y1 or word.y1, word.y1)
        end
        word = nil
    end
    for _i, ch in ipairs(letters) do
        local c = ch.c
        if isSpace(c) then
            stop()
        elseif not (c == 0x200e or c == 0x200f or c >= 0x202a and c <= 0x202e or c >= 0x2066 and c <= 0x2069) then
            word = word or { boxes = {}, y0 = math.huge, y1 = -math.huge }
            word[#word + 1] = utf8(c)
            word.y0, word.y1 = math.min(word.y0, ch.y0), math.max(word.y1, ch.y1)
            if wide(ch) then
                word.boxes[#word.boxes + 1] = ch
                line.x0, line.x1 = math.min(line.x0 or ch.x0, ch.x0), math.max(line.x1 or ch.x1, ch.x1)
            end
            if endsWord(c) then stop() end
        end
    end
    stop()
    return line
end

--- Does a text have right-to-left letters?
function PrintOrder.isRightToLeft(text)
    return text:find("[\214-\223]") ~= nil or text:find("\224[\160-\163]") ~= nil or text:find("\239[\172-\187]") ~= nil
end

return PrintOrder
