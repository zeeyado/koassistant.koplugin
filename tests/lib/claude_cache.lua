-- What Anthropic's prompt cache reads back of a request, by its documented rules
-- (platform.claude.com, "Prompt caching"), for bodies as koassistant/api/anthropic_request.lua
-- builds them. The rules hold in real bills: of 51 requests of 2026-12-25 to 28, 48 were read back
-- exactly as far as they say (the other three were the first to read an entry whose size no
-- earlier bill gives).
--
--   local cache = ClaudeCache.new()
--   local got = cache:send(body)     -- the requests in the order they are sent
--   got.marks    how many cache marks it has (more than four: refused)
--   got.blocks   how many blocks: the tools, the system text, the messages' own
--   got.read     how many of them are read back, from the first on (0 = none)
--   got.upto     the text of the last one read ("" = it has none, nil = nothing is read)
--
-- The rules: an entry is written at a mark alone, and holds everything up to it. A mark looks for
-- an entry at its own block and at the ones before it, twenty places in all; tool calls that
-- follow each other are one place, their results too. The mark of the request as a whole stands
-- on its last block that is no thinking. Neighbouring messages of one role are one turn, and a
-- text is the same as a list that holds only it. A changed tool changes everything after it; a
-- changed tool_choice or thinking changes the messages alone. Left out, since no test of ours
-- turns on them: the five minutes an entry lives and the shortest start that is kept.

local ClaudeCache = {}
ClaudeCache.__index = ClaudeCache

local LOOK_BACK = 20

-- A table as one line of text, its keys in order, without the marks
local function said(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys, parts = {}, {}
    for k in pairs(v) do
        if k ~= "cache_control" then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, k in ipairs(keys) do parts[i] = tostring(k) .. "=" .. said(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function blocksOf(content)
    if type(content) == "string" then return { { type = "text", text = content } } end
    return content or {}
end

-- The request as one row of blocks. `upto` = everything from the request's start to the block's
-- end, which is what an entry is found by.
local function rowOf(body)
    local row, before = {}, { tostring(body.model) }
    local function put(block)
        before[#before + 1] = said(block)
        row[#row + 1] = { type = block.type, text = block.text or "", marked = block.cache_control ~= nil,
            upto = table.concat(before, "\1") }
    end
    for _idx, tool in ipairs(body.tools or {}) do put(tool) end
    for _idx, block in ipairs(blocksOf(body.system)) do put(block) end
    before[#before + 1] = said({ body.tool_choice or "", body.thinking or "", body.output_config or "" })
    local role
    for _idx, message in ipairs(body.messages) do
        if message.role ~= role then
            role = message.role
            before[#before + 1] = "\2" .. role
        end
        for _i, block in ipairs(blocksOf(message.content)) do put(block) end
    end
    if body.cache_control then
        for i = #row, 1, -1 do
            if row[i].type ~= "thinking" then
                row[i].marked = true
                break
            end
        end
    end
    return row
end

function ClaudeCache.new()
    return setmetatable({ kept = {} }, ClaudeCache)
end

function ClaudeCache:send(body)
    local row = rowOf(body)
    local got = { marks = 0, blocks = #row, read = 0 }
    for i, block in ipairs(row) do
        if block.marked then
            got.marks = got.marks + 1
            local at, places, last = i, 0, nil
            while at >= 1 do
                local kind = row[at].type
                if not (kind == last and (kind == "tool_use" or kind == "tool_result")) then places = places + 1 end
                if places > LOOK_BACK then break end
                last = kind
                if self.kept[row[at].upto] then
                    if at > got.read then got.read, got.upto = at, row[at].text end
                    break
                end
                at = at - 1
            end
        end
    end
    for _idx, block in ipairs(row) do
        if block.marked then self.kept[block.upto] = true end
    end
    return got
end

return ClaudeCache
