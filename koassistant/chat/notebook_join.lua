--[[--
How two versions of a notebook become one: in the sync between devices, when a backup is
merged, for a copy a file sync put aside. Pure: texts in, a text out.

A notebook is one text that grows at its end and that the reader edits as they like. It is
joined piece by piece. A PIECE is what stands between two lines "---" (each with a blank line
before it: right under a line of text it makes a heading of that), and an entry KOAssistant
wrote begins one of its own, whatever stands before it. Two pieces are the same one where they
say the same; the blank lines around them do not count.

With the pieces of the version both came from (`base`) a piece that only one side has is told
apart: it is new there, or it was deleted on the other. Without them nothing counts as deleted.

  * What one side wrote or changed stays. Where both changed the same piece, both stay.
  * What one side deleted goes, unless the other side changed it.
  * The first text stays as it is written, byte for byte. The other's new pieces go where they
    stand there; where both have new ones at one place, by the dates of their entries.

@module koassistant.chat.notebook_join
]]

local NotebookJoin = {}

local function fingerprint(says) return require("koassistant.storage.sync_join").fingerprint(says) end

-- The date in the first line of an entry of ours (notebook.lua: formatEntry, formatSnippet)
local DATE = "%d%d%d%d%-%d%d%-%d%d %d%d:%d%d"
local HEADS = { "^%*%*%[(" .. DATE .. ":%d%d)%]%*%*", "^%*Note %((" .. DATE .. ")%):%*",
    "^%*Highlight %(.*(" .. DATE .. ")%):%*" }
local function dateOf(line)
    for _idx, head in ipairs(HEADS) do
        local date = line:match(head)
        if date then return date end
    end
    return nil
end

-- @return table { { raw = its lines as they stand, the blank ones and the rule after it too,
--   says, date = its entry's or nil, closed = whether a rule ends it, text = the list it is in,
--   at = its place in that } }: all `raw` one after the other are the text again
local function piecesOf(text)
    local pieces, lines, own = {}, {}, {}
    local piece, after_blank = { text = pieces }, true
    local function done()
        if #own == 0 then return end
        piece.raw, piece.says = table.concat(lines), table.concat(own):match("^%s*(.-)%s*$")
        pieces[#pieces + 1] = piece
        piece.at = #pieces
        piece, lines, own = { text = pieces }, {}, {}
    end
    for line in text:gmatch("[^\n]*\n?") do
        if line == "" then break end
        local is_blank = not line:find("%S")
        local is_rule = after_blank and line:find("^%-%-%-[ \t\r]*\n?$") ~= nil
        if is_rule then
            piece.closed = #own > 0
        elseif not is_blank then
            local date = dateOf(line)
            if piece.closed or date then done() end
            if #own == 0 then piece.date = date end
            own[#own + 1] = line
        elseif #own > 0 and not piece.closed then
            own[#own + 1] = line
        end
        lines[#lines + 1] = line
        after_blank = is_blank or is_rule
    end
    done()
    return pieces
end

--- What a text says, piece by piece, to be remembered as the base of a later join.
--- @return string the pieces' fingerprints in their order
function NotebookJoin.prints(text)
    local out = {}
    for i, piece in ipairs(piecesOf(text)) do out[i] = fingerprint(piece.says) end
    return table.concat(out, " ")
end

-- Both sides' new pieces at one place. A piece without a date stays behind the one it follows
local function byDate(out, mine, theirs)
    local i, j = 1, 1
    while mine[i] or theirs[j] do
        local a, b = mine[i], theirs[j]
        if a and not (b and a.date and b.date and b.date < a.date) then
            repeat out[#out + 1], i = mine[i], i + 1 until not mine[i] or mine[i].date
        else
            repeat out[#out + 1], j = theirs[j], j + 1 until not theirs[j] or theirs[j].date
        end
    end
end

--- @param mine string a notebook's text, without the lines at its top that name the book
--- @param theirs string the other version's
--- @param base string|nil `prints` of the version both came from
--- @return string
function NotebookJoin.join(mine, theirs, base)
    local own, other = piecesOf(mine), piecesOf(theirs)
    local n_own, n_other, n_base = {}, {}, {}
    for _idx, piece in ipairs(own) do n_own[piece.says] = (n_own[piece.says] or 0) + 1 end
    for _idx, piece in ipairs(other) do n_other[piece.says] = (n_other[piece.says] or 0) + 1 end
    for print in (base or ""):gmatch("%S+") do n_base[print] = (n_base[print] or 0) + 1 end
    -- How often a piece is in what comes of it: as the side has it that changed something
    local stays = {}
    local function staysOf(says)
        if not stays[says] then
            local a, b = n_own[says] or 0, n_other[says] or 0
            local was = base and (n_base[fingerprint(says)] or 0)
            stays[says] = was and (a == was and b or b == was and a) or math.max(a, b)
        end
        return stays[says]
    end
    -- What both have, each time it is there: { [says] = { the first of mine, ... } }
    local shared, is_shared, kept, seen = {}, {}, {}, {}
    for _idx, piece in ipairs(own) do
        local says = piece.says
        seen[says] = (seen[says] or 0) + 1
        if seen[says] <= staysOf(says) then
            kept[#kept + 1] = piece
            if seen[says] <= (n_other[says] or 0) then
                shared[says] = shared[says] or {}
                table.insert(shared[says], piece)
                is_shared[piece] = true
            end
        end
    end
    -- The other's new ones, after the piece of mine they follow there ("" = none)
    local after, last = { [""] = {} }, ""
    seen = {}
    for _idx, piece in ipairs(other) do
        local says = piece.says
        seen[says] = (seen[says] or 0) + 1
        local same = (shared[says] or {})[seen[says]]
        if same then
            after[same], last = {}, same
        elseif seen[says] <= staysOf(says) then
            table.insert(after[last], piece)
        end
    end
    -- (what stands at the end there stands at the end here)
    local at_end, out = after[last], {}
    after[last] = nil
    local run, new = {}, after[""] or {}
    for _idx, piece in ipairs(kept) do
        if is_shared[piece] then
            byDate(out, run, new)
            out[#out + 1] = piece
            run, new = {}, after[piece] or {}
        else
            run[#run + 1] = piece
        end
    end
    for _idx, piece in ipairs(at_end) do new[#new + 1] = piece end
    byDate(out, run, new)
    if #out == 0 and #own == 0 then return mine end
    -- Two that did not stand together before have a rule between them
    local parts = {}
    for i, piece in ipairs(out) do
        local before = out[i - 1]
        if before and not (before.text == piece.text and before.at + 1 == piece.at) then
            parts[#parts + 1] = (before.raw:sub(-1) == "\n" and "" or "\n") .. (before.closed and "" or "\n---\n\n")
        end
        parts[#parts + 1] = piece.raw
    end
    return table.concat(parts)
end

return NotebookJoin
